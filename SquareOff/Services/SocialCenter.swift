import Foundation
import Observation
import SquareOffNet

/// Friends, presence and what is waiting for the player. One polled route, the inbox, drives the
/// tab badge and the online dots, and is also what marks this player online: it runs only while
/// the app is in front and an account is signed in, and stops in the background.
@Observable
final class SocialCenter {
    private(set) var inbox = Inbox()
    private(set) var friends = FriendsList()
    private(set) var blocks: [BlockedPlayer] = []
    private(set) var code: FriendCode?
    private(set) var settings: AccountSettings?
    /// False until the friends list has loaded once for this account.
    private(set) var hasLoaded = false
    private(set) var loadError: String?
    /// Friends invited to the room this player is hosting, so the button can say "Invited".
    private(set) var invitedToRoom: Set<String> = []
    /// Live invitations the player waved away; they are declined on the server too.
    private var dismissedInvites: Set<Int> = []

    private let api: () -> any SquareOffAPI
    private let isSignedIn: () -> Bool
    private let sleep: (Duration) async -> Void
    private var pollTask: Task<Void, Never>?
    private var isActive = false

    init(api: @escaping () -> any SquareOffAPI, isSignedIn: @escaping () -> Bool,
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.api = api
        self.isSignedIn = isSignedIn
        self.sleep = sleep
    }

    // MARK: Derived

    /// What the Friends tab shows on its badge: requests and invitations to answer.
    var badge: Int { inbox.counts.friendRequests + inbox.counts.challenges }

    func isOnline(_ userID: String) -> Bool { inbox.friendsOnline.contains(userID) }

    /// Friends with those online now first, then by name.
    var friendsOnlineFirst: [Friend] {
        friends.friends.sorted { a, b in
            let (onlineA, onlineB) = (isOnline(a.id), isOnline(b.id))
            if onlineA != onlineB { return onlineA }
            return a.card.username.lowercased() < b.card.username.lowercased()
        }
    }

    /// The invitation to show over the app: the newest live one not waved away.
    var liveInvite: Inbox.ChallengeEntry? {
        inbox.challenges.first { $0.isLive && $0.roomCode != nil && !dismissedInvites.contains($0.id) }
    }

    // MARK: Polling

    /// The app came forward, or an account signed in.
    func activate() {
        isActive = true
        restartPolling()
    }

    /// The app left the screen: stop polling, so the player stops reading as online.
    func deactivate() {
        isActive = false
        pollTask?.cancel()
        pollTask = nil
    }

    /// The signed-in account changed: forget what belonged to the old one.
    func accountChanged() {
        inbox = Inbox()
        friends = FriendsList()
        blocks = []
        code = nil
        settings = nil
        hasLoaded = false
        loadError = nil
        invitedToRoom = []
        dismissedInvites = []
        restartPolling()
    }

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = nil
        guard isActive, isSignedIn() else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshInbox()
                let wait = max(5, self.inbox.pollAfterS)
                await self.sleep(.seconds(wait))
            }
        }
    }

    func refreshInbox() async {
        guard isSignedIn() else { return }
        guard let fresh = try? await api().inbox() else { return }
        let requestsChanged = fresh.friendRequests.map(\.id) != inbox.friendRequests.map(\.id)
        inbox = fresh
        // A new or vanished request means the lists moved too.
        if requestsChanged, hasLoaded { await loadFriends() }
    }

    // MARK: Friends

    func loadFriends() async {
        guard isSignedIn() else { return }
        do {
            friends = try await api().friends()
            hasLoaded = true
            loadError = nil
        } catch {
            if !hasLoaded { loadError = Self.message(for: error, fallback: "Could not load your friends.") }
        }
    }

    /// Everything the Friends tab shows. The add-me code and the block list are fetched once per
    /// account: their routes allow 60 calls an hour.
    func loadFriendsTab() async {
        guard isSignedIn() else { return }
        await loadFriends()
        await refreshInbox()
        if code == nil { code = try? await api().friendCode() }
        if blocks.isEmpty, let fetched = try? await api().blockedPlayers() { blocks = fetched }
    }

    /// Sends a request by exact username. Returns the line to show on success.
    func add(username: String) async throws -> String {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await api().sendFriendRequest(.username(name))
        await loadFriends()
        return result.isAccepted ? "You and \(result.user.username) are now friends" : "Request sent to \(result.user.username)"
    }

    func add(code: String) async throws -> String {
        let result = try await api().sendFriendRequest(.code(code))
        await loadFriends()
        return result.isAccepted ? "You and \(result.user.username) are now friends" : "Request sent to \(result.user.username)"
    }

    func accept(_ request: IncomingFriendRequest) async throws {
        try await api().acceptFriendRequest(id: request.id)
        await afterChange()
    }

    func decline(_ request: IncomingFriendRequest) async throws {
        try await api().declineFriendRequest(id: request.id)
        await afterChange()
    }

    func cancel(_ request: OutgoingFriendRequest) async throws {
        try await api().cancelFriendRequest(id: request.id)
        await loadFriends()
    }

    func remove(_ friend: Friend) async throws {
        try await api().removeFriend(userID: friend.id)
        await loadFriends()
    }

    func block(_ card: PlayerSummary) async throws {
        try await api().blockPlayer(userID: card.userID)
        if let fetched = try? await api().blockedPlayers() { blocks = fetched }
        await afterChange()
    }

    func unblock(_ player: BlockedPlayer) async throws {
        try await api().unblockPlayer(userID: player.id)
        blocks.removeAll { $0.id == player.id }
    }

    func report(_ card: PlayerSummary, reason: ReportReason, note: String) async throws {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await api().reportPlayer(ReportRequest(userID: card.userID, reason: reason, note: trimmed.isEmpty ? nil : String(trimmed.prefix(2000))))
    }

    func rotateCode() async throws {
        code = try await api().rotateFriendCode()
    }

    func owner(ofCode code: String) async throws -> FriendCodeOwner {
        try await api().friendCodeOwner(code: code)
    }

    private func afterChange() async {
        await loadFriends()
        await refreshInbox()
    }

    // MARK: Settings

    func loadSettings() async {
        guard isSignedIn(), settings == nil else { return }
        settings = try? await api().accountSettings()
    }

    func setShowOnline(_ value: Bool) async throws {
        settings = try await api().updateAccountSettings(AccountSettingsUpdate(showOnline: value))
    }

    // MARK: Live invitations

    /// Invites a friend into the room this player is hosting.
    func invite(_ friend: Friend, toRoom roomCode: Int) async throws {
        _ = try await api().createChallenge(.live(to: friend.id, roomCode: roomCode))
        invitedToRoom.insert(friend.id)
    }

    /// A new room: nobody has been invited to it yet.
    func roomChanged() {
        invitedToRoom = []
    }

    /// Accepts a live invitation and returns the room to join.
    func acceptInvite(_ invite: Inbox.ChallengeEntry) async throws -> Int {
        dismissedInvites.insert(invite.id)
        let accepted = try await api().acceptChallenge(id: invite.id)
        await refreshInbox()
        guard let room = accepted.roomCode else { throw APIError.http(status: 409, body: #"{"detail":"challenge_expired"}"#) }
        return room
    }

    /// Waving an invitation away declines it, so the host is not left waiting on it.
    func declineInvite(_ invite: Inbox.ChallengeEntry) async {
        dismissedInvites.insert(invite.id)
        try? await api().declineChallenge(id: invite.id)
        await refreshInbox()
    }

    // MARK: Words

    /// The line for a refusal, in the web client's words.
    static func message(for error: Error, fallback: String) -> String {
        guard let api = error as? APIError else {
            return error is URLError ? "Check your connection and try again." : fallback
        }
        if case .timeout = api { return "Check your connection and try again." }
        if api.status == 429 { return "Too many tries. Wait a minute and try again." }
        switch api.detail {
        case "user_not_found": return "No player with that username."
        case "already_friends": return "You are already friends."
        case "request_pending": return "You have already asked. They have not answered yet."
        case "friend_limit_reached": return "One of you has reached the limit of 200 friends."
        case "request_limit_reached": return "You have 50 requests waiting. Cancel some before sending more."
        case "cannot_friend_self": return "That is you."
        case "user_blocked": return "You have blocked this player. Unblock them first."
        case "request_not_found": return "That request is no longer open."
        case "not_friends": return "You are not friends with this player."
        case APIError.accountRequiredCode: return "Sign in to use friends."
        case "not_room_host": return "Only the host of the room can invite players to it."
        case "room_not_found": return "That room is no longer open."
        case "room_full": return "The room is full or the game has started."
        case "challenge_pending": return "You already have a challenge waiting with this player."
        case "challenge_limit_reached": return "You have 10 challenges waiting. Cancel one before sending another."
        case "challenge_expired", "challenge_not_found": return "That challenge is no longer open."
        case "invalid_challenge": return "Those game settings are not available."
        case "game_limit_reached": return "One of you already has 20 turn-based games going."
        case "username_taken": return "That username is taken. Try another one."
        case "username_change_too_soon": return "You changed your username recently. It can change once every 30 days."
        case "username_invalid": return "Usernames are 3 to 32 characters: letters, numbers, dots, dashes and underscores."
        case "username_blocked": return "That username is not allowed. Try another one."
        case "display_name_invalid": return "Display names are up to 50 characters and must not be offensive."
        default: return fallback
        }
    }
}
