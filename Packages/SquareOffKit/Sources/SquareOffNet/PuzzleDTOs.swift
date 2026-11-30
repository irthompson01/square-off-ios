import Foundation
import SquareOffCore

// Puzzle routes (web `hero-client/src/services/puzzleAPI.ts`, server `routes/puzzles.py`).
// The puzzle object itself is `SquareOffCore.Puzzle`. Dates stay strings, as everywhere in this
// module: `puzzle_date` is a calendar day (`YYYY-MM-DD`), never a moment.

/// `GET /puzzles/catalog`: lesson tracks in order and one summary per lesson puzzle. It never
/// carries a solution, and nothing from the daily pool.
public struct PuzzleCatalog: Codable, Sendable, Equatable {
    public struct Track: Codable, Sendable, Equatable, Identifiable {
        public let trackID: String
        public let title: String
        public let description: String?
        public let puzzleIDs: [String]

        public var id: String { trackID }

        public init(trackID: String, title: String, description: String?, puzzleIDs: [String]) {
            self.trackID = trackID
            self.title = title
            self.description = description
            self.puzzleIDs = puzzleIDs
        }

        enum CodingKeys: String, CodingKey {
            case trackID = "track_id"
            case title, description
            case puzzleIDs = "puzzle_ids"
        }
    }

    public struct Summary: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let revision: Int
        public let trackID: String
        public let boardSize: Int
        public let goal: PuzzleGoal
        public let theme: String
        public let difficulty: Int
        public let title: String

        public init(id: String, revision: Int, trackID: String, boardSize: Int, goal: PuzzleGoal, theme: String,
                    difficulty: Int, title: String) {
            self.id = id
            self.revision = revision
            self.trackID = trackID
            self.boardSize = boardSize
            self.goal = goal
            self.theme = theme
            self.difficulty = difficulty
            self.title = title
        }

        enum CodingKeys: String, CodingKey {
            case id, revision
            case trackID = "track_id"
            case boardSize = "board_size"
            case goal, theme, difficulty, title
        }
    }

    public struct Daily: Codable, Sendable, Equatable {
        /// The date of Daily #1.
        public let epoch: String

        public init(epoch: String) { self.epoch = epoch }
    }

    /// Changes whenever any pack changes (the sum of the pack versions).
    public let contentVersion: Int
    public let tracks: [Track]
    public let puzzles: [Summary]
    /// Nil when the server has no daily schedule.
    public let daily: Daily?

    public init(contentVersion: Int, tracks: [Track], puzzles: [Summary], daily: Daily?) {
        self.contentVersion = contentVersion
        self.tracks = tracks
        self.puzzles = puzzles
        self.daily = daily
    }

    enum CodingKeys: String, CodingKey {
        case contentVersion = "content_version"
        case tracks, puzzles, daily
    }
}

public enum PuzzleContext: String, Codable, Sendable {
    case lesson
    /// The daily of the player's local today. Only these count toward the streak.
    case daily
    /// A past daily.
    case archive
}

/// The run of consecutive solved days ending today or yesterday.
public struct PuzzleStreak: Codable, Sendable, Equatable {
    public let current: Int
    public let best: Int
    public let lastSolvedDate: String?

    public init(current: Int, best: Int, lastSolvedDate: String?) {
        self.current = current
        self.best = best
        self.lastSolvedDate = lastSolvedDate
    }

    enum CodingKeys: String, CodingKey {
        case current, best
        case lastSolvedDate = "last_solved_date"
    }
}

/// What the client reports for one finished attempt. Answers are checked on the device.
public struct PuzzleAttemptRequest: Codable, Sendable, Equatable {
    public var puzzleID: String
    public var puzzleRevision: Int
    public var context: PuzzleContext
    /// The daily's date; nil for a lesson.
    public var puzzleDate: String?
    public var solved: Bool
    public var mistakes: Int
    public var hintsUsed: Int
    public var solutionShown: Bool
    public var durationMs: Int?
    /// `[row, col]` of the first cell tapped.
    public var firstMove: [Int]?
    public var clientTime: String?
    /// The player's local date, used to decide whether the streak in the answer is alive.
    public var clientDate: String?

    public init(puzzleID: String, puzzleRevision: Int, context: PuzzleContext, puzzleDate: String? = nil, solved: Bool,
                mistakes: Int, hintsUsed: Int, solutionShown: Bool, durationMs: Int? = nil, firstMove: [Int]? = nil,
                clientTime: String? = nil, clientDate: String? = nil) {
        self.puzzleID = puzzleID
        self.puzzleRevision = puzzleRevision
        self.context = context
        self.puzzleDate = puzzleDate
        self.solved = solved
        self.mistakes = mistakes
        self.hintsUsed = hintsUsed
        self.solutionShown = solutionShown
        self.durationMs = durationMs
        self.firstMove = firstMove
        self.clientTime = clientTime
        self.clientDate = clientDate
    }

    enum CodingKeys: String, CodingKey {
        case puzzleID = "puzzle_id"
        case puzzleRevision = "puzzle_revision"
        case context
        case puzzleDate = "puzzle_date"
        case solved, mistakes
        case hintsUsed = "hints_used"
        case solutionShown = "solution_shown"
        case durationMs = "duration_ms"
        case firstMove = "first_move"
        case clientTime = "client_time"
        case clientDate = "client_date"
    }
}

/// The stored attempt. `firstTry` is decided by the server; a daily sent outside its credit
/// window comes back with `context == "archive"`.
public struct PuzzleAttemptRecord: Codable, Sendable, Equatable {
    public let puzzleID: String
    public let puzzleRevision: Int
    public let context: String
    public let puzzleDate: String?
    public let solved: Bool
    public let firstTry: Bool
    public let mistakes: Int
    public let hintsUsed: Int
    public let solutionShown: Bool
    public let durationMs: Int?
    public let firstMove: [Int]?
    public let solvedAt: String?

    public init(puzzleID: String, puzzleRevision: Int, context: String, puzzleDate: String?, solved: Bool, firstTry: Bool,
                mistakes: Int, hintsUsed: Int, solutionShown: Bool, durationMs: Int?, firstMove: [Int]?, solvedAt: String?) {
        self.puzzleID = puzzleID
        self.puzzleRevision = puzzleRevision
        self.context = context
        self.puzzleDate = puzzleDate
        self.solved = solved
        self.firstTry = firstTry
        self.mistakes = mistakes
        self.hintsUsed = hintsUsed
        self.solutionShown = solutionShown
        self.durationMs = durationMs
        self.firstMove = firstMove
        self.solvedAt = solvedAt
    }

    enum CodingKeys: String, CodingKey {
        case puzzleID = "puzzle_id"
        case puzzleRevision = "puzzle_revision"
        case context
        case puzzleDate = "puzzle_date"
        case solved
        case firstTry = "first_try"
        case mistakes
        case hintsUsed = "hints_used"
        case solutionShown = "solution_shown"
        case durationMs = "duration_ms"
        case firstMove = "first_move"
        case solvedAt = "solved_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        puzzleID = try c.decode(String.self, forKey: .puzzleID)
        puzzleRevision = try c.decodeIfPresent(Int.self, forKey: .puzzleRevision) ?? 1
        context = try c.decodeIfPresent(String.self, forKey: .context) ?? PuzzleContext.lesson.rawValue
        puzzleDate = try c.decodeIfPresent(String.self, forKey: .puzzleDate)
        solved = try c.decode(Bool.self, forKey: .solved)
        firstTry = try c.decodeIfPresent(Bool.self, forKey: .firstTry) ?? false
        mistakes = try c.decodeIfPresent(Int.self, forKey: .mistakes) ?? 0
        hintsUsed = try c.decodeIfPresent(Int.self, forKey: .hintsUsed) ?? 0
        solutionShown = try c.decodeIfPresent(Bool.self, forKey: .solutionShown) ?? false
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
        firstMove = try c.decodeIfPresent([Int].self, forKey: .firstMove)
        solvedAt = try c.decodeIfPresent(String.self, forKey: .solvedAt)
    }
}

/// `POST /puzzles/attempts`.
public struct PuzzleAttemptResponse: Codable, Sendable, Equatable {
    public let attempt: PuzzleAttemptRecord
    public let streak: PuzzleStreak?

    public init(attempt: PuzzleAttemptRecord, streak: PuzzleStreak?) {
        self.attempt = attempt
        self.streak = streak
    }
}

/// `POST /puzzles/attempts/batch`: up to 100 queued attempts.
public struct PuzzleAttemptBatchRequest: Codable, Sendable, Equatable {
    public static let maxAttempts = 100

    public let attempts: [PuzzleAttemptRequest]
    public let clientDate: String?

    public init(attempts: [PuzzleAttemptRequest], clientDate: String?) {
        self.attempts = attempts
        self.clientDate = clientDate
    }

    enum CodingKeys: String, CodingKey {
        case attempts
        case clientDate = "client_date"
    }
}

/// One result per item, in request order. Each item succeeds or fails on its own.
public struct PuzzleAttemptBatchResponse: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable {
        public let puzzleID: String
        /// `"ok"` or `"error"`.
        public let status: String
        public let attempt: PuzzleAttemptRecord?
        /// The refusal code when `status == "error"` (`revision_mismatch`, `puzzle_not_found`, …).
        public let detail: String?

        public var isOK: Bool { status == "ok" }

        public init(puzzleID: String, status: String, attempt: PuzzleAttemptRecord? = nil, detail: String? = nil) {
            self.puzzleID = puzzleID
            self.status = status
            self.attempt = attempt
            self.detail = detail
        }

        enum CodingKeys: String, CodingKey {
            case puzzleID = "puzzle_id"
            case status, attempt, detail
        }
    }

    public let results: [Item]
    public let streak: PuzzleStreak?

    public init(results: [Item], streak: PuzzleStreak?) {
        self.results = results
        self.streak = streak
    }
}

/// `GET /puzzles/daily?date=`. Without a session the answer has no `attempt` and no `streak`.
public struct DailyPuzzleResponse: Codable, Sendable, Equatable {
    public let puzzleDate: String
    /// Daily #N, counted from the catalogue's epoch.
    public let number: Int
    public let puzzle: Puzzle
    /// Nil when the player has not tried that day (or has no session).
    public let attempt: PuzzleAttemptRecord?
    public let streak: PuzzleStreak?

    public init(puzzleDate: String, number: Int, puzzle: Puzzle, attempt: PuzzleAttemptRecord? = nil, streak: PuzzleStreak? = nil) {
        self.puzzleDate = puzzleDate
        self.number = number
        self.puzzle = puzzle
        self.attempt = attempt
        self.streak = streak
    }

    enum CodingKeys: String, CodingKey {
        case puzzleDate = "puzzle_date"
        case number, puzzle, attempt, streak
    }
}

/// `GET /puzzles/progress?date=`.
public struct PuzzleProgress: Codable, Sendable, Equatable {
    public struct Track: Codable, Sendable, Equatable {
        public let trackID: String
        public let solved: Int
        public let total: Int

        public init(trackID: String, solved: Int, total: Int) {
            self.trackID = trackID
            self.solved = solved
            self.total = total
        }

        enum CodingKeys: String, CodingKey {
            case trackID = "track_id"
            case solved, total
        }
    }

    /// Solved lesson puzzle ids.
    public let solved: [String]
    public let tracks: [Track]
    public let streak: PuzzleStreak
    /// The most recent 90 days the daily was solved in time.
    public let dailySolvedDates: [String]

    public init(solved: [String], tracks: [Track], streak: PuzzleStreak, dailySolvedDates: [String]) {
        self.solved = solved
        self.tracks = tracks
        self.streak = streak
        self.dailySolvedDates = dailySolvedDates
    }

    enum CodingKeys: String, CodingKey {
        case solved, tracks, streak
        case dailySolvedDates = "daily_solved_dates"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        solved = try c.decodeIfPresent([String].self, forKey: .solved) ?? []
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        streak = try c.decodeIfPresent(PuzzleStreak.self, forKey: .streak) ?? PuzzleStreak(current: 0, best: 0, lastSolvedDate: nil)
        dailySolvedDates = try c.decodeIfPresent([String].self, forKey: .dailySolvedDates) ?? []
    }
}

public extension APIError {
    /// Puzzle refusal codes (`detail`).
    static let puzzleNotFoundCode = "puzzle_not_found"
    static let dailyNotAvailableCode = "daily_not_available"
    static let revisionMismatchCode = "revision_mismatch"

    /// A refusal that will not change if the same request is sent again: any 4xx except a
    /// missing session (401), a timeout (408) and rate limiting (429).
    var isPermanentRefusal: Bool {
        guard case .http(let status, _) = self else { return false }
        return (400...499).contains(status) && ![401, 408, 429].contains(status)
    }
}
