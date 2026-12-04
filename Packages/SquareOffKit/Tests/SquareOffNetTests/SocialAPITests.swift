import Foundation
import Testing
@testable import SquareOffNet

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/social"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func body(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/social"))
    return try String(contentsOf: url, encoding: .utf8)
}

/// Responses captured from the local server by `scripts/capture_social_fixtures.py`, between the
/// two local test accounts.
@Suite("Friends fixtures (server, 2026-11-30)")
struct SocialFixtureTests {
    @Test func profileCarriesTheHandleFields() throws {
        let profile: ProfileResponse = try fixture("profile")
        #expect(profile.username == "friend_blue")
        #expect(profile.publicName == nil)
        #expect(profile.usernameChangeAvailableAt == nil)
        // A profile from an older server (no such fields) still decodes.
        let old = try JSONDecoder().decode(ProfileResponse.self, from: Data(#"{"id":"u","username":"ian","email":"i@example.org"}"#.utf8))
        #expect(old.publicName == nil)
    }

    @Test func settings() throws {
        #expect(try fixture("settings", as: AccountSettings.self) == AccountSettings())
        let updated: AccountSettings = try fixture("settings_updated")
        #expect(!updated.showOnline && !updated.pushReminders && updated.pushYourMove && updated.emailYourMove)
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(AccountSettingsUpdate(showOnline: false))) as? [String: Any])
        #expect(json.keys.sorted() == ["show_online"])
    }

    @Test func friendRequestResults() throws {
        let pending: FriendRequestResult = try fixture("friend_request_pending")
        #expect(pending.status == "pending" && !pending.isAccepted)
        #expect(pending.user.username == "friend_red")
        #expect(try fixture("friend_request_accepted", as: FriendRequestResult.self).isAccepted)
        // A blocked sender is not told: the answer reads like any pending request.
        #expect(try fixture("friend_request_to_blocker", as: FriendRequestResult.self) == pending)
    }

    @Test func friendsLists() throws {
        let outgoing: FriendsList = try fixture("friends_outgoing")
        #expect(outgoing.outgoing.map(\.to.username) == ["friend_red"])
        let incoming: FriendsList = try fixture("friends_incoming")
        #expect(incoming.incoming.map(\.from.username) == ["friend_blue"])
        #expect(incoming.incoming.first?.id == outgoing.outgoing.first?.id)

        let list: FriendsList = try fixture("friends_list")
        let friend = try #require(list.friends.first)
        #expect(friend.card.username == "friend_red")
        #expect(friend.online)
        #expect(friend.friendsSince.hasSuffix("+00:00"))
        // A declined request still shows to its sender.
        #expect(try fixture("friends_outgoing_declined", as: FriendsList.self).outgoing.count == 1)
    }

    @Test func inbox() throws {
        let request: Inbox = try fixture("inbox_friend_request")
        #expect(request.counts == .init(friendRequests: 1, challenges: 0, yourMove: 0))
        #expect(request.friendRequests.first?.from.username == "friend_blue")
        #expect(request.pollAfterS == 25)

        let online: Inbox = try fixture("inbox_friends_online")
        #expect(online.friendsOnline.count == 1)

        let invite: Inbox = try fixture("inbox_live_challenge")
        let entry = try #require(invite.challenges.first)
        #expect(invite.counts.challenges == 1)
        #expect(entry.isLive && entry.roomCode != nil && entry.boardSize == 6 && entry.secondsPerMove == 0)

        // Nothing from a blocked sender reaches the inbox.
        #expect(try fixture("inbox_blocked_sender", as: Inbox.self).counts.friendRequests == 0)
    }

    @Test func friendCode() throws {
        let code: FriendCode = try fixture("friend_code")
        #expect(code.code.count == 10)
        #expect(code.url?.hasSuffix("/friends/add/\(code.code)") == true)
        #expect(try fixture("friend_code_rotated", as: FriendCode.self).code != code.code)

        let owner: FriendCodeOwner = try fixture("friend_code_owner")
        #expect(owner.card.username == "friend_blue" && !owner.isSelf && !owner.alreadyFriends)
        #expect(try fixture("friend_code_self", as: FriendCodeOwner.self).isSelf)
        #expect(try fixture("friend_code_owner_friend", as: FriendCodeOwner.self).alreadyFriends)
    }

    @Test func challenges() throws {
        let created: Challenge = try fixture("challenge_live_created")
        #expect(created.isLive && created.status == "pending" && created.firstMover == "challenger")
        #expect(created.from.username == "friend_blue" && created.to.username == "friend_red")
        #expect(created.gameID == nil && created.roomCode != nil)

        #expect(try fixture("challenges_empty", as: ChallengesList.self) == ChallengesList())
        #expect(try fixture("challenges_outgoing", as: ChallengesList.self).outgoing == [created])
        #expect(try fixture("challenges_incoming", as: ChallengesList.self).incoming == [created])

        let accepted: ChallengeAccepted = try fixture("challenge_live_accepted")
        #expect(accepted.mode == "live" && accepted.roomCode == created.roomCode && accepted.gameID == nil)

        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(NewChallenge.live(to: "u", roomCode: 7))) as? [String: Any])
        #expect(json.keys.sorted() == ["mode", "room_code", "to_user_id"])
    }

    @Test func blocksAndReports() throws {
        let blocks: BlocksResponse = try fixture("blocks")
        #expect(blocks.blocks.first?.card.username == "friend_blue")
        #expect(blocks.blocks.first?.blockedAt.isEmpty == false)
        #expect(try fixture("report_created", as: ReportResponse.self).message == "Report received")
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(ReportRequest(userID: "u", reason: .offensiveName))) as? [String: Any])
        #expect(json["reason"] as? String == "offensive_name")
        #expect(json["note"] == nil)
    }

    @Test(arguments: [
        ("error_user_not_found", "user_not_found"), ("error_cannot_friend_self", "cannot_friend_self"),
        ("error_request_pending", "request_pending"), ("error_already_friends", "already_friends"),
        ("error_user_blocked", "user_blocked"), ("error_not_friends", "not_friends"),
        ("error_request_not_found", "request_not_found"), ("error_code_not_found", "user_not_found"),
        ("error_block_self", "cannot_friend_self"), ("error_invalid_settings", "invalid_settings"),
        ("error_username_taken", "username_taken"), ("error_username_invalid", "username_invalid"),
        ("error_display_name_invalid", "display_name_invalid"), ("error_room_not_found", "room_not_found"),
        ("error_invalid_challenge", "invalid_challenge"), ("error_challenge_pending", "challenge_pending"),
        ("error_not_room_host", "not_room_host"), ("error_challenge_expired", "challenge_expired"),
        ("error_challenge_not_found", "challenge_not_found"), ("error_challenge_not_friends", "not_friends"),
    ])
    func refusalsCarryTheCode(_ name: String, _ code: String) throws {
        #expect(APIError.http(status: 409, body: try body(name)).detail == code)
    }

    @Test func aProfilePatchThatChangesNothingAnswersWithAMessageOnly() throws {
        // Not a profile: the app re-reads `/profile` after every change instead of decoding this.
        #expect(try fixture("profile_no_change", as: MessageResponse.self).message == "No fields to update")
    }
}

/// The mock follows the server's rules, with a cast of players who only exist there.
@Suite("Mock friends, inbox and invitations")
struct MockSocialTests {
    private func signedIn() async throws -> MockSquareOffAPI {
        let api = MockSquareOffAPI(latency: .zero)
        _ = try await api.login(LoginRequest(emailOrUsername: MockSquareOffAPI.demoUsername, password: MockSquareOffAPI.demoPassword))
        return api
    }

    private func expectRefusal(_ status: Int, _ code: String, _ work: () async throws -> Void) async {
        do {
            try await work()
            Issue.record("\(code) was accepted")
        } catch let error as APIError {
            #expect(error.status == status && error.detail == code, "\(error)")
        } catch {
            Issue.record("unexpected \(error)")
        }
    }

    @Test func guestsAreSentToSignIn() async throws {
        let api = MockSquareOffAPI(latency: .zero)
        _ = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        await expectRefusal(401, "account_required") { _ = try await api.friends() }
        await expectRefusal(401, "account_required") { _ = try await api.inbox() }
    }

    @Test func theDemoAccountStartsWithCompany() async throws {
        let api = try await signedIn()
        let list = try await api.friends()
        #expect(list.friends.map(\.card.username) == ["mia", "sam_plays"])
        #expect(list.friends.map(\.online) == [true, false])
        #expect(list.incoming.map(\.from.username) == ["lee"])
        let inbox = try await api.inbox()
        #expect(inbox.counts.friendRequests == 1)
        #expect(inbox.friendsOnline == ["mock-user-mia"])
    }

    @Test func requestsFollowTheServersRules() async throws {
        let api = try await signedIn()
        await expectRefusal(404, "user_not_found") { _ = try await api.sendFriendRequest(.username("nobody_here")) }
        await expectRefusal(409, "cannot_friend_self") { _ = try await api.sendFriendRequest(.username("demo")) }
        await expectRefusal(409, "already_friends") { _ = try await api.sendFriendRequest(.username("MIA")) }

        let pending = try await api.sendFriendRequest(.username("kai"))
        #expect(pending.status == "pending")
        await expectRefusal(409, "request_pending") { _ = try await api.sendFriendRequest(.username("kai")) }
        var list = try await api.friends()
        #expect(list.outgoing.map(\.to.username) == ["kai"])

        // Someone who had already asked becomes a friend at once: lee by request, noa by code.
        #expect(try await api.sendFriendRequest(.username("lee")).isAccepted)
        #expect(try await api.sendFriendRequest(.code(MockSquareOffAPI.demoFriendCode.lowercased())).status == "pending")
        #expect(try await api.sendFriendRequest(.username("zoe")).isAccepted)
        list = try await api.friends()
        #expect(Set(list.friends.map(\.card.username)) == ["mia", "sam_plays", "lee", "zoe"])
        #expect(list.incoming.isEmpty)

        try await api.cancelFriendRequest(id: try #require(list.outgoing.first { $0.to.username == "kai" }).id)
        #expect(try await api.friends().outgoing.map(\.to.username) == ["noa"])
        await expectRefusal(404, "request_not_found") { try await api.cancelFriendRequest(id: 9_999) }
    }

    @Test func acceptDeclineAndUnfriend() async throws {
        let api = try await signedIn()
        let request = try #require(try await api.friends().incoming.first)
        try await api.declineFriendRequest(id: request.id)
        #expect(try await api.friends().incoming.isEmpty)
        await expectRefusal(404, "request_not_found") { try await api.acceptFriendRequest(id: request.id) }

        try await api.removeFriend(userID: "mock-user-sam")
        #expect(try await api.friends().friends.map(\.card.username) == ["mia"])
        await expectRefusal(404, "not_friends") { try await api.removeFriend(userID: "mock-user-sam") }
    }

    @Test func blockingRemovesTheFriendAndStopsRequests() async throws {
        let api = try await signedIn()
        await expectRefusal(409, "cannot_friend_self") { try await api.blockPlayer(userID: MockSquareOffAPI.demoUserID) }
        try await api.blockPlayer(userID: "mock-user-mia")
        #expect(try await api.friends().friends.map(\.card.username) == ["sam_plays"])
        #expect(try await api.blockedPlayers().map(\.card.username) == ["mia"])
        await expectRefusal(409, "user_blocked") { _ = try await api.sendFriendRequest(.username("mia")) }
        #expect(try await api.inbox().friendsOnline.isEmpty)

        try await api.unblockPlayer(userID: "mock-user-mia")
        #expect(try await api.blockedPlayers().isEmpty)
        #expect(try await api.sendFriendRequest(.username("mia")).status == "pending")
    }

    @Test func reports() async throws {
        let api = try await signedIn()
        let response = try await api.reportPlayer(ReportRequest(userID: "mock-user-lee", reason: .spam, note: "Sent me ten requests."))
        #expect(response.message == "Report received")
        #expect(await api.filedReports().map(\.reason) == [.spam])
        await expectRefusal(404, "user_not_found") { _ = try await api.reportPlayer(ReportRequest(userID: MockSquareOffAPI.demoUserID, reason: .other)) }
    }

    @Test func addMeCode() async throws {
        let api = try await signedIn()
        let mine = try await api.friendCode()
        #expect(mine.code.count == 10)
        #expect(try await api.friendCode() == mine, "stable until rotated")
        #expect(try await api.friendCodeOwner(code: mine.code).isSelf)

        let owner = try await api.friendCodeOwner(code: MockSquareOffAPI.demoFriendCode)
        #expect(owner.card.username == "noa" && !owner.isSelf && !owner.alreadyFriends)
        await expectRefusal(404, "user_not_found") { _ = try await api.friendCodeOwner(code: "ZZZZZZZZZZ") }

        let rotated = try await api.rotateFriendCode()
        #expect(rotated.code != mine.code)
        await expectRefusal(404, "user_not_found") { _ = try await api.friendCodeOwner(code: mine.code) }
    }

    @Test func settingsNeedAtLeastOneValue() async throws {
        let api = try await signedIn()
        #expect(try await api.accountSettings() == AccountSettings())
        let updated = try await api.updateAccountSettings(AccountSettingsUpdate(showOnline: false))
        #expect(!updated.showOnline && updated.pushYourMove)
        #expect(try await api.accountSettings() == updated)
        await expectRefusal(422, "invalid_settings") { _ = try await api.updateAccountSettings(AccountSettingsUpdate()) }
    }

    @Test func liveInvitations() async throws {
        let api = try await signedIn()
        await expectRefusal(403, "not_friends") { _ = try await api.createChallenge(.live(to: "mock-user-kai", roomCode: 4242)) }
        await expectRefusal(422, "invalid_challenge") { _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .live)) }

        let sent = try await api.createChallenge(.live(to: "mock-user-mia", roomCode: 4242))
        #expect(sent.isLive && sent.roomCode == 4242 && sent.to.username == "mia")
        await expectRefusal(409, "challenge_pending") { _ = try await api.createChallenge(.live(to: "mock-user-mia", roomCode: 4242)) }
        #expect(try await api.challenges().outgoing == [sent])
        try await api.cancelChallenge(id: sent.id)
        #expect(try await api.challenges().outgoing.isEmpty)

        let incoming = try #require(await api.seedIncomingLiveChallenge(roomCode: 31313, boardSize: 8))
        let inbox = try await api.inbox()
        #expect(inbox.counts.challenges == 1)
        #expect(inbox.challenges.first?.roomCode == 31313)
        #expect(try await api.acceptChallenge(id: incoming.id) == ChallengeAccepted(mode: "live", roomCode: 31313))
        await expectRefusal(404, "challenge_not_found") { _ = try await api.acceptChallenge(id: incoming.id) }

        let second = try #require(await api.seedIncomingLiveChallenge(roomCode: 2))
        try await api.declineChallenge(id: second.id)
        #expect(try await api.inbox().counts.challenges == 0)
    }

    @Test func twoAccountsSeeEachOther() async throws {
        let api = MockSquareOffAPI(latency: .zero)
        _ = try await api.register(RegisterRequest(username: "second_player", email: "second@example.com", password: "longenough1"))
        _ = try await api.verifyEmail(token: MockSquareOffAPI.demoVerifyToken)
        _ = try await api.login(LoginRequest(emailOrUsername: "second_player", password: "longenough1"))
        #expect(try await api.sendFriendRequest(.username("demo")).status == "pending")

        _ = try await api.login(LoginRequest(emailOrUsername: MockSquareOffAPI.demoUsername, password: MockSquareOffAPI.demoPassword))
        let request = try #require(try await api.friends().incoming.first { $0.from.username == "second_player" })
        try await api.acceptFriendRequest(id: request.id)
        #expect(try await api.friends().friends.contains { $0.card.username == "second_player" })

        _ = try await api.login(LoginRequest(emailOrUsername: "second_player", password: "longenough1"))
        let list = try await api.friends()
        #expect(list.friends.map(\.card.username) == ["demo"])
        #expect(list.outgoing.isEmpty)
    }

    @Test func handlesFollowTheServersRules() async throws {
        let api = try await signedIn()
        #expect(try await api.profile().usernameChangeAvailableAt == nil)
        await expectRefusal(422, "username_invalid") { try await api.updateProfile(ProfileUpdateRequest(username: "a b")) }
        await expectRefusal(422, "username_invalid") { try await api.updateProfile(ProfileUpdateRequest(username: "ab")) }
        await expectRefusal(422, "username_blocked") { try await api.updateProfile(ProfileUpdateRequest(username: "site_admin")) }
        await expectRefusal(409, "username_taken") { try await api.updateProfile(ProfileUpdateRequest(username: "Mia")) }
        await expectRefusal(422, "display_name_invalid") { try await api.updateProfile(ProfileUpdateRequest(publicName: String(repeating: "x", count: 51))) }

        try await api.updateProfile(ProfileUpdateRequest(username: "demo_two", publicName: "  Demo   Player "))
        let profile = try await api.profile()   // the old token still names this account
        #expect(profile.username == "demo_two")
        #expect(profile.publicName == "Demo Player")
        #expect(profile.usernameChangeAvailableAt != nil)
        await expectRefusal(409, "username_change_too_soon") { try await api.updateProfile(ProfileUpdateRequest(username: "demo_three")) }
        // Sending the current handle changes nothing and starts no cooldown check.
        try await api.updateProfile(ProfileUpdateRequest(username: "demo_two", publicName: ""))
        #expect(try await api.profile().publicName == nil)
    }
}

/// Opt-in: the friends routes on the local server through the real client, between the two
/// local test accounts and nobody else. The password is not in this repo:
/// `SQUAREOFF_LIVE_API=1 SQUAREOFF_TEST_PASSWORD=<it> swift test --filter LiveSocial`.
@Suite("Live friends routes (local server)", .enabled(if: ProcessInfo.processInfo.environment["SQUAREOFF_LIVE_API"] == "1"
                                                      && ProcessInfo.processInfo.environment["SQUAREOFF_TEST_PASSWORD"] != nil))
struct LiveSocialTests {
    private func signIn(_ username: String) async throws -> (api: LiveSquareOffAPI, id: String) {
        let box = LiveTokenBox()
        // No cookies, like the app: the server reads its session cookie before the bearer header,
        // so two accounts sharing one cookie jar would both act as whoever logged in last.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let api = LiveSquareOffAPI(environment: .local, session: URLSession(configuration: configuration), tokenProvider: box)
        let password = try #require(ProcessInfo.processInfo.environment["SQUAREOFF_TEST_PASSWORD"])
        box.token = try #require(try await api.login(LoginRequest(emailOrUsername: username, password: password)).accessToken)
        return (api, try await api.profile().id)
    }

    /// Strangers again: nothing between the two, whatever an earlier run left.
    private func reset(_ me: LiveSquareOffAPI, _ other: String) async throws {
        try? await me.unblockPlayer(userID: other)
        try? await me.removeFriend(userID: other)
        let lists = try await me.friends()
        for request in lists.outgoing where request.to.userID == other { try? await me.cancelFriendRequest(id: request.id) }
        for request in lists.incoming where request.from.userID == other { try? await me.declineFriendRequest(id: request.id) }
    }

    @Test func twoAccountsBecomeFriendsAndSeeEachOtherOnline() async throws {
        let (blue, blueID) = try await signIn("friend_blue")
        let (red, redID) = try await signIn("friend_red")
        try await reset(blue, redID)
        try await reset(red, blueID)

        #expect(try await blue.sendFriendRequest(.username("friend_red")).status == "pending")
        do {
            _ = try await blue.sendFriendRequest(.username("friend_red"))
            Issue.record("a second request was accepted")
        } catch let error as APIError {
            #expect(error.status == 409 && error.detail == "request_pending")
        }
        let inbox = try await red.inbox()
        let request = try #require(inbox.friendRequests.first { $0.from.userID == blueID })
        #expect(inbox.counts.friendRequests >= 1)
        try await red.acceptFriendRequest(id: request.id)

        // Each poll is a heartbeat: after red's, blue sees red online.
        _ = try await red.inbox()
        #expect(try await blue.inbox().friendsOnline.contains(redID))
        #expect(try await blue.friends().friends.contains { $0.card.userID == redID && $0.online })

        let code = try await blue.friendCode()
        let owner = try await red.friendCodeOwner(code: code.code)
        #expect(owner.card.userID == blueID && owner.alreadyFriends && !owner.isSelf)

        let settings = try await red.updateAccountSettings(AccountSettingsUpdate(showOnline: false))
        #expect(!settings.showOnline)
        _ = try await red.inbox()
        #expect(try await blue.inbox().friendsOnline.contains(redID) == false, "red asked not to be shown")
        _ = try await red.updateAccountSettings(AccountSettingsUpdate(showOnline: true))

        // Blocking ends the friendship quietly; unblocking does not bring it back.
        try await red.blockPlayer(userID: blueID)
        #expect(try await red.blockedPlayers().contains { $0.card.userID == blueID })
        #expect(try await blue.friends().friends.contains { $0.card.userID == redID } == false)
        try await red.unblockPlayer(userID: blueID)

        // Leave the two as friends for the next run and for the app.
        try await reset(blue, redID)
        _ = try await blue.sendFriendRequest(.username("friend_red"))
        let again = try #require(try await red.friends().incoming.first { $0.from.userID == blueID })
        try await red.acceptFriendRequest(id: again.id)
        #expect(try await red.friends().friends.contains { $0.card.userID == blueID })
    }
}
