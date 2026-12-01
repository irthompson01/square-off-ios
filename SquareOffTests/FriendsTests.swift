import Foundation
import SquareOffNet
import Testing
@testable import SquareOff

/// Records how long the poller asked to wait, and lets each wait pass quickly.
private final class SleepLog: @unchecked Sendable {
    private let lock = NSLock()
    private var waits: [Duration] = []

    var all: [Duration] { lock.withLock { waits } }

    func sleep(_ duration: Duration) async {
        lock.withLock { waits.append(duration) }
        try? await Task.sleep(for: .milliseconds(15))
    }
}

@MainActor
private struct Rig {
    let api = SpyAPI()
    let sleeps = SleepLog()
    var signedIn = true

    func center() -> SocialCenter {
        let api = api, sleeps = sleeps, signedIn = signedIn
        return SocialCenter(api: { api }, isSignedIn: { signedIn }, sleep: { await sleeps.sleep($0) })
    }
}

private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
        guard ContinuousClock.now < deadline else { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private func friend(_ card: PlayerSummary, online: Bool = false) -> Friend {
    Friend(card: card, friendsSince: "2026-11-01T00:00:00+00:00", online: online)
}

private func liveInvite(id: Int, room: Int? = 42424) -> Inbox.ChallengeEntry {
    Inbox.ChallengeEntry(id: id, from: SpyAPI.mia, mode: "live", boardSize: 8, secondsPerMove: 0, roomCode: room, expiresAt: "2026-11-30T12:05:00+00:00")
}

@MainActor
@Suite("Friends, presence and the inbox")
struct SocialCenterTests {
    @Test func theInboxIsPolledAtTheServersPaceWhileTheAppIsInFront() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setInboxReply(Inbox(pollAfterS: 25, counts: .init(friendRequests: 2, challenges: 1, yourMove: 0), friendsOnline: ["user-mia"]))

        center.activate()
        try await waitUntil { await rig.api.count(of: "inbox") >= 3 }
        #expect(center.badge == 3)
        #expect(center.isOnline("user-mia") && !center.isOnline("user-sam"))
        #expect(rig.sleeps.all.allSatisfy { $0 == .seconds(25) })

        // In the background the heartbeat stops, so the player stops reading as online.
        center.deactivate()
        let polls = await rig.api.count(of: "inbox")
        try await Task.sleep(for: .milliseconds(120))
        #expect(await rig.api.count(of: "inbox") <= polls + 1)
    }

    @Test func aPollIntervalIsNeverShorterThanFiveSeconds() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setInboxReply(Inbox(pollAfterS: 1))
        center.activate()
        try await waitUntil { rig.sleeps.all.count >= 2 }
        center.deactivate()
        #expect(rig.sleeps.all.allSatisfy { $0 == .seconds(5) })
    }

    @Test func guestsNeverPoll() async throws {
        var rig = Rig()
        rig.signedIn = false
        let center = rig.center()
        center.activate()
        await center.refreshInbox()
        await center.loadFriendsTab()
        try await Task.sleep(for: .milliseconds(80))
        #expect(await rig.api.calls.isEmpty)
        #expect(center.badge == 0)
    }

    @Test func theFriendsTabLoadsItsListsAndFetchesTheCodeOnce() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setFriendsReply(FriendsList(
            friends: [friend(SpyAPI.sam), friend(SpyAPI.mia)],
            incoming: [IncomingFriendRequest(id: 7, createdAt: "", from: SpyAPI.lee)]))
        await rig.api.setInboxReply(Inbox(counts: .init(friendRequests: 1), friendsOnline: ["user-mia"]))

        await center.loadFriendsTab()
        #expect(center.hasLoaded)
        #expect(center.friends.incoming.map(\.id) == [7])
        // Those online come first, whatever the alphabet says.
        #expect(center.friendsOnlineFirst.map(\.card.username) == ["mia", "sam_plays"])
        #expect(center.code?.code == "ABCDEFGHJK")

        await center.loadFriendsTab()
        await center.loadFriendsTab()
        // The code route allows 60 calls an hour: it is asked once per account.
        #expect(await rig.api.count(of: "friendCode") == 1)
        #expect(await rig.api.count(of: "friends") == 3)
    }

    @Test func aFailedFirstLoadSaysSoAndALaterOneKeepsTheList() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setNetworkFailing(["friends"])
        await center.loadFriends()
        #expect(!center.hasLoaded)
        #expect(center.loadError == "Check your connection and try again.")

        await rig.api.setNetworkFailing([])
        await rig.api.setFriendsReply(FriendsList(friends: [friend(SpyAPI.mia)]))
        await center.loadFriends()
        #expect(center.loadError == nil && center.friends.friends.count == 1)

        await rig.api.setNetworkFailing(["friends"])
        await center.loadFriends()
        #expect(center.friends.friends.count == 1, "a blip does not empty the list")
        #expect(center.loadError == nil)
    }

    @Test func addingByUsernameTrimsAndSaysWhatHappened() async throws {
        let rig = Rig()
        let center = rig.center()
        #expect(try await center.add(username: "  kai \n") == "Request sent to kai")
        #expect(await rig.api.friendRequests == [.username("kai")])

        await rig.api.setFriendRequestStatus("accepted")
        #expect(try await center.add(username: "zoe") == "You and zoe are now friends")
        #expect(try await center.add(code: "ABCDEFGHJK") == "You and lee are now friends")
        #expect(await rig.api.friendRequests.last == .code("ABCDEFGHJK"))
    }

    @Test(arguments: [
        (404, "user_not_found", "No player with that username."),
        (409, "already_friends", "You are already friends."),
        (409, "request_pending", "You have already asked. They have not answered yet."),
        (409, "cannot_friend_self", "That is you."),
        (409, "user_blocked", "You have blocked this player. Unblock them first."),
        (409, "friend_limit_reached", "One of you has reached the limit of 200 friends."),
        (409, "request_limit_reached", "You have 50 requests waiting. Cancel some before sending more."),
        (401, "account_required", "Sign in to use friends."),
    ])
    func refusalsUseTheWebsWords(_ status: Int, _ code: String, _ message: String) async {
        let rig = Rig()
        await rig.api.setFailure("sendFriendRequest", status: status, detail: code)
        do {
            _ = try await rig.center().add(username: "kai")
            Issue.record("accepted")
        } catch {
            #expect(SocialCenter.message(for: error, fallback: "Could not send the request.") == message)
        }
    }

    @Test func otherFailuresFallBackToAPlainLine() {
        #expect(SocialCenter.message(for: APIError.http(status: 500, body: ""), fallback: "Could not send the request.") == "Could not send the request.")
        #expect(SocialCenter.message(for: URLError(.notConnectedToInternet), fallback: "x") == "Check your connection and try again.")
        #expect(SocialCenter.message(for: APIError.http(status: 429, body: #"{"error":"Rate limit exceeded"}"#), fallback: "x") == "Too many tries. Wait a minute and try again.")
        // A validation failure has no code: the fallback, not the server's wording.
        #expect(SocialCenter.message(for: APIError.http(status: 422, body: #"{"detail":[{"msg":"Value error"}]}"#), fallback: "Could not send the request.") == "Could not send the request.")
    }

    @Test func answeringRequestsRefreshesTheListsAndTheBadge() async throws {
        let rig = Rig()
        let center = rig.center()
        let request = IncomingFriendRequest(id: 7, createdAt: "", from: SpyAPI.lee)
        await rig.api.setFriendsReply(FriendsList(incoming: [request]))
        await center.loadFriends()

        try await center.accept(request)
        try await center.decline(request)
        #expect(await rig.api.acceptedRequests == [7])
        #expect(await rig.api.declinedRequests == [7])
        #expect(await rig.api.count(of: "inbox") == 2)

        let outgoing = OutgoingFriendRequest(id: 9, createdAt: "", to: SpyAPI.sam)
        try await center.cancel(outgoing)
        #expect(await rig.api.cancelledRequests == [9])

        try await center.remove(friend(SpyAPI.mia))
        #expect(await rig.api.removedFriends == ["user-mia"])
    }

    @Test func blockingAndReporting() async throws {
        let rig = Rig()
        let center = rig.center()
        try await center.block(SpyAPI.mia)
        #expect(await rig.api.blocked == ["user-mia"])

        try await center.report(SpyAPI.lee, reason: .offensiveName, note: "   ")
        try await center.report(SpyAPI.lee, reason: .other, note: " Kept sending requests. ")
        let reports = await rig.api.reports
        #expect(reports.map(\.reason) == [.offensiveName, .other])
        #expect(reports[0].note == nil, "an empty note is not sent")
        #expect(reports[1].note == "Kept sending requests.")
    }

    @Test func aLiveInvitationCanBeJoinedOrWavedAway() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setInboxReply(Inbox(counts: .init(challenges: 2), challenges: [liveInvite(id: 1), liveInvite(id: 2, room: 31313)]))
        await center.refreshInbox()
        let first = try #require(center.liveInvite)
        #expect(first.id == 1)

        // Waving it away declines it on the server, so the host is not left waiting.
        await center.declineInvite(first)
        #expect(await rig.api.declinedChallenges == [1])
        #expect(center.liveInvite?.id == 2)

        let second = try #require(center.liveInvite)
        #expect(try await center.acceptInvite(second) == 42424)   // the spy's room
        #expect(await rig.api.acceptedChallenges == [2])
        #expect(center.liveInvite == nil)
    }

    @Test func turnBasedChallengesAreNotLivePrompts() async {
        let rig = Rig()
        let center = rig.center()
        let slow = Inbox.ChallengeEntry(id: 5, from: SpyAPI.mia, mode: "correspondence", boardSize: 6, secondsPerMove: 259_200, roomCode: nil, expiresAt: "")
        await rig.api.setInboxReply(Inbox(counts: .init(challenges: 1), challenges: [slow]))
        await center.refreshInbox()
        #expect(center.liveInvite == nil)
        #expect(center.badge == 1)
    }

    @Test func invitingAFriendIntoTheRoom() async throws {
        let rig = Rig()
        let center = rig.center()
        try await center.invite(friend(SpyAPI.mia), toRoom: 15090)
        #expect(await rig.api.createdChallenges == [.live(to: "user-mia", roomCode: 15090)])
        #expect(center.invitedToRoom == ["user-mia"])
        center.roomChanged()
        #expect(center.invitedToRoom.isEmpty)

        await rig.api.setFailure("createChallenge", status: 409, detail: "challenge_pending")
        do {
            try await center.invite(friend(SpyAPI.sam), toRoom: 15090)
            Issue.record("accepted")
        } catch {
            #expect(SocialCenter.message(for: error, fallback: "x") == "You already have a challenge waiting with this player.")
        }
        #expect(center.invitedToRoom.isEmpty)
    }

    @Test func presenceSettingAndAccountChange() async throws {
        let rig = Rig()
        let center = rig.center()
        await center.loadSettings()
        #expect(center.settings?.showOnline == true)
        try await center.setShowOnline(false)
        #expect(center.settings?.showOnline == false)
        #expect(await rig.api.settingsUpdates == [AccountSettingsUpdate(showOnline: false)])

        await rig.api.setFriendsReply(FriendsList(friends: [friend(SpyAPI.mia)]))
        await center.loadFriendsTab()
        center.accountChanged()
        #expect(center.friends == FriendsList() && center.code == nil && center.settings == nil && !center.hasLoaded)
    }
}

@Suite("Friends links")
struct FriendsLinkTests {
    private func parse(_ string: String) -> DeepLink? { DeepLink.parse(URL(string: string)!) }

    @Test func addMeLinks() {
        #expect(parse("https://square-off.com/friends/add/ABCDEFGHJK") == .addFriend(code: "ABCDEFGHJK"))
        #expect(parse("https://square-off.com/friends/add/abcdefghjk") == .addFriend(code: "ABCDEFGHJK"), "codes are upper-cased, as on the server")
        #expect(parse("squareoff://friends/add/HCYN3JVGFH") == .addFriend(code: "HCYN3JVGFH"))
        #expect(parse("https://square-off.com/friends") == .friends)
        #expect(parse("squareoff://friends") == .friends)
        #expect(parse("https://square-off.com/friends/add") == nil)
        #expect(parse("https://square-off.com/friends/add/AB") == nil)
        #expect(parse("https://square-off.com/friends/add/ABC-DEF") == nil)
        #expect(parse("https://square-off.com/friends/add/ABCDEFGHJK/extra") == nil)
        #expect(parse("https://square-off.com/friends/blocked") == nil)
    }

    @MainActor
    @Test func anAddMeLinkOpensTheFriendsTabWithTheConfirmSheet() {
        let app = AppModel(configuration: .mock, localGames: LocalGameStore(defaults: UserDefaults(suiteName: "SquareOffTests.\(UUID().uuidString)")!))
        app.open(URL(string: "https://square-off.com/friends/add/ABCDEFGHJK")!)
        #expect(app.selectedTab == .friends)
        #expect(app.pendingFriendCode == FriendCodeLink(code: "ABCDEFGHJK"))
        // The link the app shares for a code points at the site, not at whatever the server said.
        #expect(app.friendLink(for: FriendCode(code: "HCYN3JVGFH", url: "http://localhost:5173/friends/add/HCYN3JVGFH"))?.absoluteString
            == "https://square-off.com/friends/add/HCYN3JVGFH")
        #expect(app.friendLink(for: nil) == nil)
    }
}

@MainActor
@Suite("Username editing")
struct UsernameEditingTests {
    @Test func theNextChangeDateShowsOnlyWhileItIsAhead() {
        let now = ISO8601DateFormatter().date(from: "2026-11-30T12:00:00Z")!
        #expect(ProfileView.changeDate(nil, now: now) == nil)
        #expect(ProfileView.changeDate("2026-11-29T12:00:00+00:00", now: now) == nil)
        #expect(ProfileView.changeDate("2026-12-30T08:15:00.123456+00:00", now: now) != nil)
        #expect(ProfileView.changeDate("not a date", now: now) == nil)
    }

    @Test(arguments: [
        ("username_taken", 409, "That username is taken. Try another one."),
        ("username_change_too_soon", 409, "You changed your username recently. It can change once every 30 days."),
        ("username_invalid", 422, "Usernames are 3 to 32 characters: letters, numbers, dots, dashes and underscores."),
        ("username_blocked", 422, "That username is not allowed. Try another one."),
        ("display_name_invalid", 422, "Display names are up to 50 characters and must not be offensive."),
    ])
    func aRefusedHandleChangeIsExplained(_ code: String, _ status: Int, _ message: String) async {
        let api = SpyAPI()
        await api.setFailure("updateProfile", status: status, detail: code)
        let accounts = AccountStore(backend: Backend.test(api: api, token: "user-token"))
        do {
            try await accounts.updateProfile(firstName: nil, lastName: nil, colorHex: nil, username: "new_name")
            Issue.record("accepted")
        } catch {
            #expect(error.localizedDescription == message)
        }
    }

    @Test func onlyWhatChangedIsSent() async throws {
        let api = SpyAPI()
        let accounts = AccountStore(backend: Backend.test(api: api, token: "user-token"))
        try await accounts.updateProfile(firstName: "Ian", lastName: "T", colorHex: "#0583D2")
        try await accounts.updateProfile(firstName: "Ian", lastName: "T", colorHex: "#0583D2", username: "ian_plays", publicName: "")
        let sent = await api.profileUpdates
        #expect(sent[0].username == nil && sent[0].publicName == nil)
        #expect(sent[1].username == "ian_plays" && sent[1].publicName == "")
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(sent[0])) as? [String: Any])
        #expect(json["username"] == nil && json["display_name"] == nil)
        let second = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(sent[1])) as? [String: Any])
        #expect(second["username"] as? String == "ian_plays")
        #expect(second["display_name"] as? String == "", "an empty string clears the display name")
    }
}
