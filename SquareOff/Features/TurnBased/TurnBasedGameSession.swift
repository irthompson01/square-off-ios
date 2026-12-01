import Foundation
import Observation
import SquareOffCore
import SquareOffNet
import SwiftUI

/// Words and times for turn-based games, shared by the game screen and the lists (web
/// `correspondenceAPI.ts` and `turn-based-game.tsx`).
enum TurnBasedCopy {
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// "2 d 5 h", "5 h 12 min", "12 min" or "out of time".
    static func timeLeft(until deadline: Date, now: Date = Date()) -> String {
        let minutes = Int((deadline.timeIntervalSince(now) / 60).rounded(.down))
        guard minutes > 0 else { return "out of time" }
        let (days, hours, mins) = (minutes / 1_440, (minutes % 1_440) / 60, minutes % 60)
        if days > 0 { return "\(days) d \(hours) h" }
        if hours > 0 { return "\(hours) h \(mins) min" }
        return "\(mins) min"
    }

    /// The line for a finished game on the game screen.
    static func result(reason: String, winnerParticipantID: Int?, yourParticipantID: Int, ply: Int) -> String {
        if reason == TurnBasedStatus.aborted.rawValue {
            return ply < 2 ? "The game was aborted before both players had moved. It does not count."
                           : "The game was aborted. It does not count."
        }
        guard let winner = winnerParticipantID else { return "The game is a draw." }
        let won = winner == yourParticipantID
        let how: String
        switch reason {
        case TurnBasedStatus.timeout.rawValue: how = won ? "Your opponent ran out of time." : "You ran out of time."
        case TurnBasedStatus.resigned.rawValue: how = won ? "Your opponent resigned." : "You resigned."
        default: how = "The board is full."
        }
        return "\(won ? "You won." : "You lost.") \(how)"
    }

    /// The short result on a list row: "You won on time", "Draw", "Aborted".
    static func shortResult(_ game: TurnBasedGameSummary) -> String {
        guard let result = game.result else { return "" }
        if result.reason == TurnBasedStatus.aborted.rawValue { return "Aborted" }
        guard result.winnerParticipantID != nil else { return "Draw" }
        let won = result.youWon ?? (result.winnerParticipantID == game.yourParticipantID)
        let how = result.reason == TurnBasedStatus.timeout.rawValue ? " on time"
            : result.reason == TurnBasedStatus.resigned.rawValue ? " by resignation" : ""
        return (won ? "You won" : "You lost") + how
    }
}

/// One turn-based game on screen. The server is the referee: a tap only selects a tile, Confirm
/// sends it with the number of moves this device has seen, and the board changes only from the
/// server's answer. The position is rebuilt by replaying the turn list. While it is the
/// opponent's move the game is polled, quickly when they are online and slowly otherwise.
@Observable
final class TurnBasedGameSession: Identifiable {
    /// Poll pace while waiting for an opponent who is online, and for one who is not.
    static let fastPoll: Duration = .seconds(5)
    static let slowPoll: Duration = .seconds(30)

    let id: Int
    private(set) var game: TurnBasedGame?
    /// The position, replayed from the turn list.
    private(set) var board: Game?
    private(set) var spins: [Cell: SpinEvent] = [:]
    private(set) var lastMove: MoveResult?
    private(set) var placeCount = 0
    private(set) var scoreCount = 0
    /// The tile picked but not yet sent.
    private(set) var selected: Cell?
    private(set) var isSending = false
    private(set) var loadError: String?
    private(set) var rematchOffered = false
    var hiddenShapeOwners: Set<Int> = []
    var playsSounds = true

    private let api: () -> any SquareOffAPI
    private let isOnline: (String) -> Bool
    private let sleep: (Duration) async -> Void
    /// Something the player should read: `(text, isError)`.
    var notify: (String, Bool) -> Void = { _, _ in }
    /// The game changed by this player's hand: lists and badge should follow.
    var onChange: () async -> Void = {}
    private var pollTask: Task<Void, Never>?
    private var spinSequence = 0

    init(gameID: Int, api: @escaping () -> any SquareOffAPI, isOnline: @escaping (String) -> Bool = { _ in false },
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        id = gameID
        self.api = api
        self.isOnline = isOnline
        self.sleep = sleep
    }

    // MARK: Derived

    var isLoading: Bool { game == nil && loadError == nil }
    var isActive: Bool { game?.isActive ?? false }
    var isYourMove: Bool { game?.isYourMove ?? false }
    var canTap: Bool { isYourMove && !isSending }
    var opponentName: String { game?.opponent?.displayName ?? "your opponent" }
    var isOpponentOnline: Bool { game?.opponent?.userID.map(isOnline) ?? false }
    /// The seat (board slot) of this player, for "You" on the cards.
    var mySeat: Int? { game?.you?.boardSlotID }
    var seatToMove: Int? {
        guard let game, let mover = game.toMoveParticipantID else { return nil }
        return game.participants.first { $0.participantID == mover }?.boardSlotID
    }
    var markers: [Cell: TileMarker] { selected.map { [$0: .selected] } ?? [:] }
    var deadline: Date? { TurnBasedCopy.date(game?.deadlineAt) }

    var resultText: String? {
        guard let game, !game.isActive else { return nil }
        return TurnBasedCopy.result(reason: game.result?.reason ?? game.status, winnerParticipantID: game.result?.winnerParticipantID,
                                    yourParticipantID: game.yourParticipantID, ply: game.ply)
    }

    /// What giving up means right now.
    var resignWarning: String {
        (game?.ply ?? 0) < 2 ? "Both players have not moved yet, so the game is aborted and does not count."
                             : "\(opponentName) wins the game."
    }

    // MARK: Lifecycle

    /// Loads the game and keeps it fresh while the screen is up. Safe to call again.
    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            await self?.load()
            while !Task.isCancelled {
                guard let self else { return }
                let waitingOnOnlineOpponent = self.isActive && !self.isYourMove && self.isOpponentOnline
                await self.sleep(waitingOnOnlineOpponent ? Self.fastPoll : Self.slowPoll)
                guard !Task.isCancelled else { return }
                await self.poll()
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func load() async {
        do {
            if let fresh = try await api().turnBasedGame(id: id, sincePly: nil) { apply(fresh, animated: game != nil) }
            loadError = nil
        } catch {
            if game == nil { loadError = SocialCenter.message(for: error, fallback: "Could not load the game.") }
        }
    }

    /// Asks only whether anything changed, and only while waiting for the opponent.
    func poll() async {
        guard let game, game.isActive, !game.isYourMove, !isSending else { return }
        if let fresh = try? await api().turnBasedGame(id: id, sincePly: game.ply) { apply(fresh, animated: true) }
    }

    // MARK: Moves

    /// A tap picks a tile; nothing is sent until Confirm.
    func tap(_ cell: Cell) {
        guard canTap, let board, board.board.contains(cell), board.board[cell] == nil else { return }
        selected = selected == cell ? nil : cell
    }

    func cancelSelection() { selected = nil }

    func confirm() async {
        guard let game, let cell = selected, game.isYourMove, !isSending else { return }
        isSending = true
        defer { isSending = false }
        do {
            let answer = try await api().playTurnBasedMove(gameID: id, cell: cell, ply: game.ply)
            selected = nil
            apply(answer, animated: true)
            if let gain = answer.move?.scoreIncrease, gain > 0 { notify("+\(PuzzleCopy.points(gain))", false) }
            await onChange()
        } catch {
            // Whatever went wrong, the server's position is the truth: show the reason and reload.
            selected = nil
            notify(SocialCenter.message(for: error, fallback: "Could not send the move."), true)
            await load()
        }
    }

    func resign() async {
        guard isActive, !isSending else { return }
        isSending = true
        defer { isSending = false }
        do {
            selected = nil
            apply(try await api().resignTurnBasedGame(id: id), animated: false)
            await onChange()
        } catch {
            notify(SocialCenter.message(for: error, fallback: "Could not resign the game."), true)
            await load()
        }
    }

    func offerRematch() async {
        guard !isActive, !rematchOffered else { return }
        do {
            _ = try await api().createChallenge(NewChallenge(mode: .correspondence, rematchOfGameID: id))
            rematchOffered = true
            notify("Rematch offered", false)
            await onChange()
        } catch {
            notify(SocialCenter.message(for: error, fallback: "Could not offer a rematch."), true)
        }
    }

    // MARK: Internals

    /// Takes the server's game as the truth and rebuilds the board from its turns. The newest
    /// move is animated when it arrived while the screen was up.
    private func apply(_ fresh: TurnBasedGame, animated: Bool) {
        guard let rebuilt = try? fresh.replay() else {
            if game == nil { loadError = "This game could not be shown. Update Square Off and try again." }
            return
        }
        let advanced = fresh.ply > (game?.ply ?? fresh.ply)
        game = fresh
        board = rebuilt
        lastMove = rebuilt.moves.last
        if let cell = selected, rebuilt.board[cell] != nil { selected = nil }
        if !fresh.isYourMove { selected = nil }
        guard animated, advanced, let move = rebuilt.moves.last else { return }
        spinSequence += 1
        for (tile, event) in SpinSchedule.events(for: move, sequence: spinSequence, continuousIndex: false) { spins[tile] = event }
        placeCount += 1
        if move.newShapeCount > 0 { scoreCount += 1 }
        if playsSounds { SoundPlayer.shared.play(move.newShapeCount > 0 ? .spin : .place) }
    }
}
