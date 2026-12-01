import Foundation
import SquareOffCore

public extension LiveSquareOffAPI {
    func accountSettings() async throws -> AccountSettings {
        try await client.send("GET", "account/settings")
    }

    func updateAccountSettings(_ update: AccountSettingsUpdate) async throws -> AccountSettings {
        try await client.send("PATCH", "account/settings", body: update)
    }

    func friends() async throws -> FriendsList {
        try await client.send("GET", "friends")
    }

    func sendFriendRequest(_ request: SendFriendRequest) async throws -> FriendRequestResult {
        try await client.send("POST", "friends/requests", body: request)
    }

    func acceptFriendRequest(id: Int) async throws {
        try await client.data("POST", "friends/requests/\(id)/accept")
    }

    func declineFriendRequest(id: Int) async throws {
        try await client.data("POST", "friends/requests/\(id)/decline")
    }

    func cancelFriendRequest(id: Int) async throws {
        try await client.data("DELETE", "friends/requests/\(id)")
    }

    func removeFriend(userID: String) async throws {
        try await client.data("DELETE", "friends/\(userID)")
    }

    func blockedPlayers() async throws -> [BlockedPlayer] {
        let response: BlocksResponse = try await client.send("GET", "friends/blocks")
        return response.blocks
    }

    func blockPlayer(userID: String) async throws {
        try await client.data("POST", "friends/blocks", body: UserIDRequest(userID: userID))
    }

    func unblockPlayer(userID: String) async throws {
        try await client.data("DELETE", "friends/blocks/\(userID)")
    }

    func reportPlayer(_ request: ReportRequest) async throws -> ReportResponse {
        try await client.send("POST", "friends/reports", body: request)
    }

    func friendCode() async throws -> FriendCode {
        try await client.send("GET", "friends/code")
    }

    func rotateFriendCode() async throws -> FriendCode {
        try await client.send("POST", "friends/code/rotate")
    }

    func friendCodeOwner(code: String) async throws -> FriendCodeOwner {
        try await client.send("GET", "friends/code/\(code)")
    }

    func inbox() async throws -> Inbox {
        try await client.send("GET", "inbox")
    }

    func challenges() async throws -> ChallengesList {
        try await client.send("GET", "challenges")
    }

    func createChallenge(_ challenge: NewChallenge) async throws -> Challenge {
        try await client.send("POST", "challenges", body: challenge)
    }

    func acceptChallenge(id: Int) async throws -> ChallengeAccepted {
        try await client.send("POST", "challenges/\(id)/accept")
    }

    func declineChallenge(id: Int) async throws {
        try await client.data("POST", "challenges/\(id)/decline")
    }

    func cancelChallenge(id: Int) async throws {
        try await client.data("DELETE", "challenges/\(id)")
    }
}

public extension LiveSquareOffAPI {
    func turnBasedGames(status: String, limit: Int, offset: Int) async throws -> [TurnBasedGameSummary] {
        let page: TurnBasedGamesPage = try await client.send("GET", "correspondence", query: [
            URLQueryItem(name: "status", value: status),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ])
        return page.games
    }

    func turnBasedGame(id: Int, sincePly: Int?) async throws -> TurnBasedGame? {
        let query = sincePly.map { [URLQueryItem(name: "since_ply", value: String($0))] } ?? []
        let data = try await client.data("GET", "correspondence/\(id)", query: query)
        // 204: nothing has changed since that ply.
        guard !data.isEmpty else { return nil }
        return try JSONDecoder().decode(TurnBasedGame.self, from: data)
    }

    func playTurnBasedMove(gameID: Int, cell: Cell, ply: Int) async throws -> TurnBasedGame {
        try await client.send("POST", "correspondence/\(gameID)/moves", body: TurnBasedMoveRequest(row: cell.row, col: cell.col, ply: ply))
    }

    func resignTurnBasedGame(id: Int) async throws -> TurnBasedGame {
        try await client.send("POST", "correspondence/\(id)/resign")
    }

    func registerDevice(_ registration: DeviceRegistration) async throws {
        try await client.data("PUT", "devices", body: registration)
    }

    func unregisterDevice(token: String) async throws {
        try await client.data("DELETE", "devices/\(token)")
    }
}
