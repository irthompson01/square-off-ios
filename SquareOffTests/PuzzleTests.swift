import Foundation
import SquareOffCore
import SquareOffNet
import Testing
@testable import SquareOff

private func bundled(_ id: String) throws -> Puzzle {
    try #require(PuzzleLibrary.bundled.puzzle(id: id))
}

private let solvedFirstTry = PuzzleOutcome(solved: true, mistakes: 0, hintsUsed: 0, solutionShown: false, durationMs: 4100, firstMove: Cell(row: 1, col: 1))

/// A clock the test moves by hand.
private final class TestClock: @unchecked Sendable {
    var date: Date
    init(_ iso: String) { date = ISO8601DateFormatter().date(from: iso)! }
    func set(_ iso: String) { date = ISO8601DateFormatter().date(from: iso)! }
}

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

@MainActor
private struct Rig {
    let api = SpyAPI()
    let defaults = UserDefaults(suiteName: "SquareOffTests.puzzles.\(UUID().uuidString)")!
    let clock = TestClock("2026-11-30T15:00:00Z")
    var hasSession = true

    func center() -> PuzzleCenter {
        let api = api, clock = clock, hasSession = hasSession
        return PuzzleCenter(api: { api }, ensureSession: {}, hasSession: { hasSession }, storageID: { "test" },
                            defaults: defaults, now: { clock.date }, calendar: { utc })
    }
}

@MainActor
@Suite("Puzzle progress and the attempt queue")
struct PuzzleCenterTests {
    @Test func lessonsComeFromTheBundleUntilTheCatalogueArrives() async throws {
        let rig = Rig()
        let center = rig.center()
        #expect(center.tracks.map(\.id) == ["basics", "tactics", "endgames"])
        #expect(center.tracks.map(\.puzzles.count) == [30, 40, 10])
        #expect(center.place(of: "fork-5x5-001")?.track.id == "tactics")
        #expect(center.nextPuzzleID(after: "square-4x4-001") == center.tracks[0].puzzles[1].id)
        // The last puzzle of a track has no "next": it never jumps to the next track.
        #expect(center.nextPuzzleID(after: try #require(center.tracks[0].puzzles.last).id) == nil)

        // The server now lists two puzzles in one track.
        let small = PuzzleLibrary(tracks: [PuzzlePack(packID: "basics", title: "Shapes and scoring", puzzles: [try bundled("square-4x4-001"), try bundled("combo-5x5-001")])])
        await rig.api.setCatalogReply(SpyAPI.catalog(of: small))
        await center.refresh()
        #expect(center.tracks.map(\.id) == ["basics"])
        #expect(center.tracks[0].puzzles.map(\.id) == ["square-4x4-001", "combo-5x5-001"])
        // No session was needed for the catalogue, and nothing was fetched: the bundle has both.
        #expect(await rig.api.puzzleFetches.isEmpty)
    }

    @Test func aSolvedLessonIsMarkedAtOnceAndSent() async throws {
        let rig = Rig()
        let center = rig.center()
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)

        #expect(center.isSolved("square-4x4-001"))
        #expect(center.solvedCount(in: center.tracks[0]) == 1)
        #expect(center.queuedCount == 0)
        let sent = try #require(await rig.api.attemptRequests.first)
        #expect(sent.puzzleID == "square-4x4-001")
        #expect(sent.puzzleRevision == 1)
        #expect(sent.context == .lesson)
        #expect(sent.puzzleDate == nil)
        #expect(sent.solved && sent.mistakes == 0 && !sent.solutionShown)
        #expect(sent.durationMs == 4100)
        #expect(sent.firstMove == [1, 1])
        #expect(sent.clientDate == "2026-11-30")
        #expect(sent.clientTime?.hasPrefix("2026-11-30T15:00:00") == true)
    }

    @Test func aShownSolutionIsRecordedButNotSolved() async throws {
        let rig = Rig()
        let center = rig.center()
        let outcome = PuzzleOutcome(solved: false, mistakes: 2, hintsUsed: 1, solutionShown: true, durationMs: 9000, firstMove: nil)
        await center.record(outcome, puzzle: try bundled("square-4x4-001"), context: .lesson)
        #expect(!center.isSolved("square-4x4-001"))
        let sent = try #require(await rig.api.attemptRequests.first)
        #expect(!sent.solved && sent.solutionShown && sent.mistakes == 2 && sent.hintsUsed == 1)
    }

    @Test func offlineAttemptsQueueSurviveARelaunchAndGoOutInOneBatch() async throws {
        let rig = Rig()
        var center = rig.center()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt", "recordPuzzleAttempts"])
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .lesson)
        #expect(center.queuedCount == 2)
        #expect(center.isSolved("square-4x4-001"), "solved on the device even though the server has not heard")

        await center.flush()
        #expect(center.queuedCount == 2, "still offline: nothing is lost")

        // Relaunch.
        center = rig.center()
        #expect(center.queuedCount == 2)
        #expect(center.isSolved("combo-5x5-001"))

        await rig.api.setNetworkFailing([])
        await center.flush()
        #expect(center.queuedCount == 0)
        let batch = try #require(await rig.api.batchRequests.last)
        #expect(batch.attempts.map(\.puzzleID) == ["square-4x4-001", "combo-5x5-001"])
        #expect(batch.clientDate == "2026-11-30")
    }

    @Test func refusedBatchItemsLeaveTheQueueWithTheStoredOnes() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt"])
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .lesson)
        // The server refuses one item for good; the other is stored.
        await rig.api.setBatchRefusals(["combo-5x5-001": "revision_mismatch"])
        await center.flush()
        #expect(center.queuedCount == 0)
    }

    @Test func aRefusedBatchFallsBackToSingleSends() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt"])
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .lesson)
        await rig.api.setNetworkFailing([])
        // One malformed item makes the server refuse the whole request.
        await rig.api.setFailure("recordPuzzleAttempts", status: 422, detail: "invalid")
        await center.flush()
        #expect(center.queuedCount == 0)
        #expect(await rig.api.attemptRequests.map(\.puzzleID).suffix(2) == ["square-4x4-001", "combo-5x5-001"])
    }

    @Test(arguments: [(409, "revision_mismatch"), (422, "daily_mismatch"), (422, "invalid_attempt"), (404, "puzzle_not_found")])
    func aFinalRefusalIsDroppedNotQueued(_ status: Int, _ detail: String) async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setFailure("recordPuzzleAttempt", status: status, detail: detail)
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        #expect(center.queuedCount == 0)
    }

    @Test(arguments: [(401, "session_required"), (429, ""), (500, "boom"), (404, "Not Found"), (405, "Method Not Allowed")])
    func anythingThatMayPassLaterIsKept(_ status: Int, _ detail: String) async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setFailure("recordPuzzleAttempt", status: status, detail: detail)
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        // A plain 404 is a server without the puzzle routes, not a refusal of this attempt.
        #expect(center.queuedCount == 1)
    }

    @Test func theQueueKeepsTheNewestHundred() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt"])
        let puzzle = try bundled("square-4x4-001")
        for mistakes in 0..<103 {
            let outcome = PuzzleOutcome(solved: false, mistakes: mistakes, hintsUsed: 0, solutionShown: true, durationMs: 1, firstMove: nil)
            await center.record(outcome, puzzle: puzzle, context: .lesson)
        }
        #expect(center.queuedCount == 100)
        #expect(center.saved.queue.first?.mistakes == 3)
    }

    @Test func aChangedPuzzleIsFetchedOnceAndTheBundleCoversTheRest() async throws {
        let rig = Rig()
        let center = rig.center()
        let original = try bundled("square-4x4-001")
        let revised = Puzzle(id: original.id, revision: 2, boardSize: original.boardSize, setup: original.setup, goal: original.goal,
                             solution: [PuzzleStep(accept: [Cell(row: 3, col: 3)])], theme: original.theme, difficulty: 2, text: original.text)
        await rig.api.setServerPuzzle(revised)
        var catalog = SpyAPI.catalog()
        catalog = PuzzleCatalog(contentVersion: 10, tracks: catalog.tracks, puzzles: catalog.puzzles.map {
            $0.id == original.id ? .init(id: $0.id, revision: 2, trackID: $0.trackID, boardSize: $0.boardSize, goal: $0.goal, theme: $0.theme, difficulty: 2, title: $0.title) : $0
        }, daily: catalog.daily)
        await rig.api.setCatalogReply(catalog)

        await center.refresh()
        #expect(await rig.api.puzzleFetches == [original.id], "only the changed puzzle is fetched")
        #expect(try await center.puzzle(id: original.id).revision == 2)
        #expect(try await center.puzzle(id: "combo-5x5-001").revision == 1)
        #expect(await rig.api.puzzleFetches == [original.id])

        // The fetched copy survives a relaunch, offline.
        await rig.api.setNetworkFailing(["puzzle", "puzzleCatalog"])
        #expect(try await rig.center().puzzle(id: original.id) == revised)
    }

    @Test func aPuzzleThatCannotBeFetchedFallsBackToTheDevicesCopy() async throws {
        let rig = Rig()
        let center = rig.center()
        var catalog = SpyAPI.catalog()
        catalog = PuzzleCatalog(contentVersion: 10, tracks: catalog.tracks, puzzles: catalog.puzzles.map {
            .init(id: $0.id, revision: $0.id == "square-4x4-001" ? 2 : $0.revision, trackID: $0.trackID, boardSize: $0.boardSize, goal: $0.goal, theme: $0.theme, difficulty: $0.difficulty, title: $0.title)
        }, daily: catalog.daily)
        await rig.api.setCatalogReply(catalog)
        await rig.api.setNetworkFailing(["puzzle"])
        await center.refresh()
        #expect(try await center.puzzle(id: "square-4x4-001").revision == 1, "playable offline with the old revision")

        await #expect(throws: (any Error).self) { _ = try await center.puzzle(id: "not-in-the-bundle") }
    }

    @Test func progressComesFromTheServerAndKeepsWhatIsStillQueued() async throws {
        var rig = Rig()
        let center = rig.center()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt", "recordPuzzleAttempts"])
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .lesson)
        await rig.api.setProgressReply(PuzzleProgress(solved: ["square-4x4-001"], tracks: [],
                                                      streak: PuzzleStreak(current: 3, best: 5, lastSolvedDate: "2026-11-29"),
                                                      dailySolvedDates: ["2026-11-29", "2026-11-28", "2026-11-27"]))
        await center.refresh()
        #expect(center.saved.solved == ["square-4x4-001", "combo-5x5-001"])
        #expect(center.currentStreak == 3)
        #expect(!center.isDailySolvedToday)
        #expect(center.isDailySolved(on: "2026-11-29"))

        // Without a session nothing is asked about progress (reading never mints a guest).
        rig.hasSession = false
        let fresh = Rig()
        var guestless = fresh
        guestless.hasSession = false
        await guestless.center().refresh()
        #expect(await fresh.api.calls.contains("puzzleProgress") == false)
        #expect(await fresh.api.calls.contains("puzzleCatalog"))
    }

    @Test func aStreakThatEndedBeforeYesterdayReadsAsZero() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setProgressReply(PuzzleProgress(solved: [], tracks: [], streak: PuzzleStreak(current: 4, best: 4, lastSolvedDate: "2026-11-30"), dailySolvedDates: ["2026-11-30"]))
        await center.refresh()
        #expect(center.currentStreak == 4)
        rig.clock.set("2026-12-01T23:00:00Z")
        #expect(center.currentStreak == 4, "yesterday's solve still counts today")
        #expect(!center.isDailySolvedToday)
        rig.clock.set("2026-12-02T00:30:00Z")
        #expect(center.currentStreak == 0)
    }

    @Test func theDailyIsFetchedForTheLocalDateAndRecordedOncePerDay() async throws {
        let rig = Rig()
        let center = rig.center()
        let today = center.today
        #expect(today.description == "2026-11-30")
        let puzzle = try bundled("combo-5x5-001")
        await rig.api.setDailyReply(DailyPuzzleResponse(puzzleDate: "2026-11-30", number: 4, puzzle: puzzle, attempt: nil,
                                                        streak: PuzzleStreak(current: 2, best: 2, lastSolvedDate: "2026-11-29")))
        guard case .ready(let daily, let stale) = await center.daily(date: today) else {
            Issue.record("daily not served")
            return
        }
        #expect(!stale && daily.number == 4)
        #expect(await rig.api.dailyDates == ["2026-11-30"])
        #expect(center.currentStreak == 2)
        #expect(!center.isDailySolvedToday)

        await rig.api.setStreakReply(PuzzleStreak(current: 3, best: 3, lastSolvedDate: "2026-11-30"))
        let outcome = PuzzleOutcome(solved: true, mistakes: 1, hintsUsed: 0, solutionShown: false, durationMs: 18_250, firstMove: Cell(row: 3, col: 4))
        let streak = await center.record(outcome, puzzle: puzzle, context: .daily, date: today, number: 4)
        #expect(streak?.current == 3)
        #expect(center.isDailySolvedToday)
        #expect(center.saved.dailyResults["2026-11-30"] == .init(number: 4, mistakes: 1, solved: true, solutionShown: false))
        let sent = try #require(await rig.api.attemptRequests.last)
        #expect(sent.context == .daily && sent.puzzleDate == "2026-11-30")
    }

    @Test func aDailySolvedOfflineMovesTheStreakAtOnce() async throws {
        let rig = Rig()
        let center = rig.center()
        await rig.api.setProgressReply(PuzzleProgress(solved: [], tracks: [], streak: PuzzleStreak(current: 2, best: 6, lastSolvedDate: "2026-11-29"), dailySolvedDates: ["2026-11-29"]))
        await center.refresh()
        await rig.api.setNetworkFailing(["recordPuzzleAttempt", "recordPuzzleAttempts"])
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .daily, date: center.today, number: 4)
        #expect(center.currentStreak == 3)
        #expect(center.saved.streak?.best == 6)
        #expect(center.isDailySolvedToday)
        #expect(center.queuedCount == 1)
    }

    @Test func aPastDailyIsAnArchiveAttemptAndEarnsNoDay() async throws {
        let rig = Rig()
        let center = rig.center()
        let day = try #require(PuzzleDay("2026-11-28"))
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .archive, date: day, number: 2)
        #expect(center.currentStreak == 0)
        #expect(center.isDailySolved(on: "2026-11-28"), "shown as solved on that day's screen")
        #expect(center.saved.dailySolvedDates.isEmpty)
        #expect(await rig.api.attemptRequests.last?.context == .archive)
    }

    @Test func theDailyFallsBackToTheCachedCopyOffline() async throws {
        let rig = Rig()
        let center = rig.center()
        let reply = DailyPuzzleResponse(puzzleDate: "2026-11-30", number: 4, puzzle: try bundled("combo-5x5-001"))
        await rig.api.setDailyReply(reply)
        _ = await center.daily(date: center.today)

        await rig.api.setNetworkFailing(["dailyPuzzle"])
        #expect(await rig.center().daily(date: center.today) == .ready(reply, stale: true))
        let other = try #require(PuzzleDay("2026-11-29"))
        guard case .failed = await center.daily(date: other) else {
            Issue.record("a day that was never fetched cannot be served offline")
            return
        }

        await rig.api.setNetworkFailing([])
        await rig.api.setDailyReply(nil)   // 404 daily_not_available
        #expect(await center.daily(date: other) == .notAvailable)
    }

    @Test func aDailySolvedElsewhereShowsAsSolvedHere() async throws {
        let rig = Rig()
        let center = rig.center()
        let attempt = PuzzleAttemptRecord(puzzleID: "combo-5x5-001", puzzleRevision: 1, context: "daily", puzzleDate: "2026-11-30", solved: true,
                                          firstTry: false, mistakes: 2, hintsUsed: 0, solutionShown: false, durationMs: 1, firstMove: nil, solvedAt: "2026-11-30T12:00:00+00:00")
        await rig.api.setDailyReply(DailyPuzzleResponse(puzzleDate: "2026-11-30", number: 4, puzzle: try bundled("combo-5x5-001"), attempt: attempt,
                                                        streak: PuzzleStreak(current: 1, best: 1, lastSolvedDate: "2026-11-30")))
        _ = await center.daily(date: center.today)
        #expect(center.isDailySolvedToday)
        #expect(center.saved.dailyResults["2026-11-30"]?.mistakes == 2)
    }

    @Test func signingInKeepsGuestProgressAndSigningOutStartsClean() async throws {
        let rig = Rig()
        let center = rig.center()
        await center.record(solvedFirstTry, puzzle: try bundled("square-4x4-001"), context: .lesson)
        await center.record(solvedFirstTry, puzzle: try bundled("combo-5x5-001"), context: .daily, date: center.today, number: 4)

        center.accountChanged(from: nil, to: "user-1")
        #expect(center.isSolved("square-4x4-001"))
        #expect(center.isDailySolvedToday)

        center.accountChanged(from: "user-1", to: nil)
        #expect(!center.isSolved("square-4x4-001"))
        #expect(!center.isDailySolvedToday)
        #expect(center.currentStreak == 0)
    }
}

@MainActor
@Suite("Puzzle session")
struct PuzzleSessionTests {
    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func session(_ id: String) throws -> PuzzleSession {
        let session = try PuzzleSession(puzzle: bundled(id))
        session.scriptDelay = .zero
        session.playsSounds = false
        return session
    }

    @Test func redsReplyPlaysByItselfAndTheFinishIsReportedOnce() async throws {
        let session = try session("fork-5x5-001")
        var outcomes: [PuzzleOutcome] = []
        session.onFinished = { outcomes.append($0) }

        session.tap(Cell(row: 1, col: 1))
        #expect(session.isScripting && !session.canTap)
        try await waitUntil { session.run.status == .awaiting }
        #expect(session.run.stepIndex == 1)
        #expect(session.placeCount == 2)

        session.tap(Cell(row: 1, col: 2))
        #expect(session.run.status == .solved)
        #expect(session.scoreCount == 1)
        #expect(outcomes.count == 1)
        #expect(outcomes.first?.solved == true)
        // Nothing more is reported, whatever is tapped afterwards.
        session.tap(Cell(row: 4, col: 0))
        session.retry()
        #expect(outcomes.count == 1)
    }

    @Test func theRightEndgameMoveIsReportedAtOnceThenPlaysOut() async throws {
        let session = try session("endgame-4x4-001")
        var outcomes: [PuzzleOutcome] = []
        session.onFinished = { outcomes.append($0) }

        session.tap(session.puzzle.solution[0].accept[0])
        #expect(session.run.status == .finishing)
        #expect(session.isScripting && !session.canTap)
        #expect(!session.run.isFinished)
        // Recorded before the rest of the game is shown, so leaving now loses nothing.
        #expect(outcomes.count == 1)
        #expect(outcomes.first?.solved == true)

        try await waitUntil { session.run.status == .solved }
        #expect(session.run.game.isOver)
        #expect(session.run.ending == "Blue wins by 4.")
        #expect(session.placeCount == 1 + (session.puzzle.solutionLine?.line.count ?? 0))
        #expect(outcomes.count == 1)
    }

    @Test func leavingDuringThePlayOutStopsItAndKeepsTheResult() async throws {
        let session = try PuzzleSession(puzzle: bundled("endgame-4x4-001"))
        session.playsSounds = false
        session.scriptDelay = .milliseconds(200)
        var outcomes: [PuzzleOutcome] = []
        session.onFinished = { outcomes.append($0) }

        session.tap(session.puzzle.solution[0].accept[0])
        session.stop()
        try await Task.sleep(for: .milliseconds(350))
        #expect(session.run.status == .finishing)
        #expect(session.placeCount == 1)
        #expect(outcomes.count == 1)
    }

    @Test func aRefutationPlaysOutThenWaitsForTryAgain() async throws {
        let session = try session("endgame-4x4-001")
        let refutation = try #require(session.puzzle.refutations.first)
        session.tap(refutation.move)
        #expect(session.run.status == .refuting)
        try await waitUntil { session.run.status == .wrong }
        #expect(session.run.game.isOver)
        #expect(session.run.feedback?.text == "Red wins by \(-refutation.finalDiff).")

        session.retry()
        #expect(session.canTap)
        #expect(session.spins.isEmpty)
        #expect(session.run.mistakes == 1)
    }

    @Test func tryAgainDuringARefutationStopsTheScript() async throws {
        let session = try PuzzleSession(puzzle: bundled("endgame-4x4-001"))
        session.playsSounds = false
        session.scriptDelay = .milliseconds(200)
        session.tap(try #require(session.puzzle.refutations.first).move)
        session.reveal()
        try await Task.sleep(for: .milliseconds(350))
        // The board is back at the start with the answer marked; no scripted move landed on it.
        #expect(session.run.status == .awaiting)
        #expect(session.run.game == (try session.puzzle.startingGame()))
        #expect(session.markers == [session.puzzle.solution[0].accept[0]: .answer])
    }

    @Test func hintMarkersUseTheBoardsMarkerKinds() throws {
        let session = try session("fork-5x5-001")
        #expect(session.markers.isEmpty)
        session.hint()
        #expect(session.markers[Cell(row: 1, col: 1)] == .hint)
        #expect(session.run.hintsUsed == 1)
    }
}

@Suite("Puzzle links")
struct PuzzleLinkTests {
    private func parse(_ string: String) -> DeepLink? { DeepLink.parse(URL(string: string)!) }

    @Test func universalAndCustomSchemeLinks() {
        #expect(parse("https://square-off.com/puzzles") == .puzzles)
        #expect(parse("https://square-off.com/puzzles/") == .puzzles)
        #expect(parse("https://square-off.com/puzzles/daily") == .dailyPuzzle(date: nil))
        #expect(parse("https://www.square-off.com/puzzles/daily?date=2026-11-28") == .dailyPuzzle(date: "2026-11-28"))
        #expect(parse("https://square-off.com/puzzles/track/tactics") == .puzzleTrack(id: "tactics"))
        #expect(parse("https://square-off.com/puzzles/fork-5x5-001") == .puzzle(id: "fork-5x5-001"))
        #expect(parse("squareoff://puzzles") == .puzzles)
        #expect(parse("squareoff://puzzles/daily") == .dailyPuzzle(date: nil))
        #expect(parse("squareoff://puzzles/track/basics") == .puzzleTrack(id: "basics"))
        #expect(parse("squareoff://puzzles/combo-5x5-001") == .puzzle(id: "combo-5x5-001"))
    }

    @Test func aBadDateMeansTodayAndStrangePathsAreIgnored() {
        #expect(parse("https://square-off.com/puzzles/daily?date=12/01/2026") == .dailyPuzzle(date: nil))
        #expect(parse("https://square-off.com/puzzles/daily?date=tomorrow") == .dailyPuzzle(date: nil))
        #expect(parse("https://square-off.com/puzzles/daily/extra") == nil)
        #expect(parse("https://square-off.com/puzzles/track") == nil)
        #expect(parse("https://square-off.com/puzzles/track/tactics/extra") == nil)
        #expect(parse("https://square-off.com/puzzles/Bad_ID") == nil)
        #expect(parse("https://square-off.com/puzzles/ab") == nil)
        #expect(parse("https://square-off.com/puzzles/a/b") == nil)
        // The old links still parse.
        #expect(parse("https://square-off.com/guest/42424") == .join(code: 42424))
    }

    @MainActor
    @Test func linksOpenTheLearnTabAndThePuzzle() {
        let app = AppModel(configuration: .mock, localGames: LocalGameStore(defaults: UserDefaults(suiteName: "SquareOffTests.\(UUID().uuidString)")!))
        app.open(URL(string: "https://square-off.com/puzzles/track/tactics")!)
        #expect(app.selectedTab == .learn)
        #expect(app.learnPath == [.track("tactics")])
        #expect(app.presentedPuzzle == nil)

        app.open(URL(string: "https://square-off.com/puzzles/fork-5x5-001")!)
        #expect(app.learnPath.isEmpty)
        #expect(app.presentedPuzzle == .lesson(id: "fork-5x5-001"))

        app.closePuzzle()
        app.open(URL(string: "squareoff://puzzles/daily?date=2026-11-28")!)
        #expect(app.presentedPuzzle == .daily(date: PuzzleDay("2026-11-28")))

        app.closePuzzle()
        app.openNotification([DailyReminder.routeKey: DailyReminder.dailyRoute])
        #expect(app.presentedPuzzle == .daily(date: nil))
        app.closePuzzle()
        app.openNotification(["route": "something-else"])
        #expect(app.presentedPuzzle == nil)
    }

    @MainActor
    @Test func aPuzzleWaitsForALocalGameToBePutAway() {
        let app = AppModel(configuration: .mock, localGames: LocalGameStore(defaults: UserDefaults(suiteName: "SquareOffTests.\(UUID().uuidString)")!))
        app.start(GameConfig(mode: .passAndPlay, boardSize: 6, timerSeconds: 0, players: [
            SetupPlayer(id: 1, name: "One", colorHex: "#4C8BF5"), SetupPlayer(id: 2, name: "Two", colorHex: "#DD5144"),
        ]))
        #expect(app.isGamePresented)

        app.openPuzzle(.lesson(id: "fork-5x5-001"))
        // The game cover goes first; the puzzle follows once it has been dismissed.
        #expect(!app.isGamePresented)
        #expect(app.presentedPuzzle == nil)
        app.gameDismissed()
        #expect(app.presentedPuzzle == .lesson(id: "fork-5x5-001"))
        #expect(app.activeGame != nil, "the game is still there for Continue")
    }
}

private actor FakeScheduler: ReminderScheduling {
    var allows: Bool
    private(set) var scheduled: [ReminderRequest] = []
    private(set) var asked = 0

    init(allows: Bool) { self.allows = allows }

    func requestAuthorization() async -> Bool {
        asked += 1
        return allows
    }

    func replace(prefix: String, with requests: [ReminderRequest]) async {
        scheduled = scheduled.filter { !$0.id.hasPrefix(prefix) } + requests
    }
}

@MainActor
@Suite("Daily reminder")
struct DailyReminderTests {
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func plansAWeekStartingTodayWhenTheTimeIsStillAhead() {
        let dates = DailyReminderPlan.fireDates(now: date("2026-11-30T07:00:00Z"), minutes: 9 * 60, solvedToday: false, calendar: utc)
        #expect(dates.count == 7)
        #expect(dates.first == date("2026-11-30T09:00:00Z"))
        #expect(dates.last == date("2026-12-06T09:00:00Z"))
    }

    @Test func skipsTodayOnceTheTimeHasPassedOrThePuzzleIsSolved() {
        let late = DailyReminderPlan.fireDates(now: date("2026-11-30T09:00:00Z"), minutes: 9 * 60, solvedToday: false, calendar: utc)
        #expect(late.first == date("2026-12-01T09:00:00Z"))
        #expect(late.count == 7)

        let solved = DailyReminderPlan.fireDates(now: date("2026-11-30T07:00:00Z"), minutes: 9 * 60, solvedToday: true, calendar: utc)
        #expect(solved.first == date("2026-12-01T09:00:00Z"))
        #expect(solved.count == 7)
        #expect(Set(solved).count == 7)
    }

    @Test func turningItOnAsksForPermissionAndSchedules() async {
        let scheduler = FakeScheduler(allows: true)
        let defaults = UserDefaults(suiteName: "SquareOffTests.reminder.\(UUID().uuidString)")!
        let reminder = DailyReminder(scheduler: scheduler, defaults: defaults, now: { Date() })
        #expect(!reminder.isEnabled)
        #expect(reminder.minutes == DailyReminder.defaultMinutes)

        #expect(await reminder.setEnabled(true, solvedToday: false))
        #expect(reminder.isEnabled)
        #expect(await scheduler.asked == 1)
        let scheduled = await scheduler.scheduled
        #expect(scheduled.count == 7)
        #expect(scheduled.allSatisfy { $0.id.hasPrefix(DailyReminder.idPrefix) && $0.title == "Daily puzzle" })
        #expect(Set(scheduled.map(\.id)).count == 7)

        // The choice survives a relaunch; turning it off clears what was planned.
        #expect(DailyReminder(scheduler: scheduler, defaults: defaults).isEnabled)
        await reminder.setEnabled(false, solvedToday: false)
        #expect(await scheduler.scheduled.isEmpty)
        #expect(!defaults.bool(forKey: DailyReminder.enabledKey))
    }

    @Test func aRefusedPermissionLeavesItOff() async {
        let scheduler = FakeScheduler(allows: false)
        let reminder = DailyReminder(scheduler: scheduler, defaults: UserDefaults(suiteName: "SquareOffTests.reminder.\(UUID().uuidString)")!)
        #expect(await reminder.setEnabled(true, solvedToday: false) == false)
        #expect(!reminder.isEnabled)
        #expect(await scheduler.scheduled.isEmpty)
    }
}

@Suite("Rulebook puzzle links")
struct RulebookPuzzleLinkTests {
    /// The five "Try it" links of the web rulebook, each pointing at a bundled puzzle with the same title.
    @Test func everyLinkedPuzzleShipsWithTheApp() {
        var linked: [(String, String)] = []
        for section in Rulebook.sections {
            for block in section.blocks + section.subsections.flatMap(\.blocks) {
                if case .puzzle(let id, let title) = block { linked.append((id, title)) }
            }
        }
        #expect(linked.map(\.0) == ["square-4x4-001", "diamond-5x5-001", "score-most-6x6-001", "combo-5x5-001", "chain-7x7-001"])
        for (id, title) in linked {
            #expect(PuzzleLibrary.bundled.puzzle(id: id)?.text.title == title)
        }
    }
}
