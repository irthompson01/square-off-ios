import Foundation

/// One account's social state in the mock.
struct MockSocial: Sendable {
    var friends: [Friend] = []
    var incoming: [IncomingFriendRequest] = []
    var outgoing: [OutgoingFriendRequest] = []
    var blocks: [BlockedPlayer] = []
    var settings = AccountSettings()
    var code = ""
    var challengesIn: [Challenge] = []
    var challengesOut: [Challenge] = []
    var reports: [ReportRequest] = []
}

/// Friends, presence, the inbox and live invitations, simulated. Besides real mock accounts
/// (which can befriend each other, for two-sided tests) there is a small cast of players who
/// only exist here: the demo account starts with two of them as friends and a request from a
/// third, so every state of the Friends screen has something to show.
public extension MockSquareOffAPI {
    /// The cast. `zoe` accepts at once (she "had already asked"); the others never answer.
    static let socialDirectory: [PlayerSummary] = [
        PlayerSummary(userID: "mock-user-mia", username: "mia", displayName: "Mia K.", color: "#DD5144"),
        PlayerSummary(userID: "mock-user-sam", username: "sam_plays", color: "#1DA462"),
        PlayerSummary(userID: "mock-user-lee", username: "lee", color: "#FFCD46"),
        PlayerSummary(userID: "mock-user-kai", username: "kai", color: "#8B5CF6"),
        PlayerSummary(userID: "mock-user-noa", username: "noa", displayName: "Noa", color: "#EC4899"),
        PlayerSummary(userID: "mock-user-zoe", username: "zoe", color: "#06B6D4"),
    ]
    /// `noa`'s add-me code, for the link flow.
    static let demoFriendCode = "ABCDEFGHJK"
    static let friendLimit = 200
    static let pendingRequestLimit = 50

    internal static func utcTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date).replacingOccurrences(of: "Z", with: "+00:00")
    }

    // MARK: Settings

    func accountSettings() async throws -> AccountSettings {
        try await pause()
        return state(of: try currentUser().id).settings
    }

    func updateAccountSettings(_ update: AccountSettingsUpdate) async throws -> AccountSettings {
        try await pause()
        let user = try currentUser()
        let values = [update.showOnline, update.pushFriendRequests, update.pushChallenges, update.pushYourMove, update.pushReminders]
        guard values.contains(where: { $0 != nil }) else {
            throw APIError.http(status: 422, body: #"{"detail":"invalid_settings"}"#)
        }
        var settings = state(of: user.id).settings
        if let value = update.showOnline { settings.showOnline = value }
        if let value = update.pushFriendRequests { settings.pushFriendRequests = value }
        if let value = update.pushChallenges { settings.pushChallenges = value }
        if let value = update.pushYourMove { settings.pushYourMove = value }
        if let value = update.pushReminders { settings.pushReminders = value }
        social[user.id]?.settings = settings
        return settings
    }

    // MARK: Friends

    func friends() async throws -> FriendsList {
        try await pause()
        let mine = state(of: try currentUser().id)
        return FriendsList(friends: mine.friends.sorted { $0.card.username.lowercased() < $1.card.username.lowercased() },
                           incoming: mine.incoming.reversed(), outgoing: mine.outgoing.reversed())
    }

    func sendFriendRequest(_ request: SendFriendRequest) async throws -> FriendRequestResult {
        try await pause()
        let user = try currentUser()
        guard (request.username == nil) != (request.code == nil) else {
            throw APIError.http(status: 422, body: #"{"detail":[{"msg":"Value error, send exactly one of username or code"}]}"#)
        }
        let target: PlayerSummary?
        if let username = request.username {
            target = card(username: username)
        } else {
            target = card(code: request.code?.uppercased() ?? "")
        }
        guard let target else { throw APIError.http(status: 404, body: #"{"detail":"user_not_found"}"#) }
        guard target.userID != user.id else { throw APIError.http(status: 409, body: #"{"detail":"cannot_friend_self"}"#) }
        var mine = state(of: user.id)
        guard !mine.blocks.contains(where: { $0.card.userID == target.userID }) else {
            throw APIError.http(status: 409, body: #"{"detail":"user_blocked"}"#)
        }
        guard !mine.friends.contains(where: { $0.card.userID == target.userID }) else {
            throw APIError.http(status: 409, body: #"{"detail":"already_friends"}"#)
        }
        guard !mine.outgoing.contains(where: { $0.to.userID == target.userID }) else {
            throw APIError.http(status: 409, body: #"{"detail":"request_pending"}"#)
        }
        guard mine.friends.count < Self.friendLimit else { throw APIError.http(status: 409, body: #"{"detail":"friend_limit_reached"}"#) }
        guard mine.outgoing.count < Self.pendingRequestLimit else {
            throw APIError.http(status: 409, body: #"{"detail":"request_limit_reached"}"#)
        }

        // The other player had already asked (or is `zoe`): the two are friends at once.
        if mine.incoming.contains(where: { $0.from.userID == target.userID }) || target.username == "zoe" {
            befriend(user.id, target.userID)
            return FriendRequestResult(status: "accepted", user: target)
        }
        let id = nextSocialID
        nextSocialID += 1
        let now = Self.utcTimestamp(Date())
        mine.outgoing.append(OutgoingFriendRequest(id: id, createdAt: now, to: target))
        social[user.id] = mine
        // A real mock account sees it, unless it has blocked the sender (who is never told).
        if isAccount(target.userID), !state(of: target.userID).blocks.contains(where: { $0.card.userID == user.id }) {
            social[target.userID]?.incoming.append(IncomingFriendRequest(id: id, createdAt: now, from: user.card))
        }
        return FriendRequestResult(status: "pending", user: target)
    }

    func acceptFriendRequest(id: Int) async throws {
        try await pause()
        let user = try currentUser()
        guard let request = state(of: user.id).incoming.first(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"request_not_found"}"#)
        }
        guard state(of: user.id).friends.count < Self.friendLimit else {
            throw APIError.http(status: 409, body: #"{"detail":"friend_limit_reached"}"#)
        }
        befriend(user.id, request.from.userID)
    }

    func declineFriendRequest(id: Int) async throws {
        try await pause()
        let user = try currentUser()
        guard state(of: user.id).incoming.contains(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"request_not_found"}"#)
        }
        // Silent: the sender keeps seeing it as pending.
        social[user.id]?.incoming.removeAll { $0.id == id }
    }

    func cancelFriendRequest(id: Int) async throws {
        try await pause()
        let user = try currentUser()
        guard let request = state(of: user.id).outgoing.first(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"request_not_found"}"#)
        }
        social[user.id]?.outgoing.removeAll { $0.id == id }
        social[request.to.userID]?.incoming.removeAll { $0.id == id }
    }

    func removeFriend(userID: String) async throws {
        try await pause()
        let user = try currentUser()
        guard state(of: user.id).friends.contains(where: { $0.card.userID == userID }) else {
            throw APIError.http(status: 404, body: #"{"detail":"not_friends"}"#)
        }
        social[user.id]?.friends.removeAll { $0.card.userID == userID }
        social[userID]?.friends.removeAll { $0.card.userID == user.id }
    }

    func blockedPlayers() async throws -> [BlockedPlayer] {
        try await pause()
        return state(of: try currentUser().id).blocks
    }

    func blockPlayer(userID: String) async throws {
        try await pause()
        let user = try currentUser()
        guard userID != user.id else { throw APIError.http(status: 409, body: #"{"detail":"cannot_friend_self"}"#) }
        guard let target = card(id: userID) else { return }
        var mine = state(of: user.id)
        guard !mine.blocks.contains(where: { $0.card.userID == userID }) else { return }
        mine.blocks.append(BlockedPlayer(card: target, blockedAt: Self.utcTimestamp(Date())))
        mine.friends.removeAll { $0.card.userID == userID }
        mine.incoming.removeAll { $0.from.userID == userID }
        mine.outgoing.removeAll { $0.to.userID == userID }
        mine.challengesIn.removeAll { $0.from.userID == userID }
        mine.challengesOut.removeAll { $0.to.userID == userID }
        social[user.id] = mine
        abortTurnGames(between: user.id, and: userID)
        if var theirs = social[userID] {
            theirs.friends.removeAll { $0.card.userID == user.id }
            theirs.incoming.removeAll { $0.from.userID == user.id }
            theirs.challengesIn.removeAll { $0.from.userID == user.id }
            theirs.challengesOut.removeAll { $0.to.userID == user.id }
            social[userID] = theirs
        }
    }

    func unblockPlayer(userID: String) async throws {
        try await pause()
        let user = try currentUser()
        _ = state(of: user.id)
        social[user.id]?.blocks.removeAll { $0.card.userID == userID }
    }

    func reportPlayer(_ request: ReportRequest) async throws -> ReportResponse {
        try await pause()
        let user = try currentUser()
        guard request.userID != user.id, card(id: request.userID) != nil else {
            throw APIError.http(status: 404, body: #"{"detail":"user_not_found"}"#)
        }
        _ = state(of: user.id)
        social[user.id]?.reports.append(request)
        let id = nextSocialID
        nextSocialID += 1
        return ReportResponse(id: id, message: "Report received")
    }

    /// Reports the current account filed (tests).
    func filedReports() async -> [ReportRequest] {
        guard let user = try? currentUser() else { return [] }
        return state(of: user.id).reports
    }

    // MARK: Add-me code

    func friendCode() async throws -> FriendCode {
        try await pause()
        let code = state(of: try currentUser().id).code
        return FriendCode(code: code, url: "https://square-off.com/friends/add/\(code)")
    }

    func rotateFriendCode() async throws -> FriendCode {
        try await pause()
        let user = try currentUser()
        _ = state(of: user.id)
        let code = Self.makeCode()
        social[user.id]?.code = code
        return FriendCode(code: code, url: "https://square-off.com/friends/add/\(code)")
    }

    func friendCodeOwner(code: String) async throws -> FriendCodeOwner {
        try await pause()
        let user = try currentUser()
        guard let owner = card(code: code.uppercased()) else {
            throw APIError.http(status: 404, body: #"{"detail":"user_not_found"}"#)
        }
        return FriendCodeOwner(card: owner, isSelf: owner.userID == user.id,
                               alreadyFriends: state(of: user.id).friends.contains { $0.card.userID == owner.userID })
    }

    // MARK: Inbox and challenges

    func inbox() async throws -> Inbox {
        try await pause()
        let user = try currentUser()
        settleCast(for: user.id)
        let mine = state(of: user.id)
        let games = activeTurnGames(of: user.id).map { game in
            Inbox.GameEntry(gameID: game.id, opponent: game.opponent(of: user.id).card, boardSize: game.boardSize, ply: game.turns.count,
                            yourMove: game.toMove?.card.userID == user.id, deadlineAt: Self.utcTimestamp(game.deadline))
        }
        let challenges = mine.challengesIn.map {
            Inbox.ChallengeEntry(id: $0.id, from: $0.from, mode: $0.mode, boardSize: $0.boardSize, secondsPerMove: $0.secondsPerMove,
                                 roomCode: $0.roomCode, expiresAt: $0.expiresAt)
        }
        return Inbox(serverTime: Self.utcTimestamp(Date()), pollAfterS: 25,
                     counts: .init(friendRequests: mine.incoming.count, challenges: challenges.count, yourMove: games.filter(\.yourMove).count),
                     friendRequests: mine.incoming.reversed(), challenges: challenges, games: games,
                     friendsOnline: mine.friends.filter(\.online).map(\.card.userID))
    }

    func challenges() async throws -> ChallengesList {
        try await pause()
        let user = try currentUser()
        settleCast(for: user.id)
        let mine = state(of: user.id)
        return ChallengesList(incoming: mine.challengesIn.reversed(), outgoing: mine.challengesOut.reversed())
    }

    func createChallenge(_ challenge: NewChallenge) async throws -> Challenge {
        try await pause()
        let user = try currentUser()
        var mine = state(of: user.id)
        var challenge = challenge
        // A rematch copies the opponent, the board and the pace; whoever moved second moves first.
        if let rematchOf = challenge.rematchOfGameID {
            guard challenge.mode == .correspondence, let old = turnGames[rematchOf], old.status != "active",
                  old.seats.contains(where: { $0.card.userID == user.id }) else {
                throw APIError.http(status: 422, body: #"{"detail":"invalid_challenge"}"#)
            }
            challenge.toUserID = old.opponent(of: user.id).card.userID
            challenge.boardSize = old.boardSize
            challenge.secondsPerMove = old.secondsPerMove
            challenge.firstMover = old.seats[0].card.userID == user.id ? "challengee" : "challenger"
        }
        guard let targetID = challenge.toUserID, targetID != user.id, let target = card(id: targetID) else {
            throw APIError.http(status: 422, body: #"{"detail":"invalid_challenge"}"#)
        }
        guard mine.friends.contains(where: { $0.card.userID == targetID }) else {
            throw APIError.http(status: 403, body: #"{"detail":"not_friends"}"#)
        }
        let isLive = challenge.mode == .live
        let boardSize = challenge.boardSize ?? TurnBasedOptions.defaultBoardSize
        let pace = challenge.secondsPerMove ?? TurnBasedOptions.defaultPace
        if isLive {
            guard challenge.roomCode != nil else { throw APIError.http(status: 422, body: #"{"detail":"invalid_challenge"}"#) }
        } else {
            guard TurnBasedOptions.boardSizes.contains(boardSize), TurnBasedOptions.paces.contains(pace),
                  ["random", "challenger", "challengee"].contains(challenge.firstMover ?? "random") else {
                throw APIError.http(status: 422, body: #"{"detail":"invalid_challenge"}"#)
            }
            guard activeTurnGames(of: user.id).count < 20 else { throw APIError.http(status: 409, body: #"{"detail":"game_limit_reached"}"#) }
        }
        guard !mine.challengesOut.contains(where: { $0.to.userID == targetID && $0.mode == challenge.mode.rawValue }) else {
            throw APIError.http(status: 409, body: #"{"detail":"challenge_pending"}"#)
        }
        guard mine.challengesOut.count < 10 else { throw APIError.http(status: 409, body: #"{"detail":"challenge_limit_reached"}"#) }
        let id = nextSocialID
        nextSocialID += 1
        let now = Date()
        let created = Challenge(id: id, from: user.card, to: target, mode: challenge.mode.rawValue, boardSize: boardSize,
                                secondsPerMove: isLive ? 0 : pace, roomCode: isLive ? challenge.roomCode : nil,
                                firstMover: isLive ? "challenger" : (challenge.firstMover ?? "random"), status: "pending",
                                rematchOfGameID: challenge.rematchOfGameID, createdAt: Self.utcTimestamp(now),
                                expiresAt: Self.utcTimestamp(now.addingTimeInterval(isLive ? 300 : 7 * 86_400)))
        mine.challengesOut.append(created)
        social[user.id] = mine
        if isAccount(targetID) {
            _ = state(of: targetID)
            social[targetID]?.challengesIn.append(created)
        }
        return created
    }

    func acceptChallenge(id: Int) async throws -> ChallengeAccepted {
        try await pause()
        let user = try currentUser()
        guard let challenge = state(of: user.id).challengesIn.first(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"challenge_not_found"}"#)
        }
        social[user.id]?.challengesIn.removeAll { $0.id == id }
        social[challenge.from.userID]?.challengesOut.removeAll { $0.id == id }
        if !challenge.isLive {
            return ChallengeAccepted(mode: challenge.mode, gameID: startTurnGame(from: challenge).id)
        }
        guard let room = challenge.roomCode else { throw APIError.http(status: 409, body: #"{"detail":"challenge_expired"}"#) }
        return ChallengeAccepted(mode: challenge.mode, roomCode: room)
    }

    func declineChallenge(id: Int) async throws {
        try await pause()
        let user = try currentUser()
        guard let challenge = state(of: user.id).challengesIn.first(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"challenge_not_found"}"#)
        }
        social[user.id]?.challengesIn.removeAll { $0.id == id }
        social[challenge.from.userID]?.challengesOut.removeAll { $0.id == id }
    }

    func cancelChallenge(id: Int) async throws {
        try await pause()
        let user = try currentUser()
        guard let challenge = state(of: user.id).challengesOut.first(where: { $0.id == id }) else {
            throw APIError.http(status: 404, body: #"{"detail":"challenge_not_found"}"#)
        }
        social[user.id]?.challengesOut.removeAll { $0.id == id }
        social[challenge.to.userID]?.challengesIn.removeAll { $0.id == id }
    }

    /// Debug and tests: a live invitation from one of the cast lands in the current account's
    /// inbox, pointing at `roomCode` (seed a bot room with that code to make it joinable).
    @discardableResult
    func seedIncomingLiveChallenge(from username: String = "mia", roomCode: Int, boardSize: Int = 8) async -> Challenge? {
        guard let user = try? currentUser(), let sender = card(username: username) else { return nil }
        _ = state(of: user.id)
        let id = nextSocialID
        nextSocialID += 1
        let now = Date()
        let challenge = Challenge(id: id, from: sender, to: user.card, mode: ChallengeMode.live.rawValue, boardSize: boardSize,
                                  secondsPerMove: 0, roomCode: roomCode, firstMover: "challenger",
                                  createdAt: Self.utcTimestamp(now), expiresAt: Self.utcTimestamp(now.addingTimeInterval(300)))
        social[user.id]?.challengesIn.append(challenge)
        return challenge
    }

    // MARK: Internals

    /// The account's state, created on first use. The demo account starts with company.
    internal func state(of userID: String) -> MockSocial {
        if let existing = social[userID] { return existing }
        var fresh = MockSocial()
        fresh.code = Self.makeCode()
        if userID == Self.demoUserID {
            let cast = Self.socialDirectory
            let now = Date()
            fresh.friends = [
                Friend(card: cast[0], friendsSince: Self.utcTimestamp(now.addingTimeInterval(-20 * 86_400)), online: true),
                Friend(card: cast[1], friendsSince: Self.utcTimestamp(now.addingTimeInterval(-6 * 86_400)), online: false),
            ]
            fresh.incoming = [IncomingFriendRequest(id: nextSocialID, createdAt: Self.utcTimestamp(now.addingTimeInterval(-3_600)), from: cast[2])]
            nextSocialID += 1
            social[userID] = fresh
            seedTurnGames(for: userID)
            return fresh
        }
        social[userID] = fresh
        return fresh
    }

    internal func purgeSocial(of userID: String) {
        social[userID] = nil
        for key in social.keys {
            social[key]?.friends.removeAll { $0.card.userID == userID }
            social[key]?.incoming.removeAll { $0.from.userID == userID }
            social[key]?.outgoing.removeAll { $0.to.userID == userID }
            social[key]?.challengesIn.removeAll { $0.from.userID == userID }
            social[key]?.challengesOut.removeAll { $0.to.userID == userID }
        }
    }

    internal func isAccount(_ userID: String) -> Bool { users.contains { $0.id == userID } }

    internal func card(id: String) -> PlayerSummary? {
        users.first { $0.id == id }?.card ?? Self.socialDirectory.first { $0.userID == id }
    }

    internal func card(username: String) -> PlayerSummary? {
        let wanted = username.lowercased()
        return users.first { $0.username.lowercased() == wanted }?.card
            ?? Self.socialDirectory.first { $0.username.lowercased() == wanted }
    }

    private func card(code: String) -> PlayerSummary? {
        if code == Self.demoFriendCode { return Self.socialDirectory.first { $0.username == "noa" } }
        guard let owner = social.first(where: { $0.value.code == code })?.key else { return nil }
        return card(id: owner)
    }

    /// Makes two players friends and clears the requests between them.
    private func befriend(_ a: String, _ b: String) {
        guard let cardA = card(id: a), let cardB = card(id: b) else { return }
        let now = Self.utcTimestamp(Date())
        for (me, other) in [(a, cardB), (b, cardA)] where isAccount(me) {
            var mine = state(of: me)
            mine.incoming.removeAll { $0.from.userID == other.userID }
            mine.outgoing.removeAll { $0.to.userID == other.userID }
            if !mine.friends.contains(where: { $0.card.userID == other.userID }) {
                mine.friends.append(Friend(card: other, friendsSince: now, online: false))
            }
            social[me] = mine
        }
    }

    private static func makeCode() -> String {
        String((0..<10).map { _ in "ABCDEFGHJKMNPQRSTUVWXYZ23456789".randomElement() ?? "A" })
    }
}
