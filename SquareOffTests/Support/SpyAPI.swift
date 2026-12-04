import Foundation
import SquareOffCore
import SquareOffNet
@testable import SquareOff

/// A `SquareOffAPI` that records every call, can fail or delay chosen methods, and answers
/// with canned data. Test-only.
actor SpyAPI: SquareOffAPI {
    private(set) var calls: [String] = []
    private(set) var startRequests: [StartGameRequest] = []
    private(set) var turnRequests: [GameTurnRequest] = []
    private(set) var endRequests: [GameEndRequest] = []
    private(set) var feedbackRequests: [FeedbackRequest] = []
    private(set) var deleteRequests: [AccountDeleteRequest] = []
    private(set) var claimRequests: [ClaimGuestRequest] = []
    /// `claimed_games` the fake `/login` answers with (the server claims inline when it sees a guest Bearer).
    var loginClaimedGames: Int?
    private(set) var resetRequests: [(token: String, password: String)] = []
    private(set) var guestsMinted = 0
    var failing: Set<String> = []
    /// Methods that fail like a dead network (`URLError`), not an HTTP status.
    var networkFailing: Set<String> = []
    /// Per-method HTTP failures with a specific status and body (beats `failing`).
    var failures: [String: APIError] = [:]
    var delays: [String: Duration] = [:]
    var authenticated = false
    var profileResponse = ProfileResponse(id: "user-1", username: "ian", email: "ian@example.com", firstName: "Ian", lastName: "T", color: "#0583D2", createdAt: "2026-10-19T00:00:00")
    var cpuMoveReply = CPUMoveResponse(row: 0, col: 0)
    var oauthURL = URL(string: "squareoff://auth?token=spy-token")!

    func setFailing(_ names: Set<String>) { failing = names }
    func setNetworkFailing(_ names: Set<String>) { networkFailing = names }
    func setFailure(_ name: String, status: Int, detail: String) { failures[name] = .http(status: status, body: #"{"detail":"\#(detail)"}"#) }
    func setDelay(_ name: String, _ duration: Duration) { delays[name] = duration }
    func setAuthenticated(_ value: Bool) { authenticated = value }
    func setCPUMoveReply(_ reply: CPUMoveResponse) { cpuMoveReply = reply }
    func setOAuthURL(_ url: URL) { oauthURL = url }
    func setLoginClaimedGames(_ count: Int?) { loginClaimedGames = count }

    private func hit(_ name: String) async throws {
        calls.append(name)
        if let delay = delays[name] { try await Task.sleep(for: delay) }
        if let failure = failures[name] { throw failure }
        if networkFailing.contains(name) { throw URLError(.notConnectedToInternet) }
        if failing.contains(name) { throw APIError.http(status: 500, body: #"{"detail":"spy failure"}"#) }
    }

    func cpuPlayer(_ level: CPULevel) async throws -> CPUPlayerResponse {
        try await hit("cpuPlayer")
        return CPUPlayerResponse(id: 100 + level.number, cpuType: level.cpuType, displayName: "CPU", color: "#FF3131")
    }
    func login(_ request: LoginRequest) async throws -> LoginResponse {
        try await hit("login")
        guard request.password == "secret" else { throw APIError.http(status: 401, body: #"{"detail":"Invalid credentials"}"#) }
        return LoginResponse(message: "ok", accessToken: "spy-token", claimedGames: loginClaimedGames)
    }
    func register(_ request: RegisterRequest) async throws -> RegisterResponse { try await hit("register"); return RegisterResponse(message: "ok", playerId: "user-1", verificationRequired: true) }
    func verifyEmail(token: String) async throws -> VerifyEmailResponse { try await hit("verifyEmail"); return VerifyEmailResponse(message: "Email verified", alreadyVerified: false) }
    func resendVerification(email: String) async throws -> MessageResponse { try await hit("resendVerification"); return MessageResponse(message: "sent") }
    func logout() async throws { try await hit("logout") }
    func checkAuth() async throws -> Bool { try await hit("checkAuth"); return authenticated }
    func createGuest(_ request: CreateGuestRequest) async throws -> CreateGuestResponse {
        try await hit("createGuest")
        guestsMinted += 1
        return CreateGuestResponse(message: "ok", playerId: "guest-uuid", accessToken: "spy-guest-token-\(guestsMinted)")
    }
    func profile() async throws -> ProfileResponse { try await hit("profile"); return profileResponse }
    func updateProfile(_ request: ProfileUpdateRequest) async throws { try await hit("updateProfile"); profileUpdates.append(request) }
    func oauthLoginURL(_ provider: OAuthProvider, client: OAuthClient) async throws -> OAuthLoginResponse { try await hit("oauthLoginURL"); return OAuthLoginResponse(url: oauthURL, state: "s") }
    func appleNativeLogin(_ request: AppleNativeLoginRequest) async throws -> LoginResponse { try await hit("appleNativeLogin"); return LoginResponse(message: "ok", accessToken: "apple-token") }
    func deleteAccount(_ request: AccountDeleteRequest) async throws -> MessageResponse { try await hit("deleteAccount"); deleteRequests.append(request); return MessageResponse(message: "Account deleted") }
    func claimGuest(_ request: ClaimGuestRequest) async throws -> ClaimGuestResponse { try await hit("claimGuest"); claimRequests.append(request); return ClaimGuestResponse(claimedGames: 2, claimedSeats: 2, alreadyClaimed: false) }
    func requestPasswordReset(email: String) async throws -> MessageResponse { try await hit("requestPasswordReset"); return MessageResponse(message: "sent") }
    func resetPassword(token: String, newPassword: String) async throws -> MessageResponse { try await hit("resetPassword"); resetRequests.append((token, newPassword)); return MessageResponse(message: "Password updated") }
    func sendFeedback(_ request: FeedbackRequest) async throws -> FeedbackResponse { try await hit("sendFeedback"); feedbackRequests.append(request); return FeedbackResponse(message: "ok", id: feedbackRequests.count, emailed: true) }
    func startGame(_ request: StartGameRequest) async throws -> StartGameResponse {
        try await hit("startGame")
        startRequests.append(request)
        // Like the server: id-less human seats get a minted guest id back, keyed by `slot`.
        return StartGameResponse(gameId: 42, participants: request.players.enumerated().map { index, seat in
            let playerID = seat.playerId ?? (seat.isCPU ? "\(seat.id)" : "minted-\(index)")
            return StartGameResponse.Participant(playerId: playerID, participantId: 500 + index, slot: index)
        })
    }
    func insertTurn(gameID: Int, _ turn: GameTurnRequest) async throws -> GameTurnResponse {
        try await hit("insertTurn")
        turnRequests.append(turn)
        return GameTurnResponse(turnId: turnRequests.count)
    }
    func updatePlayers(gameID: Int, players: [PlayerPayload]) async throws { try await hit("updatePlayers") }
    func endGame(_ request: GameEndRequest) async throws { try await hit("endGame"); endRequests.append(request) }
    func replay(gameID: Int) async throws -> GameReplayPayload { try await hit("replay"); return GameReplayPayload(gameId: gameID, boardSize: 6, timer: 0, gameType: "local", participants: [], turns: []) }
    func statsView() async throws -> PlayerStatsView {
        try await hit("statsView")
        return PlayerStatsView(playerId: "user-1", username: "ian", email: "", firstName: "", lastName: "", color: "#0583D2", createdAt: "", totalGamesPlayed: 1, gamesWon: 1, gamesLost: 0, winPercentage: 100, avgGameDuration: 3, highestScore: 20, avgFinalScore: 20, localGamesPlayed: 1)
    }
    func statsViewCPU(boardSize: Int?, timer: Int?, cpuType: String?) async throws -> [PlayerStatsCPUView] { try await hit("statsViewCPU"); return [] }
    func recentGames(limit: Int, offset: Int) async throws -> RecentGamesPage { try await hit("recentGames"); return RecentGamesPage(games: [], total: 0) }
    func statsViewHuman(boardSize: Int?, timer: Int?) async throws -> PlayerStatsView { try await hit("statsViewHuman"); return try await statsView() }
    func profileStatsFilters(scope: String) async throws -> ProfileStatsFilters { try await hit("profileStatsFilters"); return ProfileStatsFilters(boardSizes: [], timers: [], cpuTypes: []) }
    private(set) var cpuMoveRequests: [CPUMoveRequest] = []
    func cpuMove(_ request: CPUMoveRequest) async throws -> CPUMoveResponse { try await hit("cpuMove"); cpuMoveRequests.append(request); return cpuMoveReply }

    // MARK: Puzzles

    private(set) var attemptRequests: [PuzzleAttemptRequest] = []
    private(set) var batchRequests: [PuzzleAttemptBatchRequest] = []
    private(set) var dailyDates: [String] = []
    private(set) var puzzleFetches: [String] = []
    /// What `GET /puzzles/catalog` answers; nil means "the bundled packs".
    var catalogReply: PuzzleCatalog?
    /// Puzzles the server has that the bundle does not (or has at another revision).
    var serverPuzzles: [String: Puzzle] = [:]
    var dailyReply: DailyPuzzleResponse?
    var streakReply: PuzzleStreak? = PuzzleStreak(current: 1, best: 1, lastSolvedDate: nil)
    var progressReply = PuzzleProgress(solved: [], tracks: [], streak: PuzzleStreak(current: 0, best: 0, lastSolvedDate: nil), dailySolvedDates: [])
    /// Batch items the server refuses, by puzzle id → `detail`.
    var batchRefusals: [String: String] = [:]

    func setCatalogReply(_ catalog: PuzzleCatalog?) { catalogReply = catalog }
    func setServerPuzzle(_ puzzle: Puzzle) { serverPuzzles[puzzle.id] = puzzle }
    func setDailyReply(_ reply: DailyPuzzleResponse?) { dailyReply = reply }
    func setStreakReply(_ streak: PuzzleStreak?) { streakReply = streak }
    func setProgressReply(_ progress: PuzzleProgress) { progressReply = progress }
    func setBatchRefusals(_ refusals: [String: String]) { batchRefusals = refusals }
    func clearFailure(_ name: String) { failures[name] = nil; failing.remove(name); networkFailing.remove(name) }

    static func catalog(of library: PuzzleLibrary = .bundled, version: Int = 9) -> PuzzleCatalog {
        PuzzleCatalog(
            contentVersion: version,
            tracks: library.tracks.map { .init(trackID: $0.packID, title: $0.title, description: $0.description, puzzleIDs: $0.puzzles.map(\.id)) },
            puzzles: library.tracks.flatMap { track in
                track.puzzles.map { .init(id: $0.id, revision: $0.revision, trackID: track.packID, boardSize: $0.boardSize, goal: $0.goal, theme: $0.theme, difficulty: $0.difficulty, title: $0.text.title) }
            },
            daily: .init(epoch: "2026-11-27"))
    }

    private func record(_ request: PuzzleAttemptRequest) -> PuzzleAttemptRecord {
        PuzzleAttemptRecord(puzzleID: request.puzzleID, puzzleRevision: request.puzzleRevision, context: request.context.rawValue,
                            puzzleDate: request.puzzleDate, solved: request.solved, firstTry: request.solved && request.mistakes == 0 && !request.solutionShown,
                            mistakes: request.mistakes, hintsUsed: request.hintsUsed, solutionShown: request.solutionShown,
                            durationMs: request.durationMs, firstMove: request.firstMove, solvedAt: request.solved ? "2026-11-30T12:00:00+00:00" : nil)
    }

    func puzzleCatalog() async throws -> PuzzleCatalog { try await hit("puzzleCatalog"); return catalogReply ?? Self.catalog() }
    func puzzle(id: String) async throws -> Puzzle {
        try await hit("puzzle")
        puzzleFetches.append(id)
        guard let puzzle = serverPuzzles[id] ?? PuzzleLibrary.bundled.puzzle(id: id) else { throw APIError.http(status: 404, body: #"{"detail":"puzzle_not_found"}"#) }
        return puzzle
    }
    func dailyPuzzle(date: String) async throws -> DailyPuzzleResponse {
        try await hit("dailyPuzzle")
        dailyDates.append(date)
        guard let dailyReply else { throw APIError.http(status: 404, body: #"{"detail":"daily_not_available"}"#) }
        return dailyReply
    }
    func recordPuzzleAttempt(_ request: PuzzleAttemptRequest) async throws -> PuzzleAttemptResponse {
        try await hit("recordPuzzleAttempt")
        attemptRequests.append(request)
        return PuzzleAttemptResponse(attempt: record(request), streak: streakReply)
    }
    func recordPuzzleAttempts(_ request: PuzzleAttemptBatchRequest) async throws -> PuzzleAttemptBatchResponse {
        try await hit("recordPuzzleAttempts")
        batchRequests.append(request)
        return PuzzleAttemptBatchResponse(results: request.attempts.map { item in
            if let detail = batchRefusals[item.puzzleID] { return .init(puzzleID: item.puzzleID, status: "error", detail: detail) }
            return .init(puzzleID: item.puzzleID, status: "ok", attempt: record(item))
        }, streak: streakReply)
    }
    func puzzleProgress(date: String) async throws -> PuzzleProgress { try await hit("puzzleProgress"); return progressReply }

    // MARK: Friends, inbox, challenges

    static let mia = PlayerSummary(userID: "user-mia", username: "mia", displayName: "Mia K.", color: "#DD5144")
    static let sam = PlayerSummary(userID: "user-sam", username: "sam_plays", color: "#1DA462")
    static let lee = PlayerSummary(userID: "user-lee", username: "lee", color: "#FFCD46")

    var friendsReply = FriendsList()
    var inboxReply = Inbox()
    var challengesReply = ChallengesList()
    var settingsReply = AccountSettings()
    var blocksReply: [BlockedPlayer] = []
    var codeReply = FriendCode(code: "ABCDEFGHJK", url: "http://localhost:5173/friends/add/ABCDEFGHJK")
    var codeOwnerReply = FriendCodeOwner(card: SpyAPI.lee, isSelf: false, alreadyFriends: false)
    var friendRequestStatus = "pending"
    var acceptedChallenge = ChallengeAccepted(mode: "live", roomCode: 42424)
    private(set) var friendRequests: [SendFriendRequest] = []
    private(set) var acceptedRequests: [Int] = []
    private(set) var declinedRequests: [Int] = []
    private(set) var cancelledRequests: [Int] = []
    private(set) var removedFriends: [String] = []
    private(set) var blocked: [String] = []
    private(set) var unblocked: [String] = []
    private(set) var reports: [ReportRequest] = []
    private(set) var settingsUpdates: [AccountSettingsUpdate] = []
    private(set) var createdChallenges: [NewChallenge] = []
    private(set) var acceptedChallenges: [Int] = []
    private(set) var declinedChallenges: [Int] = []
    private(set) var cancelledChallenges: [Int] = []
    private(set) var profileUpdates: [ProfileUpdateRequest] = []

    func setFriendsReply(_ list: FriendsList) { friendsReply = list }
    func setInboxReply(_ inbox: Inbox) { inboxReply = inbox }
    func setChallengesReply(_ list: ChallengesList) { challengesReply = list }
    func setCodeOwnerReply(_ owner: FriendCodeOwner) { codeOwnerReply = owner }
    func setFriendRequestStatus(_ status: String) { friendRequestStatus = status }
    func setProfileReply(_ profile: ProfileResponse) { profileResponse = profile }
    func count(of name: String) -> Int { calls.filter { $0 == name }.count }

    func accountSettings() async throws -> AccountSettings { try await hit("accountSettings"); return settingsReply }
    func updateAccountSettings(_ update: AccountSettingsUpdate) async throws -> AccountSettings {
        try await hit("updateAccountSettings")
        settingsUpdates.append(update)
        if let value = update.showOnline { settingsReply.showOnline = value }
        if let value = update.pushFriendRequests { settingsReply.pushFriendRequests = value }
        if let value = update.pushChallenges { settingsReply.pushChallenges = value }
        if let value = update.pushYourMove { settingsReply.pushYourMove = value }
        if let value = update.pushReminders { settingsReply.pushReminders = value }
        return settingsReply
    }
    func friends() async throws -> FriendsList { try await hit("friends"); return friendsReply }
    func sendFriendRequest(_ request: SendFriendRequest) async throws -> FriendRequestResult {
        try await hit("sendFriendRequest")
        friendRequests.append(request)
        let card = request.code != nil ? codeOwnerReply.card : PlayerSummary(userID: "user-\(request.username ?? "")", username: request.username ?? "", color: "#0583D2")
        return FriendRequestResult(status: friendRequestStatus, user: card)
    }
    func acceptFriendRequest(id: Int) async throws { try await hit("acceptFriendRequest"); acceptedRequests.append(id) }
    func declineFriendRequest(id: Int) async throws { try await hit("declineFriendRequest"); declinedRequests.append(id) }
    func cancelFriendRequest(id: Int) async throws { try await hit("cancelFriendRequest"); cancelledRequests.append(id) }
    func removeFriend(userID: String) async throws { try await hit("removeFriend"); removedFriends.append(userID) }
    func blockedPlayers() async throws -> [BlockedPlayer] { try await hit("blockedPlayers"); return blocksReply }
    func blockPlayer(userID: String) async throws { try await hit("blockPlayer"); blocked.append(userID) }
    func unblockPlayer(userID: String) async throws { try await hit("unblockPlayer"); unblocked.append(userID) }
    func reportPlayer(_ request: ReportRequest) async throws -> ReportResponse { try await hit("reportPlayer"); reports.append(request); return ReportResponse(id: reports.count, message: "Report received") }
    func friendCode() async throws -> FriendCode { try await hit("friendCode"); return codeReply }
    func rotateFriendCode() async throws -> FriendCode {
        try await hit("rotateFriendCode")
        codeReply = FriendCode(code: "ZYXWVUTSRQ", url: nil)
        return codeReply
    }
    func friendCodeOwner(code: String) async throws -> FriendCodeOwner { try await hit("friendCodeOwner"); return codeOwnerReply }
    func inbox() async throws -> Inbox { try await hit("inbox"); return inboxReply }
    func challenges() async throws -> ChallengesList { try await hit("challenges"); return challengesReply }
    func createChallenge(_ challenge: NewChallenge) async throws -> Challenge {
        try await hit("createChallenge")
        createdChallenges.append(challenge)
        return Challenge(id: createdChallenges.count, from: PlayerSummary(userID: "user-1", username: "ian", color: "#0583D2"),
                         to: PlayerSummary(userID: challenge.toUserID ?? "", username: "friend", color: "#DD5144"),
                         mode: challenge.mode.rawValue, boardSize: challenge.boardSize ?? 6, secondsPerMove: challenge.secondsPerMove ?? 0,
                         roomCode: challenge.roomCode)
    }
    func acceptChallenge(id: Int) async throws -> ChallengeAccepted { try await hit("acceptChallenge"); acceptedChallenges.append(id); return acceptedChallenge }
    func declineChallenge(id: Int) async throws { try await hit("declineChallenge"); declinedChallenges.append(id) }
    func cancelChallenge(id: Int) async throws { try await hit("cancelChallenge"); cancelledChallenges.append(id) }

    // MARK: Turn-based games and devices

    /// A 6×6 game between `ian` (slot 1, participant 11) and `mia` (slot 2, participant 12).
    static func turnGame(id: Int = 7, turns: [(Int, Int)] = [], status: String = "active", yourSlot: Int = 1,
                         winner: Int? = nil, deadline: String? = "2026-12-03T12:00:00+00:00") -> TurnBasedGame {
        let active = status == "active"
        return TurnBasedGame(
            gameID: id, status: status, boardSize: 6, secondsPerMove: 259_200, ply: turns.count, yourParticipantID: 10 + yourSlot,
            toMoveParticipantID: active ? 11 + turns.count % 2 : nil, deadlineAt: active ? deadline : nil,
            endedAt: active ? nil : "2026-11-30T12:00:00+00:00",
            result: active ? nil : TurnBasedResult(reason: status, winnerParticipantID: winner),
            serverTime: "2026-11-30T12:00:00+00:00",
            participants: [.init(participantID: 11, boardSlotID: 1, displayName: "ian", color: "#0583D2", userID: "user-1"),
                           .init(participantID: 12, boardSlotID: 2, displayName: "mia", color: "#DD5144", userID: "user-mia")],
            turns: turns.enumerated().map { index, cell in .init(turnNumber: index + 1, boardSlotID: index % 2 + 1, rowIndex: cell.0, colIndex: cell.1) })
    }

    static func turnSummary(id: Int, yourMove: Bool, status: String = "active", opponent: PlayerSummary = SpyAPI.mia, youWon: Bool? = nil) -> TurnBasedGameSummary {
        TurnBasedGameSummary(gameID: id, status: status, boardSize: 6, secondsPerMove: 259_200, ply: 4, yourMove: yourMove,
                             deadlineAt: status == "active" ? "2026-12-03T12:00:00+00:00" : nil, endedAt: status == "active" ? nil : "2026-11-30T12:00:00+00:00",
                             result: status == "active" ? nil : TurnBasedResult(reason: status, winnerParticipantID: nil, youWon: youWon),
                             yourParticipantID: 11, opponent: opponent)
    }

    var activeGamesReply: [TurnBasedGameSummary] = []
    var finishedGamesReply: [TurnBasedGameSummary] = []
    /// The game the server holds: reads return it, moves and resignations change it.
    var gameReply: TurnBasedGame? = SpyAPI.turnGame()
    private(set) var gameReads: [Int?] = []
    private(set) var moveRequests: [(gameID: Int, cell: Cell, ply: Int)] = []
    private(set) var resignedGames: [Int] = []
    private(set) var registeredDevices: [DeviceRegistration] = []
    private(set) var unregisteredDevices: [String] = []

    func setActiveGames(_ games: [TurnBasedGameSummary]) { activeGamesReply = games }
    func setFinishedGames(_ games: [TurnBasedGameSummary]) { finishedGamesReply = games }
    func setGameReply(_ game: TurnBasedGame?) { gameReply = game }

    func turnBasedGames(status: String, limit: Int, offset: Int) async throws -> [TurnBasedGameSummary] {
        try await hit("turnBasedGames")
        return status == "active" ? activeGamesReply : finishedGamesReply
    }
    func turnBasedGame(id: Int, sincePly: Int?) async throws -> TurnBasedGame? {
        try await hit("turnBasedGame")
        gameReads.append(sincePly)
        guard let gameReply else { throw APIError.http(status: 404, body: #"{"detail":"game_not_found"}"#) }
        if let sincePly, sincePly == gameReply.ply, gameReply.isActive { return nil }
        return gameReply
    }
    func playTurnBasedMove(gameID: Int, cell: Cell, ply: Int) async throws -> TurnBasedGame {
        try await hit("playTurnBasedMove")
        moveRequests.append((gameID, cell, ply))
        guard let game = gameReply else { throw APIError.http(status: 404, body: #"{"detail":"game_not_found"}"#) }
        let turns = game.turns.map { ($0.rowIndex, $0.colIndex) } + [(cell.row, cell.col)]
        let next = SpyAPI.turnGame(id: game.gameID, turns: turns, yourSlot: game.yourParticipantID - 10)
        gameReply = next
        let scored = (try? next.replay())?.moves.last
        return TurnBasedGame(gameID: next.gameID, status: next.status, boardSize: next.boardSize, secondsPerMove: next.secondsPerMove, ply: next.ply,
                             yourParticipantID: next.yourParticipantID, toMoveParticipantID: next.toMoveParticipantID, deadlineAt: next.deadlineAt,
                             participants: next.participants, turns: next.turns,
                             move: .init(scoreIncrease: scored?.scoreIncrease ?? 0, multiplierIncrease: scored?.multiplierIncrease ?? 0))
    }
    func resignTurnBasedGame(id: Int) async throws -> TurnBasedGame {
        try await hit("resignTurnBasedGame")
        resignedGames.append(id)
        guard let game = gameReply else { throw APIError.http(status: 404, body: #"{"detail":"game_not_found"}"#) }
        let turns = game.turns.map { ($0.rowIndex, $0.colIndex) }
        let ended = SpyAPI.turnGame(id: id, turns: turns, status: turns.count < 2 ? "aborted" : "resigned", yourSlot: game.yourParticipantID - 10,
                                    winner: turns.count < 2 ? nil : game.opponent?.participantID)
        gameReply = ended
        return ended
    }
    func registerDevice(_ registration: DeviceRegistration) async throws { try await hit("registerDevice"); registeredDevices.append(registration) }
    func unregisterDevice(token: String) async throws { try await hit("unregisterDevice"); unregisteredDevices.append(token) }
}

/// A matcher nothing calls in these tests.
struct UnusedMatcher: MatcherAPI {
    func openRooms(boardSize: Int?, timer: Int?, limit: Int, offset: Int) async throws -> [OpenRoomDTO] { [] }
    func advertise(_ request: AdvertiseRoomRequest) async throws -> AdvertiseRoomResponse { AdvertiseRoomResponse(roomCode: request.roomCode, listed: true, slotsFilled: 1) }
    func delist(roomCode: Int) async throws {}
    func quickMatch(_ request: QuickMatchRequest) async throws -> QuickMatchResult { QuickMatchResult(status: .pending, action: .queued, ticketId: "t") }
    func quickMatchStatus(ticketID: String) async throws -> QuickMatchResult { QuickMatchResult(status: .pending, action: .queued, ticketId: ticketID) }
    func cancelQuickMatch(ticketID: String) async throws {}
}

extension Backend {
    /// A backend over a spy API with an in-memory token store (and its own UserDefaults suite).
    @MainActor
    static func test(api: any SquareOffAPI, kind: BackendKind = .local, token: String? = nil, guestToken: String? = nil,
                     cpuMovesFromServer: Bool = false, defaults: UserDefaults? = nil) -> Backend {
        var configuration = BackendConfiguration.standard(for: kind)
        configuration.cpuMovesFromServer = cpuMovesFromServer
        let defaults = defaults ?? UserDefaults(suiteName: "SquareOffTests.\(UUID().uuidString)")!
        return Backend(configuration: configuration, api: api, matcher: UnusedMatcher(),
                       tokenStore: InMemoryTokenStore(token: token), guestTokens: InMemoryTokenStore(token: guestToken),
                       roomServer: nil, defaults: defaults)
    }
}

/// A JWT-shaped string whose payload carries `exp`; the signature is garbage (never verified here).
func fakeJWT(expiringAt date: Date) -> String {
    let payload = try! JSONSerialization.data(withJSONObject: ["sub": "x", "exp": Int(date.timeIntervalSince1970)])
    let b64 = { (d: Data) in d.base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_") }
    return "\(b64(Data(#"{"alg":"HS256"}"#.utf8))).\(b64(payload)).sig"
}
