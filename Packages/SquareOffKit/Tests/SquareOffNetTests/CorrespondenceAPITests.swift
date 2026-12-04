import Foundation
import SquareOffCore
import Testing
@testable import SquareOffNet

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/correspondence"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func body(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/correspondence"))
    return try String(contentsOf: url, encoding: .utf8)
}

/// Responses captured from the local server by `scripts/capture_correspondence_fixtures.py`.
@Suite("Turn-based game fixtures (server, 2026-11-30)")
struct CorrespondenceFixtureTests {
    @Test func challengeAndAccept() throws {
        let challenge: Challenge = try fixture("challenge_created")
        #expect(!challenge.isLive && challenge.mode == "correspondence")
        #expect(challenge.boardSize == 6 && challenge.secondsPerMove == 86_400 && challenge.firstMover == "challenger")
        #expect(challenge.roomCode == nil && challenge.gameID == nil)
        #expect(try fixture("challenges_outgoing", as: ChallengesList.self).outgoing == [challenge])

        let inbox: Inbox = try fixture("inbox_challenge")
        #expect(inbox.counts.challenges == 1)
        #expect(inbox.challenges.first?.isLive == false)

        let accepted: ChallengeAccepted = try fixture("challenge_accepted")
        #expect(accepted.mode == "correspondence" && accepted.gameID != nil && accepted.roomCode == nil)

        // A rematch copies the settings and lets the other player start.
        let rematch: Challenge = try fixture("challenge_rematch")
        #expect(rematch.rematchOfGameID == accepted.gameID)
        #expect(rematch.firstMover == "challengee" && rematch.boardSize == 6 && rematch.secondsPerMove == 86_400)
    }

    @Test func aNewGameAsEachPlayerSeesIt() throws {
        let mine: TurnBasedGame = try fixture("game_start")
        #expect(mine.isActive && mine.ply == 0 && mine.turns.isEmpty && mine.move == nil)
        #expect(mine.isYourMove)
        #expect(mine.you?.displayName == "friend_blue" && mine.you?.boardSlotID == 1)
        #expect(mine.opponent?.displayName == "friend_red")
        #expect(mine.deadlineAt?.hasSuffix("+00:00") == true)
        // Both accounts use one colour; the server gives the second seat another.
        #expect(mine.participants.map(\.color) == ["#0583D2", "#FF3131"])

        let theirs: TurnBasedGame = try fixture("game_start_opponent")
        #expect(!theirs.isYourMove)
        #expect(theirs.yourParticipantID != mine.yourParticipantID)
        #expect(theirs.toMoveParticipantID == mine.yourParticipantID)
    }

    @Test func listsAndInbox() throws {
        let active: TurnBasedGamesPage = try fixture("games_active")
        let row = try #require(active.games.first)
        #expect(row.isActive && row.yourMove && row.opponent.username == "friend_red" && row.result == nil)

        let inbox: Inbox = try fixture("inbox_your_move")
        #expect(inbox.counts.yourMove == 1)
        #expect(inbox.games.first?.gameID == row.gameID)
        #expect(inbox.games.first?.yourMove == true)

        let finished: TurnBasedGamesPage = try fixture("games_finished")
        #expect(finished.games.map(\.status) == ["aborted", "finished", "resigned"])
        #expect(finished.games[0].result == TurnBasedResult(reason: "aborted", winnerParticipantID: nil, youWon: false))
        #expect(finished.games[2].result?.youWon == true)
        #expect(finished.games.allSatisfy { $0.deadlineAt == nil && $0.endedAt != nil })
    }

    @Test func movesReportWhatTheyDid() throws {
        let first: TurnBasedGame = try fixture("move_response")
        #expect(first.ply == 1 && !first.isYourMove)
        #expect(first.move == .init(scoreIncrease: 0, multiplierIncrease: 0))
        #expect(first.turns == [.init(turnNumber: 1, boardSlotID: 1, rowIndex: 0, colIndex: 0)])

        // The same move sent again: the same position, and no move report.
        let retry: TurnBasedGame = try fixture("move_retry")
        #expect(retry.ply == 1 && retry.turns == first.turns && retry.move == nil)

        let scoring: TurnBasedGame = try fixture("move_scoring")
        #expect(scoring.move?.scoreIncrease == 4)
        let position = try scoring.replay()
        #expect(position.players[0].score == 4 && position.players[0].squares.count == 1)
        #expect(position.moves.last?.scoreIncrease == scoring.move?.scoreIncrease)
    }

    @Test func theBoardIsRebuiltByReplayingTheTurns() throws {
        let midway: TurnBasedGame = try fixture("game_midway")
        let position = try midway.replay()
        #expect(position.moves.count == midway.ply)
        #expect(position.players.map(\.name) == ["friend_blue", "friend_red"])
        #expect(position.players.map(\.participantID) == midway.participants.map { Optional($0.participantID) })
        #expect(position.board[0, 0] == 1 && position.board[5, 5] == 2)
        #expect(position.currentPlayer.participantID == midway.toMoveParticipantID)
    }

    @Test func aFullBoardEndsTheGameAndTheReplayAgreesOnTheResult() throws {
        let finished: TurnBasedGame = try fixture("game_finished")
        #expect(finished.state == .finished && finished.ply == 36 && finished.toMoveParticipantID == nil && finished.deadlineAt == nil)
        let position = try finished.replay()
        #expect(position.isOver)
        // The server called it a draw (points, then shapes, then diamonds); so does this engine.
        #expect(finished.result == TurnBasedResult(reason: "finished", winnerParticipantID: nil))
        #expect(position.isDraw)

        let last: TurnBasedGame = try fixture("move_final")
        #expect(last.move?.scoreIncrease == position.moves.last?.scoreIncrease)
        #expect(last.move?.multiplierIncrease == position.moves.last?.multiplierIncrease)
    }

    @Test func resignedAndAborted() throws {
        let resigned: TurnBasedGame = try fixture("game_resigned")
        #expect(resigned.state == .resigned && !resigned.isActive && !resigned.isYourMove)
        #expect(resigned.result?.winnerParticipantID == resigned.opponent?.participantID, "the one who resigned lost")
        #expect(resigned.endedAt != nil)

        let aborted: TurnBasedGame = try fixture("game_aborted")
        #expect(aborted.state == .aborted && aborted.result?.winnerParticipantID == nil && aborted.ply == 0)
    }

    @Test(arguments: [
        ("error_stale_ply", "stale_ply"), ("error_not_your_turn", "not_your_turn"), ("error_tile_occupied", "tile_occupied"),
        ("error_invalid_move", "invalid_move"), ("error_game_over", "game_over"), ("error_resign_game_over", "game_over"),
        ("error_game_not_found", "game_not_found"), ("error_invalid_pace", "invalid_challenge"), ("error_invalid_device", "invalid_device"),
    ])
    func refusalsCarryTheCode(_ name: String, _ code: String) throws {
        #expect(APIError.http(status: 409, body: try body(name)).detail == code)
    }

    @Test func requestsUseTheServersFieldNames() throws {
        let move = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(TurnBasedMoveRequest(row: 2, col: 3, ply: 7))) as? [String: Int])
        #expect(move == ["row": 2, "col": 3, "ply": 7])
        let device = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(DeviceRegistration(token: "abcd", environment: .sandbox))) as? [String: String])
        #expect(device == ["platform": "ios", "token": "abcd", "environment": "sandbox"])
        let challenge = NewChallenge(toUserID: "u", mode: .correspondence, boardSize: 7, secondsPerMove: 604_800, firstMover: "challengee")
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(challenge)) as? [String: Any])
        #expect(json.keys.sorted() == ["board_size", "first_mover", "mode", "seconds_per_move", "to_user_id"])
        #expect(TurnBasedOptions.paceLabel(86_400) == "1 day per move" && TurnBasedOptions.paceLabel(259_200) == "3 days per move")
    }

    @Test func aReplayRefusesABrokenTurnList() throws {
        let start: TurnBasedGame = try fixture("game_start")
        let twice = TurnBasedGame(gameID: 1, status: "active", boardSize: 6, secondsPerMove: 86_400, ply: 2, yourParticipantID: start.yourParticipantID,
                                  toMoveParticipantID: start.yourParticipantID, deadlineAt: nil, participants: start.participants,
                                  turns: [.init(turnNumber: 1, boardSlotID: 1, rowIndex: 0, colIndex: 0), .init(turnNumber: 2, boardSlotID: 2, rowIndex: 0, colIndex: 0)])
        #expect(throws: MoveError.occupied) { _ = try twice.replay() }
        let outside = TurnBasedGame(gameID: 1, status: "active", boardSize: 6, secondsPerMove: 86_400, ply: 1, yourParticipantID: start.yourParticipantID,
                                    toMoveParticipantID: nil, deadlineAt: nil, participants: start.participants,
                                    turns: [.init(turnNumber: 1, boardSlotID: 1, rowIndex: 9, colIndex: 0)])
        #expect(throws: MoveError.outOfBounds) { _ = try outside.replay() }
    }
}

@Suite("Mock turn-based games")
struct MockCorrespondenceTests {
    private func signedIn(castDelay: TimeInterval = 0) async throws -> MockSquareOffAPI {
        let api = MockSquareOffAPI(latency: .zero)
        await api.setCastReplyDelay(castDelay)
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

    @Test func theDemoAccountHasGamesInEveryState() async throws {
        // A long delay keeps the cast still, so the seeded states can be read as they are.
        let api = try await signedIn(castDelay: 3_600)
        let active = try await api.turnBasedGames(status: "active", limit: 25, offset: 0)
        #expect(active.map(\.yourMove) == [true, false], "my move first")
        #expect(active.map(\.opponent.username) == ["mia", "sam_plays"])
        let finished = try await api.turnBasedGames(status: "finished", limit: 25, offset: 0)
        #expect(finished.count == 1 && finished[0].status == "finished" && finished[0].ply == 36)

        let inbox = try await api.inbox()
        #expect(inbox.counts.yourMove == 1)
        #expect(inbox.games.count == 2)

        let game = try #require(try await api.turnBasedGame(id: active[0].gameID, sincePly: nil))
        #expect(game.isYourMove && game.ply == 12)
        #expect(try game.replay().moves.count == 12)
        #expect(try await api.turnBasedGame(id: game.gameID, sincePly: 12) == nil, "unchanged")
        #expect(try await api.turnBasedGame(id: game.gameID, sincePly: 11) != nil)
    }

    @Test func aMoveIsCheckedLikeTheServerChecksIt() async throws {
        let api = try await signedIn(castDelay: 3_600)
        let id = try #require(try await api.turnBasedGames(status: "active", limit: 1, offset: 0).first).gameID
        let game = try #require(try await api.turnBasedGame(id: id, sincePly: nil))
        let position = try game.replay()
        let free = try #require(position.board.emptyCells.first)
        let taken = try #require(game.turns.first).cell

        await expectRefusal(409, "stale_ply") { _ = try await api.playTurnBasedMove(gameID: id, cell: free, ply: game.ply - 1) }
        await expectRefusal(409, "tile_occupied") { _ = try await api.playTurnBasedMove(gameID: id, cell: taken, ply: game.ply) }
        await expectRefusal(422, "invalid_move") { _ = try await api.playTurnBasedMove(gameID: id, cell: Cell(row: 9, col: 9), ply: game.ply) }
        await expectRefusal(404, "game_not_found") { _ = try await api.playTurnBasedMove(gameID: 1, cell: free, ply: 0) }

        let after = try await api.playTurnBasedMove(gameID: id, cell: free, ply: game.ply)
        #expect(after.ply == game.ply + 1 && !after.isYourMove)
        #expect(after.move?.scoreIncrease == (try after.replay()).moves.last?.scoreIncrease)
        // The answer was lost and the move is sent again: the same position, no second tile.
        let again = try await api.playTurnBasedMove(gameID: id, cell: free, ply: game.ply)
        #expect(again.ply == after.ply && again.move == nil)
        let other = try #require(try after.replay().board.emptyCells.first)
        await expectRefusal(409, "not_your_turn") { _ = try await api.playTurnBasedMove(gameID: id, cell: other, ply: after.ply) }
    }

    @Test func theCastAcceptsAChallengeAndAnswersMoves() async throws {
        let api = try await signedIn()
        await expectRefusal(422, "invalid_challenge") { _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .correspondence, boardSize: 5)) }
        await expectRefusal(422, "invalid_challenge") { _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .correspondence, secondsPerMove: 3_600)) }
        await expectRefusal(403, "not_friends") { _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-kai", mode: .correspondence)) }

        let before = try await api.turnBasedGames(status: "active", limit: 25, offset: 0).count
        let sent = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .correspondence, boardSize: 8, secondsPerMove: 604_800, firstMover: "challenger"))
        #expect(sent.status == "pending" && sent.boardSize == 8)
        // With no delay, mia has accepted by the next look.
        #expect(try await api.challenges().outgoing.isEmpty)
        let games = try await api.turnBasedGames(status: "active", limit: 25, offset: 0)
        #expect(games.count == before + 1)
        let mine = try #require(games.first { $0.boardSize == 8 })
        #expect(mine.yourMove && mine.ply == 0 && mine.secondsPerMove == 604_800)

        let played = try await api.playTurnBasedMove(gameID: mine.gameID, cell: Cell(row: 3, col: 3), ply: 0)
        #expect(!played.isYourMove)
        // Polling with the ply I have seen: mia's answer is there.
        let answered = try #require(try await api.turnBasedGame(id: mine.gameID, sincePly: 1))
        #expect(answered.ply == 2 && answered.isYourMove)
        #expect(answered.turns.last?.boardSlotID == 2)
    }

    @Test func givingUpEarlyAbortsAndLaterResigns() async throws {
        let api = try await signedIn(castDelay: 3_600)
        let active = try await api.turnBasedGames(status: "active", limit: 25, offset: 0)
        let resigned = try await api.resignTurnBasedGame(id: active[0].gameID)
        #expect(resigned.state == .resigned)
        #expect(resigned.result?.winnerParticipantID == resigned.opponent?.participantID)
        await expectRefusal(409, "game_over") { _ = try await api.resignTurnBasedGame(id: active[0].gameID) }
        await expectRefusal(409, "game_over") { _ = try await api.playTurnBasedMove(gameID: active[0].gameID, cell: Cell(row: 5, col: 5), ply: resigned.ply) }

        await api.setCastReplyDelay(0)
        _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .correspondence, firstMover: "challenger"))
        let fresh = try #require(try await api.turnBasedGames(status: "active", limit: 25, offset: 0).first { $0.ply == 0 })
        let aborted = try await api.resignTurnBasedGame(id: fresh.gameID)
        #expect(aborted.state == .aborted && aborted.result?.winnerParticipantID == nil)

        // A rematch of the resigned game: same board and pace, the other player starts.
        let rematch = try await api.createChallenge(NewChallenge(mode: .correspondence, rematchOfGameID: active[0].gameID))
        #expect(rematch.to.username == "mia" && rematch.boardSize == resigned.boardSize && rematch.rematchOfGameID == active[0].gameID)
        #expect(rematch.firstMover == "challengee")
        await expectRefusal(422, "invalid_challenge") { _ = try await api.createChallenge(NewChallenge(mode: .correspondence, rematchOfGameID: active[1].gameID)) }
    }

    @Test func aGamePlayedToTheLastTileHasAResult() async throws {
        let api = try await signedIn()
        _ = try await api.createChallenge(NewChallenge(toUserID: "mock-user-mia", mode: .correspondence, boardSize: 6, firstMover: "challenger"))
        let id = try #require(try await api.turnBasedGames(status: "active", limit: 25, offset: 0).first { $0.ply == 0 }).gameID
        var game = try #require(try await api.turnBasedGame(id: id, sincePly: nil))
        var guardCount = 0
        while game.isActive, guardCount < 40 {
            guardCount += 1
            if game.isYourMove {
                let cell = try #require(try game.replay().board.emptyCells.first)
                game = try await api.playTurnBasedMove(gameID: id, cell: cell, ply: game.ply)
            } else {
                game = try #require(try await api.turnBasedGame(id: id, sincePly: nil))
            }
        }
        #expect(game.state == .finished && game.ply == 36)
        let position = try game.replay()
        let winner = position.isDraw ? nil : position.standings.first?.participantID
        #expect(game.result?.winnerParticipantID == winner)
        #expect(try await api.turnBasedGames(status: "finished", limit: 25, offset: 0).first?.gameID == id)
    }

    @Test func blockingAbortsTheGamesBetweenTheTwo() async throws {
        let api = try await signedIn(castDelay: 3_600)
        try await api.blockPlayer(userID: "mock-user-mia")
        let active = try await api.turnBasedGames(status: "active", limit: 25, offset: 0)
        #expect(active.map(\.opponent.username) == ["sam_plays"])
        #expect(try await api.turnBasedGames(status: "finished", limit: 25, offset: 0).contains { $0.status == "aborted" })
    }

    @Test func deviceTokens() async throws {
        let api = try await signedIn()
        let token = String(repeating: "ab", count: 32)
        try await api.registerDevice(DeviceRegistration(token: token.uppercased(), environment: .sandbox))
        #expect(await api.registeredDevices() == [token])
        await expectRefusal(422, "invalid_device") { try await api.registerDevice(DeviceRegistration(token: String(repeating: "z", count: 64), environment: .sandbox)) }
        await expectRefusal(422, "invalid_device") { try await api.registerDevice(DeviceRegistration(token: "abcd", environment: .production)) }
        try await api.unregisterDevice(token: token)
        try await api.unregisterDevice(token: token)
        #expect(await api.registeredDevices().isEmpty)
    }
}

/// Opt-in: a whole turn-based game on the local server through the real client, between the two
/// local test accounts. `SQUAREOFF_LIVE_API=1 SQUAREOFF_TEST_PASSWORD=<it> swift test --filter LiveTurnBased`.
@Suite("Live turn-based game (local server)", .enabled(if: ProcessInfo.processInfo.environment["SQUAREOFF_LIVE_API"] == "1"
                                                       && ProcessInfo.processInfo.environment["SQUAREOFF_TEST_PASSWORD"] != nil))
struct LiveTurnBasedTests {
    private func signIn(_ username: String) async throws -> (api: LiveSquareOffAPI, id: String) {
        let box = LiveTokenBox()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let api = LiveSquareOffAPI(environment: .local, session: URLSession(configuration: configuration), tokenProvider: box)
        let password = try #require(ProcessInfo.processInfo.environment["SQUAREOFF_TEST_PASSWORD"])
        box.token = try #require(try await api.login(LoginRequest(emailOrUsername: username, password: password)).accessToken)
        return (api, try await api.profile().id)
    }

    @Test func challengeMovesConflictsAndTheEnd() async throws {
        let (blue, blueID) = try await signIn("friend_blue")
        let (red, redID) = try await signIn("friend_red")
        // Friends, with nothing in the way between the two.
        if try await blue.friends().friends.contains(where: { $0.card.userID == redID }) == false {
            _ = try await blue.sendFriendRequest(.username("friend_red"))
            if let request = try await red.friends().incoming.first(where: { $0.from.userID == blueID }) {
                try await red.acceptFriendRequest(id: request.id)
            }
        }
        for challenge in try await blue.challenges().outgoing where challenge.to.userID == redID {
            try? await blue.cancelChallenge(id: challenge.id)
        }
        for game in try await blue.turnBasedGames(status: "active", limit: 100, offset: 0) where game.opponent.userID == redID {
            _ = try? await blue.resignTurnBasedGame(id: game.gameID)
        }

        let challenge = try await blue.createChallenge(NewChallenge(toUserID: redID, mode: .correspondence, boardSize: 6,
                                                                    secondsPerMove: 86_400, firstMover: "challenger"))
        let waiting = try await red.inbox()
        #expect(waiting.challenges.contains { $0.id == challenge.id })
        let accepted = try await red.acceptChallenge(id: challenge.id)
        let id = try #require(accepted.gameID)

        let start = try await blue.turnBasedGame(id: id, sincePly: nil)
        var mine = try #require(start)
        #expect(mine.isYourMove && mine.ply == 0)
        let unchanged = try await blue.turnBasedGame(id: id, sincePly: 0)
        #expect(unchanged == nil, "204 when nothing changed")
        let inbox = try await blue.inbox()
        #expect(inbox.games.contains { $0.gameID == id && $0.yourMove })

        mine = try await blue.playTurnBasedMove(gameID: id, cell: Cell(row: 0, col: 0), ply: 0)
        #expect(mine.ply == 1 && !mine.isYourMove && mine.move != nil)
        // The answer got lost: the same move again changes nothing.
        let again = try await blue.playTurnBasedMove(gameID: id, cell: Cell(row: 0, col: 0), ply: 0)
        #expect(again.ply == 1 && again.move == nil)
        do {
            _ = try await blue.playTurnBasedMove(gameID: id, cell: Cell(row: 2, col: 2), ply: 0)
            Issue.record("a move on an old position was accepted")
        } catch let error as APIError {
            #expect(error.status == 409 && error.detail == "stale_ply")
        }

        // Red sees the move by polling with the ply it had.
        let polled = try await red.turnBasedGame(id: id, sincePly: 0)
        var theirs = try #require(polled)
        #expect(theirs.isYourMove && theirs.turns.count == 1)
        // Blue builds a square while red plays elsewhere; a replay gives the same scores.
        for (index, cell) in [(5, 5), (0, 1), (5, 3), (1, 0), (3, 5), (1, 1)].enumerated() {
            let mover = index % 2 == 0 ? red : blue
            theirs = try await mover.playTurnBasedMove(gameID: id, cell: Cell(row: cell.0, col: cell.1), ply: index + 1)
        }
        #expect(theirs.move?.scoreIncrease == 4)
        let latest = try await red.turnBasedGame(id: id, sincePly: nil)
        let position = try #require(latest).replay()
        #expect(position.players.map(\.score) == [4, 0])

        let resigned = try await red.resignTurnBasedGame(id: id)
        #expect(resigned.state == .resigned)
        #expect(resigned.result?.winnerParticipantID == resigned.opponent?.participantID)
        let finished = try await blue.turnBasedGames(status: "finished", limit: 5, offset: 0)
        #expect(finished.first { $0.gameID == id }?.result?.youWon == true)

        // The push token routes answer as documented.
        let token = String(repeating: "cd", count: 32)
        try await blue.registerDevice(DeviceRegistration(token: token, environment: .sandbox))
        try await blue.unregisterDevice(token: token)
    }
}
