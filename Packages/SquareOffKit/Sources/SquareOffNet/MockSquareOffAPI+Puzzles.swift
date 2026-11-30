import Foundation
import SquareOffCore

/// The puzzle routes, simulated: the catalogue and puzzles come from the bundled lesson packs,
/// the daily is one of them picked by date, and attempts live in memory with the server's
/// upsert, first-try and streak rules.
public extension MockSquareOffAPI {
    /// The date of Daily #1 in the mock.
    static let dailyEpoch = "2026-11-27"

    func puzzleCatalog() async throws -> PuzzleCatalog {
        try await pause()
        let library = PuzzleLibrary.bundled
        return PuzzleCatalog(
            contentVersion: library.tracks.reduce(0) { $0 + $1.contentVersion },
            tracks: library.tracks.map {
                .init(trackID: $0.packID, title: $0.title, description: $0.description, puzzleIDs: $0.puzzles.map(\.id))
            },
            puzzles: library.tracks.flatMap { track in
                track.puzzles.map {
                    .init(id: $0.id, revision: $0.revision, trackID: track.packID, boardSize: $0.boardSize, goal: $0.goal,
                          theme: $0.theme, difficulty: $0.difficulty, title: $0.text.title)
                }
            },
            daily: .init(epoch: Self.dailyEpoch)
        )
    }

    func puzzle(id: String) async throws -> Puzzle {
        try await pause()
        guard let puzzle = PuzzleLibrary.bundled.puzzle(id: id) else {
            throw APIError.http(status: 404, body: #"{"detail":"puzzle_not_found"}"#)
        }
        return puzzle
    }

    func dailyPuzzle(date: String) async throws -> DailyPuzzleResponse {
        try await pause()
        guard let day = PuzzleDay(date) else {
            throw APIError.http(status: 400, body: #"{"detail":"invalid_date"}"#)
        }
        guard let (number, puzzle) = Self.daily(on: day) else {
            throw APIError.http(status: 404, body: #"{"detail":"daily_not_available"}"#)
        }
        // Optional session: a caller without one gets the puzzle alone.
        guard let player = try? currentPlayer() else {
            return DailyPuzzleResponse(puzzleDate: date, number: number, puzzle: puzzle)
        }
        return DailyPuzzleResponse(puzzleDate: date, number: number, puzzle: puzzle,
                                   attempt: puzzleAttempts[player.id]?["daily:\(date)"],
                                   streak: streak(of: player.id, today: day))
    }

    func recordPuzzleAttempt(_ request: PuzzleAttemptRequest) async throws -> PuzzleAttemptResponse {
        try await pause()
        let player = try await playerSession()
        let attempt = try store(request, for: player.id)
        return PuzzleAttemptResponse(attempt: attempt, streak: streak(of: player.id, today: Self.today(request.clientDate)))
    }

    func recordPuzzleAttempts(_ request: PuzzleAttemptBatchRequest) async throws -> PuzzleAttemptBatchResponse {
        try await pause()
        let player = try await playerSession()
        guard (1...PuzzleAttemptBatchRequest.maxAttempts).contains(request.attempts.count) else {
            throw APIError.http(status: 422, body: #"{"detail":[{"msg":"attempts: 1 to 100 items"}]}"#)
        }
        let results = request.attempts.map { item -> PuzzleAttemptBatchResponse.Item in
            do {
                return .init(puzzleID: item.puzzleID, status: "ok", attempt: try store(item, for: player.id))
            } catch {
                return .init(puzzleID: item.puzzleID, status: "error", detail: (error as? APIError)?.detail ?? "invalid_attempt")
            }
        }
        return PuzzleAttemptBatchResponse(results: results, streak: streak(of: player.id, today: Self.today(request.clientDate)))
    }

    func puzzleProgress(date: String) async throws -> PuzzleProgress {
        try await pause()
        let player = try await playerSession()
        let mine = puzzleAttempts[player.id] ?? [:]
        let solved = Set(mine.values.filter { $0.context == PuzzleContext.lesson.rawValue && $0.solved }.map(\.puzzleID))
        let library = PuzzleLibrary.bundled
        return PuzzleProgress(
            solved: library.puzzles.map(\.id).filter(solved.contains),
            tracks: library.tracks.map { track in
                .init(trackID: track.packID, solved: track.puzzles.filter { solved.contains($0.id) }.count, total: track.puzzles.count)
            },
            streak: streak(of: player.id, today: Self.today(date)),
            dailySolvedDates: solvedDailyDates(of: player.id).sorted(by: >).prefix(90).map(\.description)
        )
    }

    // MARK: Internals

    /// The daily for a day: Daily #N and its puzzle, nil before the epoch or more than a day ahead.
    internal static func daily(on day: PuzzleDay, now: Date = Date()) -> (number: Int, puzzle: Puzzle)? {
        guard let epoch = PuzzleDay(dailyEpoch) else { return nil }
        let offset = epoch.days(to: day)
        let puzzles = PuzzleLibrary.bundled.puzzles
        guard offset >= 0, !puzzles.isEmpty, PuzzleDay.utc(now).days(to: day) <= 1 else { return nil }
        // A stride through the lesson packs, so consecutive days differ in theme and size.
        return (offset + 1, puzzles[(offset * 7) % puzzles.count])
    }

    private static func today(_ clientDate: String?) -> PuzzleDay {
        clientDate.flatMap(PuzzleDay.init) ?? PuzzleDay.utc(Date())
    }

    /// The server's upsert: once per puzzle (once per date for a daily); a solved attempt is never
    /// overwritten; a later solve keeps the earlier mistakes; `first_try` belongs to the first
    /// recorded attempt.
    private func store(_ request: PuzzleAttemptRequest, for playerID: String) throws -> PuzzleAttemptRecord {
        let key: String
        switch request.context {
        case .lesson:
            guard let puzzle = PuzzleLibrary.bundled.puzzle(id: request.puzzleID) else {
                throw APIError.http(status: 404, body: #"{"detail":"puzzle_not_found"}"#)
            }
            guard request.puzzleDate == nil else {
                throw APIError.http(status: 422, body: #"{"detail":"invalid_attempt"}"#)
            }
            guard puzzle.revision == request.puzzleRevision else {
                throw APIError.http(status: 409, body: #"{"detail":"revision_mismatch"}"#)
            }
            key = "lesson:\(request.puzzleID)"
        case .daily, .archive:
            guard let date = request.puzzleDate, let day = PuzzleDay(date), let daily = Self.daily(on: day) else {
                throw APIError.http(status: 422, body: #"{"detail":"date_out_of_window"}"#)
            }
            guard daily.puzzle.id == request.puzzleID else {
                throw APIError.http(status: 422, body: #"{"detail":"daily_mismatch"}"#)
            }
            guard daily.puzzle.revision == request.puzzleRevision else {
                throw APIError.http(status: 409, body: #"{"detail":"revision_mismatch"}"#)
            }
            key = "daily:\(date)"
        }

        let existing = puzzleAttempts[playerID]?[key]
        if let existing, existing.solved { return existing }
        let record = PuzzleAttemptRecord(
            puzzleID: request.puzzleID,
            puzzleRevision: request.puzzleRevision,
            context: request.context.rawValue,
            puzzleDate: request.puzzleDate,
            solved: request.solved,
            firstTry: existing == nil && request.solved && request.mistakes == 0 && !request.solutionShown,
            mistakes: max(request.mistakes, existing?.mistakes ?? 0),
            hintsUsed: max(request.hintsUsed, existing?.hintsUsed ?? 0),
            solutionShown: request.solutionShown || (existing?.solutionShown ?? false),
            durationMs: request.durationMs,
            firstMove: existing?.firstMove ?? request.firstMove,
            solvedAt: request.solved ? Self.timestamp(Date()) : nil
        )
        puzzleAttempts[playerID, default: [:]][key] = record
        return record
    }

    private func solvedDailyDates(of playerID: String) -> [PuzzleDay] {
        (puzzleAttempts[playerID] ?? [:]).values
            .filter { $0.context == PuzzleContext.daily.rawValue && $0.solved }
            .compactMap { $0.puzzleDate.flatMap(PuzzleDay.init) }
    }

    /// The run of consecutive solved days ending today or yesterday.
    private func streak(of playerID: String, today: PuzzleDay) -> PuzzleStreak {
        let days = Set(solvedDailyDates(of: playerID))
        guard let last = days.max() else { return PuzzleStreak(current: 0, best: 0, lastSolvedDate: nil) }
        var best = 0
        for day in days where !days.contains(day.adding(-1)) {
            var length = 1
            while days.contains(day.adding(length)) { length += 1 }
            best = max(best, length)
        }
        var current = 0
        if last.days(to: today) <= 1 {
            var day = last
            while days.contains(day) {
                current += 1
                day = day.adding(-1)
            }
        }
        return PuzzleStreak(current: current, best: best, lastSolvedDate: last.description)
    }

    /// A guest's attempts move to the account, except where the account already has that puzzle
    /// or that day.
    internal func claimPuzzleAttempts(from guestID: String, to userID: String) {
        guard let moved = puzzleAttempts.removeValue(forKey: guestID) else { return }
        puzzleAttempts[userID, default: [:]].merge(moved) { mine, _ in mine }
    }
}
