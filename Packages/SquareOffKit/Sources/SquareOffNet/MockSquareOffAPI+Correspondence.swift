import Foundation
import SquareOffCore

/// One turn-based game in the mock.
struct MockTurnGame: Sendable {
    struct Seat: Sendable {
        let card: PlayerSummary
        let participantID: Int
        let color: String
    }

    let id: Int
    let boardSize: Int
    let secondsPerMove: Int
    /// Slot 1 (moves first), then slot 2.
    let seats: [Seat]
    var turns: [TurnBasedGame.Turn] = []
    var status = TurnBasedStatus.active.rawValue
    var winnerSeat: Int?
    var startedAt: Date
    var lastMoveAt: Date
    var endedAt: Date?
    /// A cast opponent that never moves, so a "their move" game stays put.
    var opponentIdle = false

    var isActive: Bool { status == TurnBasedStatus.active.rawValue }
    var deadline: Date { lastMoveAt.addingTimeInterval(TimeInterval(secondsPerMove)) }
    var toMove: Seat? { isActive ? seats[turns.count % 2] : nil }

    func opponent(of userID: String) -> Seat { seats.first { $0.card.userID != userID } ?? seats[1] }
    func seat(of userID: String) -> Seat? { seats.first { $0.card.userID == userID } }

    func object(for userID: String, move: TurnBasedGame.MoveInfo? = nil) -> TurnBasedGame {
        TurnBasedGame(
            gameID: id, status: status, boardSize: boardSize, secondsPerMove: secondsPerMove, ply: turns.count,
            yourParticipantID: seat(of: userID)?.participantID ?? 0,
            toMoveParticipantID: toMove?.participantID,
            deadlineAt: isActive ? MockSquareOffAPI.utcTimestamp(deadline) : nil,
            endedAt: endedAt.map(MockSquareOffAPI.utcTimestamp),
            result: isActive ? nil : TurnBasedResult(reason: status, winnerParticipantID: winnerSeat.map { seats[$0].participantID }),
            serverTime: MockSquareOffAPI.utcTimestamp(Date()),
            participants: seats.enumerated().map { index, seat in
                .init(participantID: seat.participantID, boardSlotID: index + 1, displayName: seat.card.username, color: seat.color,
                      userID: seat.card.userID)
            },
            turns: turns, move: move)
    }

    func summary(for userID: String) -> TurnBasedGameSummary {
        let mine = seat(of: userID)
        let won = winnerSeat.map { seats[$0].card.userID == userID } ?? false
        return TurnBasedGameSummary(
            gameID: id, status: status, boardSize: boardSize, secondsPerMove: secondsPerMove, ply: turns.count,
            yourMove: toMove?.card.userID == userID, deadlineAt: isActive ? MockSquareOffAPI.utcTimestamp(deadline) : nil,
            endedAt: endedAt.map(MockSquareOffAPI.utcTimestamp), startedAt: MockSquareOffAPI.utcTimestamp(startedAt),
            result: isActive ? nil : TurnBasedResult(reason: status, winnerParticipantID: winnerSeat.map { seats[$0].participantID }, youWon: won),
            yourParticipantID: mine?.participantID ?? 0, opponent: opponent(of: userID).card)
    }

    /// The position, by replaying the turns (the same rebuild a client does).
    func replay() -> Game? { try? object(for: seats[0].card.userID).replay() }
}

/// Turn-based games and push tokens, simulated with the server's rules: the mover is checked
/// against the turn order and the ply the client has seen, a repeated move is answered and not
/// replayed, and a game given up before both players have moved is aborted. Cast opponents
/// accept a challenge and answer a move a few seconds later.
public extension MockSquareOffAPI {
    func turnBasedGames(status: String, limit: Int, offset: Int) async throws -> [TurnBasedGameSummary] {
        try await pause()
        let user = try currentUser()
        settleCast(for: user.id)
        let mine = turnGames.values.filter { $0.seat(of: user.id) != nil }
        let listed: [MockTurnGame]
        if status == TurnBasedStatus.active.rawValue {
            listed = mine.filter(\.isActive).sorted { a, b in
                let (mineA, mineB) = (a.toMove?.card.userID == user.id, b.toMove?.card.userID == user.id)
                if mineA != mineB { return mineA }
                return a.deadline < b.deadline
            }
        } else {
            listed = mine.filter { !$0.isActive }.sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
        }
        return listed.dropFirst(max(0, offset)).prefix(max(1, min(limit, 100))).map { $0.summary(for: user.id) }
    }

    func turnBasedGame(id: Int, sincePly: Int?) async throws -> TurnBasedGame? {
        try await pause()
        let user = try currentUser()
        settleCast(for: user.id)
        let game = try turnGame(id, for: user.id)
        if let sincePly, sincePly == game.turns.count, game.isActive { return nil }
        return game.object(for: user.id)
    }

    func playTurnBasedMove(gameID: Int, cell: Cell, ply: Int) async throws -> TurnBasedGame {
        try await pause()
        let user = try currentUser()
        var game = try turnGame(gameID, for: user.id)
        let mySlot = (game.seats.firstIndex { $0.card.userID == user.id } ?? 0) + 1
        // The same move sent twice (a retry after a lost answer) is answered, not replayed.
        if ply == game.turns.count - 1, let last = game.turns.last, last.boardSlotID == mySlot, last.cell == cell {
            return game.object(for: user.id)
        }
        guard game.isActive else { throw APIError.http(status: 409, body: #"{"detail":"game_over"}"#) }
        guard ply == game.turns.count else { throw APIError.http(status: 409, body: #"{"detail":"stale_ply"}"#) }
        guard game.toMove?.card.userID == user.id else { throw APIError.http(status: 409, body: #"{"detail":"not_your_turn"}"#) }
        guard (0..<game.boardSize).contains(cell.row), (0..<game.boardSize).contains(cell.col) else {
            throw APIError.http(status: 422, body: #"{"detail":"invalid_move"}"#)
        }
        guard !game.turns.contains(where: { $0.cell == cell }) else { throw APIError.http(status: 409, body: #"{"detail":"tile_occupied"}"#) }
        let info = apply(cell, to: &game)
        turnGames[gameID] = game
        return game.object(for: user.id, move: info)
    }

    func resignTurnBasedGame(id: Int) async throws -> TurnBasedGame {
        try await pause()
        let user = try currentUser()
        var game = try turnGame(id, for: user.id)
        guard game.isActive else { throw APIError.http(status: 409, body: #"{"detail":"game_over"}"#) }
        if game.turns.count < 2 {
            game.status = TurnBasedStatus.aborted.rawValue
        } else {
            game.status = TurnBasedStatus.resigned.rawValue
            game.winnerSeat = game.seats.firstIndex { $0.card.userID != user.id }
        }
        game.endedAt = Date()
        turnGames[id] = game
        return game.object(for: user.id)
    }

    func registerDevice(_ registration: DeviceRegistration) async throws {
        try await pause()
        let user = try currentUser()
        let token = registration.token.lowercased()
        guard (32...200).contains(token.count), token.allSatisfy(\.isHexDigit) else {
            throw APIError.http(status: 422, body: #"{"detail":"invalid_device"}"#)
        }
        // A token belongs to whoever registered it last.
        for key in deviceTokens.keys { deviceTokens[key]?.remove(token) }
        deviceTokens[user.id, default: []].insert(token)
    }

    func unregisterDevice(token: String) async throws {
        try await pause()
        let user = try currentUser()
        deviceTokens[user.id]?.remove(token.lowercased())
    }

    /// Push tokens registered for the current account (tests).
    func registeredDevices() async -> Set<String> {
        guard let user = try? currentUser() else { return [] }
        return deviceTokens[user.id] ?? []
    }

    // MARK: Internals

    internal func activeTurnGames(of userID: String) -> [MockTurnGame] {
        turnGames.values.filter { $0.isActive && $0.seat(of: userID) != nil }
            .sorted { a, b in
                let (mineA, mineB) = (a.toMove?.card.userID == userID, b.toMove?.card.userID == userID)
                if mineA != mineB { return mineA }
                return a.deadline < b.deadline
            }
    }

    private func turnGame(_ id: Int, for userID: String) throws -> MockTurnGame {
        _ = state(of: userID)
        guard let game = turnGames[id] else { throw APIError.http(status: 404, body: #"{"detail":"game_not_found"}"#) }
        guard game.seat(of: userID) != nil else { throw APIError.http(status: 403, body: #"{"detail":"not_a_player"}"#) }
        return game
    }

    /// Plays one move for whoever is to move and ends the game when the board is full.
    @discardableResult
    private func apply(_ cell: Cell, to game: inout MockTurnGame) -> TurnBasedGame.MoveInfo {
        let before = game.replay()
        let slot = game.turns.count % 2 + 1
        game.turns.append(.init(turnNumber: game.turns.count + 1, boardSlotID: slot, rowIndex: cell.row, colIndex: cell.col))
        game.lastMoveAt = Date()
        let after = game.replay()
        let last = after?.moves.last
        if let after, after.isOver {
            game.status = TurnBasedStatus.finished.rawValue
            game.endedAt = Date()
            // Points, then shapes, then diamonds; level on all three is a draw.
            game.winnerSeat = after.isDraw ? nil : after.standings.first.map { $0.id - 1 }
        }
        _ = before
        return .init(scoreIncrease: last?.scoreIncrease ?? 0, multiplierIncrease: last?.multiplierIncrease ?? 0)
    }

    /// Creates the game an accepted challenge leads to.
    @discardableResult
    internal func startTurnGame(from challenge: Challenge, idle: Bool = false) -> MockTurnGame {
        let challengerFirst: Bool
        switch challenge.firstMover {
        case "challenger": challengerFirst = true
        case "challengee": challengerFirst = false
        default: challengerFirst = challenge.id % 2 == 0
        }
        let order = challengerFirst ? [challenge.from, challenge.to] : [challenge.to, challenge.from]
        // Two players with one colour: the second seat gets the fallback, as on the server.
        let second = order[1].color.lowercased() == order[0].color.lowercased() ? "#FF3131" : order[1].color
        let now = Date()
        let id = 4_000 + nextSocialID
        nextSocialID += 2
        let game = MockTurnGame(
            id: id, boardSize: challenge.boardSize, secondsPerMove: challenge.secondsPerMove,
            seats: [.init(card: order[0], participantID: id * 10 + 1, color: order[0].color),
                    .init(card: order[1], participantID: id * 10 + 2, color: second)],
            startedAt: now, lastMoveAt: now, opponentIdle: idle)
        turnGames[id] = game
        return game
    }

    /// What the cast does while nobody is looking: accept challenges sent to them and answer
    /// moves, each a few seconds after the fact.
    internal func settleCast(for userID: String) {
        _ = state(of: userID)   // the demo account's games are seeded with its friends
        let now = Date()
        let formatter = ISO8601DateFormatter()
        let waiting = (social[userID]?.challengesOut ?? []).filter { challenge in
            guard !challenge.isLive, !isAccount(challenge.to.userID) else { return false }
            let created = formatter.date(from: challenge.createdAt.replacingOccurrences(of: "+00:00", with: "Z")) ?? now
            return now.timeIntervalSince(created) >= castReplyDelay
        }
        for challenge in waiting {
            social[userID]?.challengesOut.removeAll { $0.id == challenge.id }
            startTurnGame(from: challenge)
        }
        for (id, var game) in turnGames where game.isActive && game.seat(of: userID) != nil && !game.opponentIdle {
            guard let mover = game.toMove, !isAccount(mover.card.userID), now.timeIntervalSince(game.lastMoveAt) >= castReplyDelay,
                  let position = game.replay() else { continue }
            apply(CPUStrategy.maxMin.chooseMove(in: position), to: &game)
            turnGames[id] = game
        }
    }

    /// The demo account's games: one waiting for its move, one waiting for a friend who never
    /// moves, one finished.
    internal func seedTurnGames(for userID: String) {
        guard let me = card(id: userID) else { return }
        let cast = Self.socialDirectory
        var rng = SplitMix64(seed: 0x7B_6A_3E)
        func make(_ opponent: PlayerSummary, size: Int, pace: Int, plies: Int, meFirst: Bool, idle: Bool = false, age: TimeInterval) -> Int {
            let challenge = Challenge(id: nextSocialID, from: me, to: opponent, mode: ChallengeMode.correspondence.rawValue, boardSize: size,
                                      secondsPerMove: pace, firstMover: meFirst ? "challenger" : "challengee")
            var game = startTurnGame(from: challenge, idle: idle)
            for _ in 0..<plies {
                guard game.isActive, let position = game.replay() else { break }
                apply(CPUStrategy.maxMinOptimal.chooseMove(in: position, using: &rng), to: &game)
            }
            game.startedAt = Date().addingTimeInterval(-age - 86_400)
            game.lastMoveAt = Date().addingTimeInterval(-age)
            if !game.isActive { game.endedAt = game.lastMoveAt }
            turnGames[game.id] = game
            return game.id
        }
        _ = make(cast[0], size: 6, pace: 259_200, plies: 12, meFirst: true, age: 5 * 3_600)           // my move, vs mia
        _ = make(cast[1], size: 7, pace: 86_400, plies: 9, meFirst: true, idle: true, age: 20 * 3_600) // their move, vs sam
        _ = make(cast[0], size: 6, pace: 259_200, plies: 36, meFirst: false, age: 3 * 86_400)          // finished
    }

    internal func abortTurnGames(between a: String, and b: String) {
        for (id, var game) in turnGames where game.isActive && game.seat(of: a) != nil && game.seat(of: b) != nil {
            game.status = TurnBasedStatus.aborted.rawValue
            game.endedAt = Date()
            turnGames[id] = game
        }
    }

    /// A deleted account resigns its games.
    internal func forfeitTurnGames(of userID: String) {
        for (id, var game) in turnGames where game.isActive && game.seat(of: userID) != nil {
            game.status = TurnBasedStatus.resigned.rawValue
            game.winnerSeat = game.seats.firstIndex { $0.card.userID != userID }
            game.endedAt = Date()
            turnGames[id] = game
        }
    }
}
