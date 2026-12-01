import Foundation

// Friends, presence, the inbox and challenges (web `friendsAPI.ts`, `inboxAPI.ts`,
// `correspondenceAPI.ts`). Every route here needs a signed-in account: a guest session gets
// 401 `account_required`. Timestamps are UTC strings with a `+00:00` offset.

/// How one player appears to another: the handle, an optional display name and a colour.
public struct PlayerSummary: Codable, Sendable, Hashable, Identifiable {
    public let userID: String
    public let username: String
    /// The optional name shown under the handle; nil for most players.
    public let displayName: String?
    public let color: String

    public var id: String { userID }

    public init(userID: String, username: String, displayName: String? = nil, color: String) {
        self.userID = userID
        self.username = username
        self.displayName = displayName
        self.color = color
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case username
        case displayName = "display_name"
        case color
    }
}

public struct Friend: Codable, Sendable, Hashable, Identifiable {
    public let card: PlayerSummary
    public let friendsSince: String
    /// True when the friend was seen in the last minute and a half and shows their presence.
    public let online: Bool

    public var id: String { card.userID }

    public init(card: PlayerSummary, friendsSince: String, online: Bool) {
        self.card = card
        self.friendsSince = friendsSince
        self.online = online
    }

    enum CodingKeys: String, CodingKey {
        case friendsSince = "friends_since"
        case online
    }

    public init(from decoder: Decoder) throws {
        card = try PlayerSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        friendsSince = try c.decodeIfPresent(String.self, forKey: .friendsSince) ?? ""
        online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(friendsSince, forKey: .friendsSince)
        try c.encode(online, forKey: .online)
    }
}

/// A request someone sent to this player.
public struct IncomingFriendRequest: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let createdAt: String
    public let from: PlayerSummary

    public init(id: Int, createdAt: String, from: PlayerSummary) {
        self.id = id
        self.createdAt = createdAt
        self.from = from
    }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case from
    }
}

/// A request this player sent. A declined one stays here for seven days, reading as pending.
public struct OutgoingFriendRequest: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let createdAt: String
    public let to: PlayerSummary

    public init(id: Int, createdAt: String, to: PlayerSummary) {
        self.id = id
        self.createdAt = createdAt
        self.to = to
    }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case to
    }
}

/// `GET /friends`.
public struct FriendsList: Codable, Sendable, Equatable {
    public let friends: [Friend]
    public let incoming: [IncomingFriendRequest]
    public let outgoing: [OutgoingFriendRequest]

    public init(friends: [Friend] = [], incoming: [IncomingFriendRequest] = [], outgoing: [OutgoingFriendRequest] = []) {
        self.friends = friends
        self.incoming = incoming
        self.outgoing = outgoing
    }
}

/// `POST /friends/requests`: exactly one of an exact username or an add-me code.
public struct SendFriendRequest: Codable, Sendable, Equatable {
    public let username: String?
    public let code: String?

    public static func username(_ username: String) -> SendFriendRequest { .init(username: username, code: nil) }
    public static func code(_ code: String) -> SendFriendRequest { .init(username: nil, code: code) }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(username, forKey: .username)
        try c.encodeIfPresent(code, forKey: .code)
    }

    enum CodingKeys: String, CodingKey { case username, code }
}

/// `status` is `pending`, or `accepted` when the other player had already asked.
public struct FriendRequestResult: Codable, Sendable, Equatable {
    public let status: String
    public let user: PlayerSummary

    public var isAccepted: Bool { status == "accepted" }

    public init(status: String, user: PlayerSummary) {
        self.status = status
        self.user = user
    }
}

public struct BlockedPlayer: Codable, Sendable, Hashable, Identifiable {
    public let card: PlayerSummary
    public let blockedAt: String

    public var id: String { card.userID }

    public init(card: PlayerSummary, blockedAt: String) {
        self.card = card
        self.blockedAt = blockedAt
    }

    enum CodingKeys: String, CodingKey { case blockedAt = "blocked_at" }

    public init(from decoder: Decoder) throws {
        card = try PlayerSummary(from: decoder)
        blockedAt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .blockedAt) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(blockedAt, forKey: .blockedAt)
    }
}

struct BlocksResponse: Codable, Sendable {
    let blocks: [BlockedPlayer]
}

struct UserIDRequest: Codable, Sendable {
    let userID: String

    enum CodingKeys: String, CodingKey { case userID = "user_id" }
}

public enum ReportReason: String, Codable, Sendable, CaseIterable, Identifiable {
    case harassment
    case offensiveName = "offensive_name"
    case cheating
    case spam
    case other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .harassment: "Harassment"
        case .offensiveName: "Offensive name"
        case .cheating: "Cheating"
        case .spam: "Spam"
        case .other: "Something else"
        }
    }
}

/// `POST /friends/reports`. The report goes to the admins; the player is not told who sent it.
public struct ReportRequest: Codable, Sendable, Equatable {
    public let userID: String
    public let reason: ReportReason
    public let note: String?

    public init(userID: String, reason: ReportReason, note: String? = nil) {
        self.userID = userID
        self.reason = reason
        self.note = note
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(userID, forKey: .userID)
        try c.encode(reason, forKey: .reason)
        try c.encodeIfPresent(note, forKey: .note)
    }

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case reason, note
    }
}

public struct ReportResponse: Codable, Sendable, Equatable {
    public let id: Int
    public let message: String

    public init(id: Int, message: String) {
        self.id = id
        self.message = message
    }
}

/// The player's add-me code. `url` follows the server's own settings, so the app builds the link
/// it shares from the code instead.
public struct FriendCode: Codable, Sendable, Equatable {
    public let code: String
    public let url: String?

    public init(code: String, url: String? = nil) {
        self.code = code
        self.url = url
    }
}

/// `GET /friends/code/{code}`: who a code belongs to, before anything is sent.
public struct FriendCodeOwner: Codable, Sendable, Equatable {
    public let card: PlayerSummary
    public let isSelf: Bool
    public let alreadyFriends: Bool

    public init(card: PlayerSummary, isSelf: Bool, alreadyFriends: Bool) {
        self.card = card
        self.isSelf = isSelf
        self.alreadyFriends = alreadyFriends
    }

    enum CodingKeys: String, CodingKey {
        case isSelf = "is_self"
        case alreadyFriends = "already_friends"
    }

    public init(from decoder: Decoder) throws {
        card = try PlayerSummary(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isSelf = try c.decodeIfPresent(Bool.self, forKey: .isSelf) ?? false
        alreadyFriends = try c.decodeIfPresent(Bool.self, forKey: .alreadyFriends) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        try card.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isSelf, forKey: .isSelf)
        try c.encode(alreadyFriends, forKey: .alreadyFriends)
    }
}

/// `GET /account/settings`: presence and what the player wants to be told about. All default on.
public struct AccountSettings: Codable, Sendable, Equatable {
    public var showOnline: Bool
    public var emailFriendRequests: Bool
    public var emailChallenges: Bool
    public var emailYourMove: Bool
    public var emailReminders: Bool
    public var pushFriendRequests: Bool
    public var pushChallenges: Bool
    public var pushYourMove: Bool
    public var pushReminders: Bool

    public init(showOnline: Bool = true, emailFriendRequests: Bool = true, emailChallenges: Bool = true, emailYourMove: Bool = true,
                emailReminders: Bool = true, pushFriendRequests: Bool = true, pushChallenges: Bool = true, pushYourMove: Bool = true,
                pushReminders: Bool = true) {
        self.showOnline = showOnline
        self.emailFriendRequests = emailFriendRequests
        self.emailChallenges = emailChallenges
        self.emailYourMove = emailYourMove
        self.emailReminders = emailReminders
        self.pushFriendRequests = pushFriendRequests
        self.pushChallenges = pushChallenges
        self.pushYourMove = pushYourMove
        self.pushReminders = pushReminders
    }

    enum CodingKeys: String, CodingKey {
        case showOnline = "show_online"
        case emailFriendRequests = "email_friend_requests"
        case emailChallenges = "email_challenges"
        case emailYourMove = "email_your_move"
        case emailReminders = "email_reminders"
        case pushFriendRequests = "push_friend_requests"
        case pushChallenges = "push_challenges"
        case pushYourMove = "push_your_move"
        case pushReminders = "push_reminders"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: key) ?? true }
        showOnline = try flag(.showOnline)
        emailFriendRequests = try flag(.emailFriendRequests)
        emailChallenges = try flag(.emailChallenges)
        emailYourMove = try flag(.emailYourMove)
        emailReminders = try flag(.emailReminders)
        pushFriendRequests = try flag(.pushFriendRequests)
        pushChallenges = try flag(.pushChallenges)
        pushYourMove = try flag(.pushYourMove)
        pushReminders = try flag(.pushReminders)
    }
}

/// `PATCH /account/settings`: any non-empty subset (an empty body is 422 `invalid_settings`).
public struct AccountSettingsUpdate: Codable, Sendable, Equatable {
    public var showOnline: Bool?
    public var pushFriendRequests: Bool?
    public var pushChallenges: Bool?
    public var pushYourMove: Bool?
    public var pushReminders: Bool?

    public init(showOnline: Bool? = nil, pushFriendRequests: Bool? = nil, pushChallenges: Bool? = nil,
                pushYourMove: Bool? = nil, pushReminders: Bool? = nil) {
        self.showOnline = showOnline
        self.pushFriendRequests = pushFriendRequests
        self.pushChallenges = pushChallenges
        self.pushYourMove = pushYourMove
        self.pushReminders = pushReminders
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AccountSettings.CodingKeys.self)
        try c.encodeIfPresent(showOnline, forKey: .showOnline)
        try c.encodeIfPresent(pushFriendRequests, forKey: .pushFriendRequests)
        try c.encodeIfPresent(pushChallenges, forKey: .pushChallenges)
        try c.encodeIfPresent(pushYourMove, forKey: .pushYourMove)
        try c.encodeIfPresent(pushReminders, forKey: .pushReminders)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AccountSettings.CodingKeys.self)
        showOnline = try c.decodeIfPresent(Bool.self, forKey: .showOnline)
        pushFriendRequests = try c.decodeIfPresent(Bool.self, forKey: .pushFriendRequests)
        pushChallenges = try c.decodeIfPresent(Bool.self, forKey: .pushChallenges)
        pushYourMove = try c.decodeIfPresent(Bool.self, forKey: .pushYourMove)
        pushReminders = try c.decodeIfPresent(Bool.self, forKey: .pushReminders)
    }
}

public enum ChallengeMode: String, Codable, Sendable {
    /// An invitation into a room the challenger is hosting right now.
    case live
    /// A turn-based game, one move at a time over days.
    case correspondence
}

/// `GET /inbox`: what is waiting for the player. Each call also marks the player online.
public struct Inbox: Codable, Sendable, Equatable {
    public struct Counts: Codable, Sendable, Equatable {
        public let friendRequests: Int
        public let challenges: Int
        public let yourMove: Int

        public init(friendRequests: Int = 0, challenges: Int = 0, yourMove: Int = 0) {
            self.friendRequests = friendRequests
            self.challenges = challenges
            self.yourMove = yourMove
        }

        enum CodingKeys: String, CodingKey {
            case friendRequests = "friend_requests"
            case challenges
            case yourMove = "your_move"
        }
    }

    public struct ChallengeEntry: Codable, Sendable, Hashable, Identifiable {
        public let id: Int
        public let from: PlayerSummary
        public let mode: String
        public let boardSize: Int
        public let secondsPerMove: Int
        /// The room to join, for a live invitation.
        public let roomCode: Int?
        public let expiresAt: String

        public var isLive: Bool { mode == ChallengeMode.live.rawValue }

        public init(id: Int, from: PlayerSummary, mode: String, boardSize: Int, secondsPerMove: Int, roomCode: Int?, expiresAt: String) {
            self.id = id
            self.from = from
            self.mode = mode
            self.boardSize = boardSize
            self.secondsPerMove = secondsPerMove
            self.roomCode = roomCode
            self.expiresAt = expiresAt
        }

        enum CodingKeys: String, CodingKey {
            case id, from, mode
            case boardSize = "board_size"
            case secondsPerMove = "seconds_per_move"
            case roomCode = "room_code"
            case expiresAt = "expires_at"
        }
    }

    public struct GameEntry: Codable, Sendable, Hashable, Identifiable {
        public let gameID: Int
        public let opponent: PlayerSummary
        public let boardSize: Int
        public let ply: Int
        public let yourMove: Bool
        public let deadlineAt: String?

        public var id: Int { gameID }

        public init(gameID: Int, opponent: PlayerSummary, boardSize: Int, ply: Int, yourMove: Bool, deadlineAt: String?) {
            self.gameID = gameID
            self.opponent = opponent
            self.boardSize = boardSize
            self.ply = ply
            self.yourMove = yourMove
            self.deadlineAt = deadlineAt
        }

        enum CodingKeys: String, CodingKey {
            case gameID = "game_id"
            case opponent
            case boardSize = "board_size"
            case ply
            case yourMove = "your_move"
            case deadlineAt = "deadline_at"
        }
    }

    public let serverTime: String
    /// Seconds to wait before the next poll (never less than 5).
    public let pollAfterS: Int
    public let counts: Counts
    public let friendRequests: [IncomingFriendRequest]
    public let challenges: [ChallengeEntry]
    public let games: [GameEntry]
    /// User ids of the friends who are online now.
    public let friendsOnline: [String]

    public init(serverTime: String = "", pollAfterS: Int = 25, counts: Counts = Counts(), friendRequests: [IncomingFriendRequest] = [],
                challenges: [ChallengeEntry] = [], games: [GameEntry] = [], friendsOnline: [String] = []) {
        self.serverTime = serverTime
        self.pollAfterS = pollAfterS
        self.counts = counts
        self.friendRequests = friendRequests
        self.challenges = challenges
        self.games = games
        self.friendsOnline = friendsOnline
    }

    enum CodingKeys: String, CodingKey {
        case serverTime = "server_time"
        case pollAfterS = "poll_after_s"
        case counts
        case friendRequests = "friend_requests"
        case challenges, games
        case friendsOnline = "friends_online"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverTime = try c.decodeIfPresent(String.self, forKey: .serverTime) ?? ""
        pollAfterS = try c.decodeIfPresent(Int.self, forKey: .pollAfterS) ?? 25
        counts = try c.decodeIfPresent(Counts.self, forKey: .counts) ?? Counts()
        friendRequests = try c.decodeIfPresent([IncomingFriendRequest].self, forKey: .friendRequests) ?? []
        challenges = try c.decodeIfPresent([ChallengeEntry].self, forKey: .challenges) ?? []
        games = try c.decodeIfPresent([GameEntry].self, forKey: .games) ?? []
        friendsOnline = try c.decodeIfPresent([String].self, forKey: .friendsOnline) ?? []
    }
}

/// A challenge as its two players see it.
public struct Challenge: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let from: PlayerSummary
    public let to: PlayerSummary
    public let mode: String
    public let boardSize: Int
    public let secondsPerMove: Int
    public let roomCode: Int?
    public let firstMover: String
    public let status: String
    public let gameID: Int?
    public let rematchOfGameID: Int?
    public let createdAt: String
    public let expiresAt: String

    public var isLive: Bool { mode == ChallengeMode.live.rawValue }

    public init(id: Int, from: PlayerSummary, to: PlayerSummary, mode: String, boardSize: Int, secondsPerMove: Int, roomCode: Int? = nil,
                firstMover: String = "random", status: String = "pending", gameID: Int? = nil, rematchOfGameID: Int? = nil,
                createdAt: String = "", expiresAt: String = "") {
        self.id = id
        self.from = from
        self.to = to
        self.mode = mode
        self.boardSize = boardSize
        self.secondsPerMove = secondsPerMove
        self.roomCode = roomCode
        self.firstMover = firstMover
        self.status = status
        self.gameID = gameID
        self.rematchOfGameID = rematchOfGameID
        self.createdAt = createdAt
        self.expiresAt = expiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id, from, to, mode
        case boardSize = "board_size"
        case secondsPerMove = "seconds_per_move"
        case roomCode = "room_code"
        case firstMover = "first_mover"
        case status
        case gameID = "game_id"
        case rematchOfGameID = "rematch_of_game_id"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }
}

/// `GET /challenges`: pending ones only, newest first.
public struct ChallengesList: Codable, Sendable, Equatable {
    public let incoming: [Challenge]
    public let outgoing: [Challenge]

    public init(incoming: [Challenge] = [], outgoing: [Challenge] = []) {
        self.incoming = incoming
        self.outgoing = outgoing
    }
}

/// `POST /challenges`.
public struct NewChallenge: Codable, Sendable, Equatable {
    public var toUserID: String?
    public var mode: ChallengeMode
    public var boardSize: Int?
    public var secondsPerMove: Int?
    /// `random`, `challenger` or `challengee`.
    public var firstMover: String?
    public var roomCode: Int?
    public var rematchOfGameID: Int?

    /// Invites a friend into the room the caller is hosting.
    public static func live(to userID: String, roomCode: Int) -> NewChallenge {
        NewChallenge(toUserID: userID, mode: .live, roomCode: roomCode)
    }

    public init(toUserID: String? = nil, mode: ChallengeMode, boardSize: Int? = nil, secondsPerMove: Int? = nil,
                firstMover: String? = nil, roomCode: Int? = nil, rematchOfGameID: Int? = nil) {
        self.toUserID = toUserID
        self.mode = mode
        self.boardSize = boardSize
        self.secondsPerMove = secondsPerMove
        self.firstMover = firstMover
        self.roomCode = roomCode
        self.rematchOfGameID = rematchOfGameID
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(toUserID, forKey: .toUserID)
        try c.encode(mode, forKey: .mode)
        try c.encodeIfPresent(boardSize, forKey: .boardSize)
        try c.encodeIfPresent(secondsPerMove, forKey: .secondsPerMove)
        try c.encodeIfPresent(firstMover, forKey: .firstMover)
        try c.encodeIfPresent(roomCode, forKey: .roomCode)
        try c.encodeIfPresent(rematchOfGameID, forKey: .rematchOfGameID)
    }

    enum CodingKeys: String, CodingKey {
        case toUserID = "to_user_id"
        case mode
        case boardSize = "board_size"
        case secondsPerMove = "seconds_per_move"
        case firstMover = "first_mover"
        case roomCode = "room_code"
        case rematchOfGameID = "rematch_of_game_id"
    }
}

/// `POST /challenges/{id}/accept`: the room to join (live) or the game that started.
public struct ChallengeAccepted: Codable, Sendable, Equatable {
    public let mode: String
    public let roomCode: Int?
    public let gameID: Int?

    public init(mode: String, roomCode: Int? = nil, gameID: Int? = nil) {
        self.mode = mode
        self.roomCode = roomCode
        self.gameID = gameID
    }

    enum CodingKeys: String, CodingKey {
        case mode
        case roomCode = "room_code"
        case gameID = "game_id"
    }
}
