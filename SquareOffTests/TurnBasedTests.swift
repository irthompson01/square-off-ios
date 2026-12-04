import Foundation
import SquareOffCore
import SquareOffNet
import Testing
@testable import SquareOff

private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(10))
    }
}

/// Collects what a session tells the player.
@MainActor
private final class Notes {
    var all: [(text: String, isError: Bool)] = []
    var changes = 0
}

@MainActor
private func makeSession(_ api: SpyAPI, online: Bool = false, sleeps: SleepRecorder? = nil, notes: Notes = Notes()) -> TurnBasedGameSession {
    let session = TurnBasedGameSession(gameID: 7, api: { api }, isOnline: { _ in online },
                                       sleep: { duration in
                                           if let sleeps { await sleeps.sleep(duration) } else { try? await Task.sleep(for: .milliseconds(15)) }
                                       })
    session.playsSounds = false
    session.notify = { text, isError in notes.all.append((text, isError)) }
    session.onChange = { notes.changes += 1 }
    return session
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Duration] = []
    var all: [Duration] { lock.withLock { waits } }

    func sleep(_ duration: Duration) async {
        lock.withLock { waits.append(duration) }
        try? await Task.sleep(for: .milliseconds(15))
    }
}

@MainActor
@Suite("Turn-based game session")
struct TurnBasedGameSessionTests {
    @Test func theBoardIsRebuiltFromTheTurnList() async throws {
        let api = SpyAPI()
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5), (0, 1), (5, 3)]))
        let session = makeSession(api)
        #expect(session.isLoading)
        await session.load()

        let board = try #require(session.board)
        #expect(board.moves.count == 4)
        #expect(board.board[0, 0] == 1 && board.board[5, 5] == 2)
        #expect(session.isYourMove && session.canTap)
        #expect(session.mySeat == 1 && session.seatToMove == 1)
        #expect(session.opponentName == "mia")
        #expect(session.lastMove?.cell == Cell(row: 5, col: 3))
        #expect(session.spins.isEmpty, "a position that was already there is not animated")
        #expect(session.deadline != nil && session.resultText == nil)
    }

    @Test func aTapOnlySelectsAndConfirmSendsWithThePlySeen() async throws {
        let api = SpyAPI()
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5), (0, 1), (5, 3), (1, 0), (3, 5)]))
        let notes = Notes()
        let session = makeSession(api, notes: notes)
        await session.load()

        session.tap(Cell(row: 0, col: 0))   // taken
        #expect(session.selected == nil)
        session.tap(Cell(row: 1, col: 1))
        #expect(session.selected == Cell(row: 1, col: 1))
        #expect(session.markers == [Cell(row: 1, col: 1): .selected])
        #expect(await api.moveRequests.isEmpty, "nothing is sent before Confirm")
        session.tap(Cell(row: 1, col: 1))   // tapping it again lets go
        #expect(session.selected == nil)
        session.tap(Cell(row: 4, col: 4))
        session.cancelSelection()
        #expect(session.selected == nil)

        session.tap(Cell(row: 1, col: 1))
        await session.confirm()
        let sent = try #require(await api.moveRequests.first)
        #expect(sent.gameID == 7 && sent.cell == Cell(row: 1, col: 1) && sent.ply == 6)
        // The board is the server's answer: the square is there, and it is mia's move.
        #expect(session.board?.players[0].score == 4)
        #expect(session.selected == nil && !session.isYourMove && !session.canTap)
        #expect(session.placeCount == 1 && session.scoreCount == 1)
        #expect(notes.all.map(\.text) == ["+4 points"])
        #expect(notes.changes == 1)

        // Not my move: taps and confirms do nothing.
        session.tap(Cell(row: 4, col: 4))
        await session.confirm()
        #expect(session.selected == nil)
        #expect(await api.moveRequests.count == 1)
    }

    @Test(arguments: [("stale_ply", "The game moved on. Showing the latest position."), ("tile_occupied", "That tile is taken."),
                      ("not_your_turn", "It is not your move."), ("game_over", "This game is over.")])
    func aRefusedMoveShowsTheReasonAndReloads(_ code: String, _ message: String) async throws {
        let api = SpyAPI()
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5)]))
        let notes = Notes()
        let session = makeSession(api, notes: notes)
        await session.load()
        // The opponent's move arrived in the meantime.
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5), (2, 2), (3, 3)]))
        await api.setFailure("playTurnBasedMove", status: 409, detail: code)

        session.tap(Cell(row: 3, col: 3))
        await session.confirm()
        #expect(notes.all.map(\.text) == [message])
        #expect(notes.all.first?.isError == true)
        #expect(session.selected == nil)
        #expect(session.game?.ply == 4, "the server's position replaces the device's")
        #expect(session.board?.board[3, 3] == 2)
    }

    @Test func aLostConnectionKeepsThePositionAndSaysSo() async throws {
        let api = SpyAPI()
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5)]))
        let notes = Notes()
        let session = makeSession(api, notes: notes)
        await session.load()
        await api.setNetworkFailing(["playTurnBasedMove", "turnBasedGame"])
        session.tap(Cell(row: 2, col: 2))
        await session.confirm()
        #expect(notes.all.map(\.text) == ["Check your connection and try again."])
        #expect(session.game?.ply == 2 && session.board?.board[2, 2] == nil)
        #expect(session.loadError == nil, "the game stays on screen")
    }

    @Test func theOpponentsMoveArrivesByPollingAndIsAnimated() async throws {
        let api = SpyAPI()
        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0)]))   // mia to move
        let session = makeSession(api)
        await session.load()
        #expect(!session.isYourMove)

        await session.poll()
        #expect(await api.gameReads == [nil, 1], "the poll says which ply it has seen")
        #expect(session.game?.ply == 1, "204: nothing changed")

        await api.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (4, 4)]))
        await session.poll()
        #expect(session.game?.ply == 2 && session.isYourMove)
        #expect(session.lastMove?.cell == Cell(row: 4, col: 4))
        #expect(session.placeCount == 1)

        // My move now: no more polling until I have played.
        await session.poll()
        #expect(await api.gameReads.count == 3)
    }

    @Test func pollingIsFastOnlyWhileAnOnlineOpponentIsToMove() async throws {
        for (online, turns, expected) in [(true, [(0, 0)], TurnBasedGameSession.fastPoll), (false, [(0, 0)], TurnBasedGameSession.slowPoll),
                                          (true, [(0, 0), (4, 4)], TurnBasedGameSession.slowPoll)] {
            let api = SpyAPI()
            await api.setGameReply(SpyAPI.turnGame(turns: turns))
            let sleeps = SleepRecorder()
            let session = makeSession(api, online: online, sleeps: sleeps)
            session.start()
            try await waitUntil { sleeps.all.count >= 2 }
            session.stop()
            #expect(sleeps.all.prefix(2).allSatisfy { $0 == expected }, "online \(online), \(turns.count) turns")
        }
    }

    @Test func resigningEarlyAbortsAndLaterLoses() async throws {
        let early = SpyAPI()
        await early.setGameReply(SpyAPI.turnGame(turns: [(0, 0)], yourSlot: 2))
        var session = makeSession(early)
        await session.load()
        #expect(session.resignWarning == "Both players have not moved yet, so the game is aborted and does not count.")
        await session.resign()
        #expect(session.resultText == "The game was aborted before both players had moved. It does not count.")
        #expect(!session.isActive && !session.canTap)

        let late = SpyAPI()
        await late.setGameReply(SpyAPI.turnGame(turns: [(0, 0), (5, 5), (0, 1)], yourSlot: 2))
        let notes = Notes()
        session = makeSession(late, notes: notes)
        await session.load()
        #expect(session.resignWarning == "ian wins the game.")
        await session.resign()
        #expect(await late.resignedGames == [7])
        #expect(session.resultText == "You lost. You resigned.")
        #expect(notes.changes == 1)

        await session.offerRematch()
        #expect(session.rematchOffered)
        #expect(await late.createdChallenges == [NewChallenge(mode: .correspondence, rematchOfGameID: 7)])
        #expect(notes.all.last?.text == "Rematch offered")
        await session.offerRematch()
        #expect(await late.createdChallenges.count == 1, "one offer per game")
    }

    @Test func aGameThatCannotBeLoadedSaysWhy() async {
        let api = SpyAPI()
        await api.setGameReply(nil)
        let session = makeSession(api)
        await session.load()
        #expect(session.loadError == "This game does not exist.")
        #expect(!session.isLoading && session.board == nil)
    }

    @Test func resultAndTimeWording() {
        let now = ISO8601DateFormatter().date(from: "2026-11-30T12:00:00Z")!
        func left(_ seconds: TimeInterval) -> String { TurnBasedCopy.timeLeft(until: now.addingTimeInterval(seconds), now: now) }
        #expect(left(2 * 86_400 + 5 * 3_600 + 59) == "2 d 5 h")
        #expect(left(5 * 3_600 + 12 * 60) == "5 h 12 min")
        #expect(left(12 * 60 + 30) == "12 min")
        #expect(left(30) == "out of time")
        #expect(left(-60) == "out of time")
        #expect(TurnBasedCopy.date("2026-12-02T00:34:25.265419+00:00") != nil)
        #expect(TurnBasedCopy.date("2026-12-02T00:34:25+00:00") != nil)
        #expect(TurnBasedCopy.date(nil) == nil)

        func result(_ reason: String, winner: Int?, ply: Int = 10) -> String {
            TurnBasedCopy.result(reason: reason, winnerParticipantID: winner, yourParticipantID: 11, ply: ply)
        }
        #expect(result("finished", winner: 11) == "You won. The board is full.")
        #expect(result("finished", winner: 12) == "You lost. The board is full.")
        #expect(result("finished", winner: nil) == "The game is a draw.")
        #expect(result("timeout", winner: 11) == "You won. Your opponent ran out of time.")
        #expect(result("timeout", winner: 12) == "You lost. You ran out of time.")
        #expect(result("resigned", winner: 11) == "You won. Your opponent resigned.")
        #expect(result("aborted", winner: nil, ply: 1) == "The game was aborted before both players had moved. It does not count.")
        // A block ends a game at any point: the early-abort sentence would be wrong there.
        #expect(result("aborted", winner: nil, ply: 9) == "The game was aborted. It does not count.")

        #expect(TurnBasedCopy.shortResult(SpyAPI.turnSummary(id: 1, yourMove: false, status: "aborted")) == "Aborted")
        #expect(TurnBasedCopy.shortResult(SpyAPI.turnSummary(id: 1, yourMove: false, status: "finished")) == "Draw")
    }
}

@MainActor
@Suite("Turn-based games in Friends")
struct TurnBasedListTests {
    private func center(_ api: SpyAPI) -> SocialCenter {
        SocialCenter(api: { api }, isSignedIn: { true }, sleep: { _ in try? await Task.sleep(for: .milliseconds(15)) })
    }

    @Test func gamesAreGroupedAndTheBadgeCountsMovesToMake() async throws {
        let api = SpyAPI()
        await api.setActiveGames([SpyAPI.turnSummary(id: 1, yourMove: true), SpyAPI.turnSummary(id: 2, yourMove: false, opponent: SpyAPI.sam)])
        await api.setFinishedGames([SpyAPI.turnSummary(id: 3, yourMove: false, status: "resigned", youWon: true)])
        let live = Challenge(id: 9, from: SpyAPI.mia, to: SpyAPI.lee, mode: "live", boardSize: 8, secondsPerMove: 0, roomCode: 1)
        let slow = Challenge(id: 10, from: SpyAPI.mia, to: SpyAPI.lee, mode: "correspondence", boardSize: 7, secondsPerMove: 86_400)
        await api.setChallengesReply(ChallengesList(incoming: [live, slow], outgoing: [slow]))
        await api.setInboxReply(Inbox(counts: .init(friendRequests: 1, challenges: 2, yourMove: 1)))
        let center = center(api)

        await center.loadFriendsTab()
        #expect(center.gamesToMove.map(\.gameID) == [1])
        #expect(center.gamesWaiting.map(\.gameID) == [2])
        #expect(center.finishedGames.map(\.gameID) == [3])
        // Live invitations have their own row; only turn-based challenges are listed here.
        #expect(center.incomingChallenges.map(\.id) == [10])
        #expect(center.outgoingChallenges.map(\.id) == [10])
        #expect(center.badge == 4)
    }

    @Test func challengingAcceptingAndRematching() async throws {
        let api = SpyAPI()
        let center = center(api)
        try await center.challenge(SpyAPI.mia, boardSize: 7, secondsPerMove: 604_800, firstMover: "challengee")
        #expect(await api.createdChallenges == [NewChallenge(toUserID: "user-mia", mode: .correspondence, boardSize: 7, secondsPerMove: 604_800, firstMover: "challengee")])

        let incoming = Challenge(id: 10, from: SpyAPI.mia, to: SpyAPI.lee, mode: "correspondence", boardSize: 7, secondsPerMove: 86_400)
        await api.setFailure("acceptChallenge", status: 409, detail: "challenge_expired")
        do {
            _ = try await center.accept(incoming)
            Issue.record("accepted")
        } catch {
            #expect(SocialCenter.message(for: error, fallback: "x") == "That challenge is no longer open.")
        }
        await api.clearFailure("acceptChallenge")
        // The spy answers like a live room; a turn-based accept without a game id is an expiry.
        await #expect(throws: APIError.self) { _ = try await center.accept(incoming) }

        try await center.decline(incoming)
        try await center.cancel(incoming)
        #expect(await api.declinedChallenges == [10])
        #expect(await api.cancelledChallenges == [10])

        try await center.rematch(ofGame: 7)
        #expect(await api.createdChallenges.last == NewChallenge(mode: .correspondence, rematchOfGameID: 7))
    }

    @Test func aChangeInTheInboxReloadsTheGames() async throws {
        let api = SpyAPI()
        let center = center(api)
        await center.loadGames()
        let before = await api.count(of: "turnBasedGames")
        let entry = Inbox.GameEntry(gameID: 1, opponent: SpyAPI.mia, boardSize: 6, ply: 3, yourMove: true, deadlineAt: nil)
        await api.setInboxReply(Inbox(counts: .init(yourMove: 1), games: [entry]))
        await center.refreshInbox()
        #expect(await api.count(of: "turnBasedGames") == before + 2, "active and finished are read again")
        await center.refreshInbox()
        #expect(await api.count(of: "turnBasedGames") == before + 2, "nothing changed: nothing is read")
    }
}

private actor FakePush: PushSystem {
    var allowed: Bool?
    var grants: Bool
    private(set) var prompts = 0
    private(set) var registrations = 0
    private(set) var badges: [Int] = []

    init(allowed: Bool?, grants: Bool = true) {
        self.allowed = allowed
        self.grants = grants
    }

    func authorization() async -> Bool? { allowed }
    func requestAuthorization() async -> Bool {
        prompts += 1
        allowed = grants
        return grants
    }
    func registerForRemoteNotifications() async { registrations += 1 }
    func setBadge(_ count: Int) async { badges.append(count) }
}

@MainActor
@Suite("Push notifications")
struct PushTests {
    private let tokenData = Data((0..<32).map { UInt8($0) })
    private var tokenHex: String { tokenData.map { String(format: "%02x", $0) }.joined() }

    private func center(_ api: SpyAPI, _ system: FakePush, user: String? = "user-1", defaults: UserDefaults? = nil) -> PushCenter {
        PushCenter(api: { api }, userID: { user }, system: system,
                   defaults: defaults ?? UserDefaults(suiteName: "SquareOffTests.push.\(UUID().uuidString)")!, environment: .sandbox)
    }

    @Test func thePlayerIsAskedOnceThenTheTokenIsRegisteredForTheAccount() async throws {
        let api = SpyAPI()
        let system = FakePush(allowed: nil)
        let push = center(api, system)

        await push.refresh()
        #expect(await system.prompts == 0, "never asked just for opening the app")
        #expect(await system.registrations == 0)

        await push.requestIfNeeded()
        #expect(await system.prompts == 1)
        #expect(await system.registrations == 1)
        #expect(await api.registeredDevices.isEmpty, "no token yet")

        await push.didRegister(deviceToken: tokenData)
        #expect(await api.registeredDevices == [DeviceRegistration(token: tokenHex, environment: .sandbox)])
        #expect(push.token == tokenHex && !push.isDenied)

        // Coming forward again, or the same token again: the server is not asked twice.
        await push.refresh()
        await push.didRegister(deviceToken: tokenData)
        await push.requestIfNeeded()
        #expect(await api.registeredDevices.count == 1)
        #expect(await system.prompts == 1)
    }

    @Test func aRefusalIsRememberedAndNothingIsRegistered() async {
        let api = SpyAPI()
        let system = FakePush(allowed: nil, grants: false)
        let push = center(api, system)
        await push.requestIfNeeded()
        #expect(push.isDenied)
        #expect(await system.registrations == 0)
        await push.requestIfNeeded()
        #expect(await system.prompts == 1, "the system prompt shows once")
        #expect(await api.calls.isEmpty)
    }

    @Test func guestsAreNeverAskedOrRegistered() async {
        let api = SpyAPI()
        let system = FakePush(allowed: nil)
        let push = center(api, system, user: nil)
        await push.requestIfNeeded()
        await push.refresh()
        await push.didRegister(deviceToken: tokenData)
        #expect(await system.prompts == 0)
        #expect(await api.calls.isEmpty)
    }

    @Test func signingOutRemovesTheTokenAndTheNextAccountRegistersItAgain() async throws {
        let api = SpyAPI()
        let system = FakePush(allowed: true)
        let defaults = UserDefaults(suiteName: "SquareOffTests.push.\(UUID().uuidString)")!
        let first = center(api, system, user: "user-1", defaults: defaults)
        await first.didRegister(deviceToken: tokenData)
        await first.willSignOut()
        #expect(await api.unregisteredDevices == [tokenHex])
        #expect(await system.badges.last == 0)

        let second = center(api, system, user: "user-2", defaults: defaults)
        #expect(second.token == tokenHex, "the device keeps its token across accounts")
        await second.refresh()
        #expect(await api.registeredDevices.count == 2)
    }

    @Test func aFailedRegistrationIsTriedAgain() async {
        let api = SpyAPI()
        let system = FakePush(allowed: true)
        let push = center(api, system)
        await api.setNetworkFailing(["registerDevice"])
        await push.didRegister(deviceToken: tokenData)
        #expect(await api.registeredDevices.isEmpty)
        await api.setNetworkFailing([])
        await push.refresh()
        #expect(await api.registeredDevices.count == 1)
    }

    @Test func payloadsRouteByTypeAndIds() {
        #expect(PushRoute(["type": "your_move", "game_id": "2730", "url": "http://localhost:5173/game/2730"]) == .game(2730))
        #expect(PushRoute(["type": "challenge_accepted", "game_id": "5", "challenge_id": "9"]) == .game(5))
        #expect(PushRoute(["type": "deadline_reminder", "game_id": "5"]) == .game(5))
        #expect(PushRoute(["type": "game_over", "game_id": "5"]) == .game(5))
        #expect(PushRoute(["type": "friend_request", "request_id": "3"]) == .friends)
        #expect(PushRoute(["type": "challenge", "challenge_id": "9", "mode": "live", "room_code": "54789"]) == .friends)
        #expect(PushRoute(["type": "your_move"]) == .friends, "no id: the list at least")
        #expect(PushRoute([DailyReminder.routeKey: DailyReminder.dailyRoute]) == .daily)
        #expect(PushRoute(["type": "something_new"]) == nil)
        #expect(PushRoute([:]) == nil)
        // The payload as APNs delivers it: ids are numbers and `aps` is a dictionary.
        let info = NotificationRouter.strings(["aps": ["alert": ["title": "Your move"]], "type": "your_move", "game_id": 2730])
        #expect(info == ["type": "your_move", "game_id": "2730"])
    }
}

@MainActor
@Suite("Turn-based links and covers")
struct TurnBasedRoutingTests {
    private func app() -> AppModel {
        AppModel(configuration: .mock, localGames: LocalGameStore(defaults: UserDefaults(suiteName: "SquareOffTests.\(UUID().uuidString)")!))
    }

    @Test func gameLinks() {
        func parse(_ string: String) -> DeepLink? { DeepLink.parse(URL(string: string)!) }
        #expect(parse("https://square-off.com/game/2730") == .game(id: 2730))
        #expect(parse("squareoff://game/2730") == .game(id: 2730))
        #expect(parse("https://square-off.com/game/") == nil)
        #expect(parse("https://square-off.com/game/abc") == nil)
        #expect(parse("https://square-off.com/game/0") == nil)
        #expect(parse("https://square-off.com/game/12/extra") == nil)
        #expect(parse("https://square-off.com/guest/42424") == .join(code: 42424), "a live room link is still a room link")
    }

    @Test func aLinkOrATappedPushOpensTheGame() {
        let app = app()
        app.open(URL(string: "https://square-off.com/game/2730")!)
        #expect(app.selectedTab == .friends)
        #expect(app.presentedTurnGame == TurnBasedRoute(gameID: 2730))

        app.closeTurnBasedGame()
        app.openNotification(["type": "your_move", "game_id": "5"])
        #expect(app.presentedTurnGame?.gameID == 5)
        app.closeTurnBasedGame()
        app.selectedTab = .play
        app.openNotification(["type": "friend_request", "request_id": "3"])
        #expect(app.selectedTab == .friends && app.presentedTurnGame == nil)
    }

    @Test func aGameWaitsForWhateverCoversTheScreen() {
        let app = app()
        app.openPuzzle(.lesson(id: "fork-5x5-001"))
        app.openTurnBasedGame(5)
        // The puzzle goes first; the game follows once its cover has been dismissed.
        #expect(app.presentedPuzzle == nil && app.presentedTurnGame == nil)
        app.coverDismissed()
        #expect(app.presentedTurnGame?.gameID == 5)

        // Another game: the one on screen closes, then the new one opens.
        app.openTurnBasedGame(6)
        #expect(app.presentedTurnGame == nil)
        app.coverDismissed()
        #expect(app.presentedTurnGame?.gameID == 6)
        app.closeTurnBasedGame()

        app.start(GameConfig(mode: .passAndPlay, boardSize: 6, timerSeconds: 0, players: [
            SetupPlayer(id: 1, name: "One", colorHex: "#4C8BF5"), SetupPlayer(id: 2, name: "Two", colorHex: "#DD5144"),
        ]))
        app.openTurnBasedGame(7)
        #expect(!app.isGamePresented && app.presentedTurnGame == nil)
        app.gameDismissed()
        #expect(app.presentedTurnGame?.gameID == 7)
        #expect(app.activeGame != nil, "the local game is still there for Continue")
    }

    @Test func aPushForTheGameOnScreenShowsNoBanner() {
        let app = app()
        app.openTurnBasedGame(5)
        #expect(app.notificationArrived(["type": "your_move", "game_id": "5"]) == false)
        #expect(app.notificationArrived(["type": "your_move", "game_id": "6"]) == true)
        #expect(app.notificationArrived(["type": "friend_request"]) == true)
        #expect(app.notificationArrived([DailyReminder.routeKey: DailyReminder.dailyRoute]) == true)
    }
}
