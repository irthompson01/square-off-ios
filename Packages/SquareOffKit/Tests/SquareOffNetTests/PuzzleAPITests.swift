import Foundation
import SquareOffCore
import Testing
@testable import SquareOffNet

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/puzzles"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func errorBody(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/puzzles"))
    return try String(contentsOf: url, encoding: .utf8)
}

/// Responses captured from the local server by `scripts/capture_puzzle_fixtures.sh`.
@Suite("Puzzle fixtures (server, 2026-11-30)")
struct PuzzleFixtureTests {
    @Test func catalogueListsTheBundledTracksAndNoSolutions() throws {
        let catalog: PuzzleCatalog = try fixture("catalog")
        #expect(catalog.tracks.map(\.trackID) == ["basics", "tactics", "endgames"])
        #expect(catalog.puzzles.count == 80)
        #expect(catalog.daily?.epoch == "2026-11-27")
        #expect(catalog.contentVersion > 0)

        // The app ships exactly what the server lists, at the same revisions: a mismatch here
        // means `scripts/sync-puzzles.sh` is due.
        let library = PuzzleLibrary.bundled
        for track in catalog.tracks {
            #expect(library.track(id: track.trackID)?.puzzles.map(\.id) == track.puzzleIDs)
            #expect(library.track(id: track.trackID)?.title == track.title)
        }
        for summary in catalog.puzzles {
            let bundled = try #require(library.puzzle(id: summary.id))
            #expect(bundled.revision == summary.revision)
            #expect(bundled.goal == summary.goal)
            #expect(bundled.text.title == summary.title)
        }
    }

    @Test func onePuzzleDecodesToTheBundledOne() throws {
        let puzzle: Puzzle = try fixture("puzzle")
        #expect(puzzle == PuzzleLibrary.bundled.puzzle(id: "square-4x4-001"))
    }

    @Test func dailyWithoutASessionHasNoAttemptOrStreak() throws {
        let daily: DailyPuzzleResponse = try fixture("daily_no_session")
        #expect(daily.number >= 1)
        #expect(PuzzleDay(daily.puzzleDate) != nil)
        #expect(daily.puzzle.isPlayable)
        #expect(daily.attempt == nil)
        #expect(daily.streak == nil)
    }

    @Test func dailyWithASessionCarriesAttemptAndStreak() throws {
        let fresh: DailyPuzzleResponse = try fixture("daily_not_tried")
        #expect(fresh.attempt == nil)
        #expect(fresh.streak == PuzzleStreak(current: 0, best: 0, lastSolvedDate: nil))

        let solved: DailyPuzzleResponse = try fixture("daily_solved")
        let attempt = try #require(solved.attempt)
        #expect(attempt.solved)
        #expect(attempt.context == "daily")
        #expect(attempt.puzzleDate == solved.puzzleDate)
        #expect(attempt.mistakes == 1)
        #expect(attempt.firstTry == false)
        #expect(attempt.solvedAt?.hasSuffix("+00:00") == true)
        #expect(solved.streak?.current == 1)
        #expect(solved.streak?.lastSolvedDate == solved.puzzleDate)
    }

    @Test func attemptAnswers() throws {
        let lesson: PuzzleAttemptResponse = try fixture("attempt_lesson_response")
        #expect(lesson.attempt.puzzleID == "square-4x4-001")
        #expect(lesson.attempt.firstTry)
        #expect(lesson.attempt.puzzleDate == nil)
        #expect(lesson.attempt.firstMove == [1, 1])

        let daily: PuzzleAttemptResponse = try fixture("attempt_daily_response")
        #expect(daily.attempt.context == "daily")
        #expect(daily.streak?.best == 1)
    }

    @Test func batchAnswersEachItemOnItsOwn() throws {
        let batch: PuzzleAttemptBatchResponse = try fixture("attempt_batch_response")
        #expect(batch.results.map(\.status) == ["ok", "error", "error"])
        #expect(batch.results.map(\.detail) == [nil, "revision_mismatch", "puzzle_not_found"])
        #expect(batch.results[0].attempt?.solved == false)
        #expect(batch.results[0].attempt?.solutionShown == true)
        #expect(batch.results[0].attempt?.solvedAt == nil)
        #expect(batch.streak != nil)
    }

    @Test func progress() throws {
        let progress: PuzzleProgress = try fixture("progress")
        #expect(progress.solved == ["square-4x4-001"])
        #expect(progress.tracks.map(\.total) == [30, 40, 10])
        #expect(progress.tracks.first?.solved == 1)
        #expect(progress.streak.current == 1)
        #expect(progress.dailySolvedDates.count == 1)
    }

    @Test(arguments: [
        ("error_puzzle_not_found", 404, "puzzle_not_found"),
        ("error_invalid_date", 400, "invalid_date"),
        ("error_daily_not_available", 404, "daily_not_available"),
        ("error_revision_mismatch", 409, "revision_mismatch"),
        ("error_daily_mismatch", 422, "daily_mismatch"),
        ("error_invalid_attempt", 422, "invalid_attempt"),
        ("error_date_out_of_window", 422, "date_out_of_window"),
    ])
    func refusalsCarryACodeAndArePermanent(_ name: String, _ status: Int, _ code: String) throws {
        let error = APIError.http(status: status, body: try errorBody(name))
        #expect(error.detail == code)
        #expect(error.isPermanentRefusal)
    }

    @Test func aMissingSessionAndRateLimitsAreNotPermanent() throws {
        let noSession = APIError.http(status: 401, body: try errorBody("error_session_required_puzzles"))
        #expect(noSession.isSessionRequired)
        #expect(!noSession.isPermanentRefusal)
        #expect(!APIError.http(status: 429, body: #"{"error":"Rate limit exceeded: 60 per 1 minute"}"#).isPermanentRefusal)
        #expect(!APIError.http(status: 503, body: "").isPermanentRefusal)
        #expect(!APIError.timeout.isPermanentRefusal)
        // A validation failure has a list in `detail`, not a code; it is still final.
        #expect(APIError.http(status: 422, body: try errorBody("error_validation")).isPermanentRefusal)
    }

    @Test func attemptRequestUsesTheServersFieldNames() throws {
        let request = PuzzleAttemptRequest(puzzleID: "square-4x4-001", puzzleRevision: 1, context: .daily, puzzleDate: "2026-11-30",
                                           solved: true, mistakes: 1, hintsUsed: 2, solutionShown: false, durationMs: 4100,
                                           firstMove: [1, 1], clientTime: "2026-11-30T09:30:12Z", clientDate: "2026-11-30")
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(json.keys) == ["puzzle_id", "puzzle_revision", "context", "puzzle_date", "solved", "mistakes", "hints_used",
                                   "solution_shown", "duration_ms", "first_move", "client_time", "client_date"])
        #expect(json["context"] as? String == "daily")
        #expect(json["first_move"] as? [Int] == [1, 1])

        // A lesson sends no date at all.
        let lesson = PuzzleAttemptRequest(puzzleID: "square-4x4-001", puzzleRevision: 1, context: .lesson, solved: true,
                                          mistakes: 0, hintsUsed: 0, solutionShown: false)
        let lessonJSON = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(lesson)) as? [String: Any])
        #expect(lessonJSON["puzzle_date"] == nil)
    }
}

@Suite("Calendar days")
struct PuzzleDayTests {
    @Test func parsesOnlyRealDates() {
        #expect(PuzzleDay("2026-11-30")?.description == "2026-11-30")
        #expect(PuzzleDay("2026-02-29") == nil)
        #expect(PuzzleDay("12/01/2026") == nil)
        #expect(PuzzleDay("2026-1-1") == nil)
        #expect(PuzzleDay("") == nil)
    }

    @Test func arithmeticCrossesMonthsAndYears() throws {
        let day = try #require(PuzzleDay("2026-12-31"))
        #expect(day.adding(1).description == "2027-01-01")
        #expect(day.adding(-31).description == "2026-11-30")
        #expect(try #require(PuzzleDay("2026-11-27")).days(to: day) == 34)
        #expect(day.days(to: try #require(PuzzleDay("2026-12-30"))) == -1)
        #expect(try #require(PuzzleDay("2026-11-30")) < day)
    }

    @Test func aLocalDayFollowsTheCalendarItIsAskedIn() throws {
        // 03:30 UTC on the 1st is still the 30th in New York.
        let moment = try #require(ISO8601DateFormatter().date(from: "2026-12-01T03:30:00Z"))
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        #expect(PuzzleDay(moment, calendar: newYork).description == "2026-11-30")
        #expect(PuzzleDay.utc(moment).description == "2026-12-01")
    }
}

/// The mock follows the server's attempt rules, so the app behaves the same against either.
@Suite("Mock puzzle routes")
struct MockPuzzleTests {
    private func api() -> MockSquareOffAPI { MockSquareOffAPI(latency: .zero) }

    private func lesson(_ id: String, solved: Bool = true, mistakes: Int = 0, shown: Bool = false, revision: Int = 1) -> PuzzleAttemptRequest {
        PuzzleAttemptRequest(puzzleID: id, puzzleRevision: revision, context: .lesson, solved: solved, mistakes: mistakes,
                             hintsUsed: 0, solutionShown: shown, durationMs: 1000, firstMove: [0, 0])
    }

    private func daily(_ api: MockSquareOffAPI, _ date: String, context: PuzzleContext = .daily, today: String? = nil) async throws -> PuzzleAttemptResponse {
        let puzzle = try await api.dailyPuzzle(date: date).puzzle
        return try await api.recordPuzzleAttempt(PuzzleAttemptRequest(
            puzzleID: puzzle.id, puzzleRevision: puzzle.revision, context: context, puzzleDate: date, solved: true,
            mistakes: 0, hintsUsed: 0, solutionShown: false, clientDate: today ?? date))
    }

    @Test func catalogueMatchesTheBundledPacksAndCarriesNoAnswers() async throws {
        let catalog = try await api().puzzleCatalog()
        #expect(catalog.tracks.map(\.trackID) == PuzzleLibrary.bundled.tracks.map(\.packID))
        #expect(catalog.puzzles.count == PuzzleLibrary.bundled.puzzles.count)
        #expect(catalog.daily?.epoch == MockSquareOffAPI.dailyEpoch)
    }

    @Test func puzzleLookups() async throws {
        let api = api()
        #expect(try await api.puzzle(id: "combo-5x5-001").id == "combo-5x5-001")
        do {
            _ = try await api.puzzle(id: "no-such-puzzle")
            Issue.record("unknown puzzle served")
        } catch let error as APIError {
            #expect(error.status == 404 && error.detail == "puzzle_not_found")
        }
    }

    @Test func dailyNeedsARealOpenDate() async throws {
        let api = api()
        let first = try await api.dailyPuzzle(date: MockSquareOffAPI.dailyEpoch)
        #expect(first.number == 1)
        #expect(first.attempt == nil && first.streak == nil)   // no session yet
        #expect(try await api.dailyPuzzle(date: "2026-11-30").number == 4)
        for (date, status, code) in [("12/01/2026", 400, "invalid_date"), ("2020-01-01", 404, "daily_not_available"),
                                     ("2999-01-01", 404, "daily_not_available")] {
            do {
                _ = try await api.dailyPuzzle(date: date)
                Issue.record("\(date) served")
            } catch let error as APIError {
                #expect(error.status == status && error.detail == code)
            }
        }
    }

    @Test func attemptsNeedASession() async throws {
        do {
            _ = try await api().recordPuzzleAttempt(lesson("square-4x4-001"))
            Issue.record("attempt stored without a session")
        } catch let error as APIError {
            #expect(error.isSessionRequired)
        }
    }

    @Test func anAttemptIsAnUpsertThatNeverLosesASolve() async throws {
        let api = api()
        _ = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))

        let failed = try await api.recordPuzzleAttempt(lesson("square-4x4-001", solved: false, mistakes: 2, shown: true))
        #expect(!failed.attempt.solved && !failed.attempt.firstTry)

        // A later solve keeps the earlier mistakes and is not a first try.
        let solved = try await api.recordPuzzleAttempt(lesson("square-4x4-001", solved: true, mistakes: 0))
        #expect(solved.attempt.solved)
        #expect(solved.attempt.mistakes == 2)
        #expect(!solved.attempt.firstTry)

        // Sending anything again changes nothing.
        let again = try await api.recordPuzzleAttempt(lesson("square-4x4-001", solved: false, mistakes: 9))
        #expect(again.attempt == solved.attempt)

        let clean = try await api.recordPuzzleAttempt(lesson("diamond-5x5-001"))
        #expect(clean.attempt.firstTry)

        let progress = try await api.puzzleProgress(date: "2026-11-30")
        #expect(Set(progress.solved) == ["square-4x4-001", "diamond-5x5-001"])
        #expect(progress.tracks.first { $0.trackID == "basics" }?.solved == 2)
    }

    @Test func refusals() async throws {
        let api = api()
        _ = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        var dated = lesson("square-4x4-001")
        dated.puzzleDate = "2026-11-30"
        var wrongDaily = lesson("square-4x4-001")
        wrongDaily.context = .daily
        wrongDaily.puzzleDate = "2026-11-28"
        var undated = wrongDaily
        undated.puzzleDate = nil
        for (request, status, code) in [(lesson("no-such-puzzle"), 404, "puzzle_not_found"),
                                        (lesson("square-4x4-001", revision: 7), 409, "revision_mismatch"),
                                        (dated, 422, "invalid_attempt"),
                                        (wrongDaily, 422, "daily_mismatch"),
                                        (undated, 422, "date_out_of_window")] {
            do {
                _ = try await api.recordPuzzleAttempt(request)
                Issue.record("\(code) accepted")
            } catch let error as APIError {
                #expect(error.status == status && error.detail == code)
            }
        }
    }

    @Test func aBatchAnswersInRequestOrder() async throws {
        let api = api()
        _ = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        let batch = try await api.recordPuzzleAttempts(PuzzleAttemptBatchRequest(
            attempts: [lesson("square-4x4-001"), lesson("combo-5x5-001", revision: 7), lesson("no-such-puzzle"), lesson("diamond-5x5-001")],
            clientDate: "2026-11-30"))
        #expect(batch.results.map(\.status) == ["ok", "error", "error", "ok"])
        #expect(batch.results.map(\.detail) == [nil, "revision_mismatch", "puzzle_not_found", nil])
        #expect(try await api.puzzleProgress(date: "2026-11-30").solved.count == 2)
    }

    @Test func theStreakIsTheRunEndingTodayOrYesterday() async throws {
        let api = api()
        _ = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        #expect(try await daily(api, "2026-11-27").streak == PuzzleStreak(current: 1, best: 1, lastSolvedDate: "2026-11-27"))
        #expect(try await daily(api, "2026-11-28").streak?.current == 2)
        // A past daily played as an archive earns no day.
        #expect(try await daily(api, "2026-11-29", context: .archive, today: "2026-11-30").streak?.current == 0)

        // Seen the day after: still alive. Two days after: gone, but remembered as the best.
        #expect(try await api.puzzleProgress(date: "2026-11-29").streak == PuzzleStreak(current: 2, best: 2, lastSolvedDate: "2026-11-28"))
        let later = try await api.puzzleProgress(date: "2026-11-30")
        #expect(later.streak == PuzzleStreak(current: 0, best: 2, lastSolvedDate: "2026-11-28"))
        #expect(later.dailySolvedDates == ["2026-11-28", "2026-11-27"])

        // The daily answer carries the attempt for that day only.
        #expect(try await api.dailyPuzzle(date: "2026-11-28").attempt?.solved == true)
        #expect(try await api.dailyPuzzle(date: "2026-11-30").attempt == nil)
    }

    @Test func aGuestsAttemptsFollowTheAccountAtSignIn() async throws {
        let api = api()
        let guest = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        _ = try await api.recordPuzzleAttempt(lesson("square-4x4-001"))
        _ = try await daily(api, "2026-11-30")

        _ = try await api.login(LoginRequest(emailOrUsername: MockSquareOffAPI.demoUsername, password: MockSquareOffAPI.demoPassword))
        // The account already solved one puzzle on its own: its row wins.
        _ = try await api.recordPuzzleAttempt(lesson("square-4x4-001", mistakes: 3))
        #expect(try await api.puzzleProgress(date: "2026-11-30").streak.current == 0)

        let guestToken = try #require(guest.accessToken)
        _ = try await api.claimGuest(ClaimGuestRequest(guestToken: guestToken))
        let progress = try await api.puzzleProgress(date: "2026-11-30")
        #expect(progress.solved == ["square-4x4-001"])
        #expect(progress.streak.current == 1)
        #expect(try await api.dailyPuzzle(date: "2026-11-30").attempt?.solved == true)
    }
}

/// Opt-in: the puzzle routes on the local server, through the real client, with a fresh guest.
/// `SQUAREOFF_LIVE_API=1 swift test --filter LivePuzzle`.
@Suite("Live puzzle routes (local server)", .enabled(if: ProcessInfo.processInfo.environment["SQUAREOFF_LIVE_API"] == "1"))
struct LivePuzzleTests {
    let box = LiveTokenBox()
    var api: LiveSquareOffAPI { LiveSquareOffAPI(environment: .local, tokenProvider: box) }

    @Test func aGuestSolvesALessonAndTheDaily() async throws {
        let today = PuzzleDay(Date()).description

        // No session: the catalogue and the daily are public, and the daily has no attempt.
        let catalog = try await api.puzzleCatalog()
        #expect(catalog.tracks.map(\.trackID) == PuzzleLibrary.bundled.tracks.map(\.packID))
        for summary in catalog.puzzles {
            #expect(PuzzleLibrary.bundled.puzzle(id: summary.id)?.revision == summary.revision, "\(summary.id): run scripts/sync-puzzles.sh")
        }
        let open = try await api.dailyPuzzle(date: today)
        #expect(open.attempt == nil && open.streak == nil)
        #expect(open.puzzle.isPlayable, "today's daily uses a goal this build knows")
        // Whatever the daily is, this engine derives the numbers the server expects.
        let derived = try open.puzzle.deriveExpect()
        #expect(derived == open.puzzle.expect)
        await #expect(throws: APIError.self) {
            _ = try await api.recordPuzzleAttempt(PuzzleAttemptRequest(puzzleID: "square-4x4-001", puzzleRevision: 1, context: .lesson,
                                                                       solved: true, mistakes: 0, hintsUsed: 0, solutionShown: false))
        }

        let guest = try await api.createGuest(CreateGuestRequest(name: "Guest", color: "#0583D2"))
        box.token = try #require(guest.accessToken)

        let fetched = try await api.puzzle(id: "fork-5x5-001")
        #expect(fetched == PuzzleLibrary.bundled.puzzle(id: "fork-5x5-001"))

        let lesson = try await api.recordPuzzleAttempt(PuzzleAttemptRequest(
            puzzleID: "fork-5x5-001", puzzleRevision: 1, context: .lesson, solved: true, mistakes: 0, hintsUsed: 0,
            solutionShown: false, durationMs: 5000, firstMove: [1, 1], clientTime: Date().formatted(.iso8601), clientDate: today))
        #expect(lesson.attempt.firstTry)

        let daily = try await api.recordPuzzleAttempt(PuzzleAttemptRequest(
            puzzleID: open.puzzle.id, puzzleRevision: open.puzzle.revision, context: .daily, puzzleDate: today, solved: true,
            mistakes: 2, hintsUsed: 1, solutionShown: false, durationMs: 30_000, firstMove: [0, 0],
            clientTime: Date().formatted(.iso8601), clientDate: today))
        #expect(daily.attempt.context == "daily")
        #expect(daily.streak?.current == 1)

        let batch = try await api.recordPuzzleAttempts(PuzzleAttemptBatchRequest(attempts: [
            PuzzleAttemptRequest(puzzleID: "square-4x4-001", puzzleRevision: 1, context: .lesson, solved: true, mistakes: 1, hintsUsed: 0, solutionShown: false),
            PuzzleAttemptRequest(puzzleID: "combo-5x5-001", puzzleRevision: 9, context: .lesson, solved: true, mistakes: 0, hintsUsed: 0, solutionShown: false),
        ], clientDate: today))
        #expect(batch.results.map(\.status) == ["ok", "error"])
        #expect(batch.results[1].detail == "revision_mismatch")

        let progress = try await api.puzzleProgress(date: today)
        #expect(Set(progress.solved) == ["fork-5x5-001", "square-4x4-001"])
        #expect(progress.streak.current == 1)
        #expect(progress.dailySolvedDates == [today])

        let again = try await api.dailyPuzzle(date: today)
        #expect(again.attempt?.solved == true)
        #expect(again.attempt?.mistakes == 2)
    }
}
