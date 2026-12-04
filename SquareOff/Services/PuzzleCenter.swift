import Foundation
import Observation
import SquareOffCore
import SquareOffNet

/// Everything the puzzle screens need that outlives one puzzle: the lesson tracks, the player's
/// progress and streak, the daily puzzle, and the queue of attempts still to reach the server.
///
/// Lessons come from the packs bundled with the app, so they work offline. When the server's
/// catalogue lists a puzzle the bundle lacks (or at another revision), that one puzzle is fetched
/// and kept. Answers are checked on the device; the server only stores what is reported here.
@Observable
final class PuzzleCenter {
    /// One lesson track as the lists show it.
    struct Track: Identifiable, Equatable {
        let id: String
        let title: String
        let description: String?
        let puzzles: [Entry]
    }

    /// One row in a track. Enough to draw the list without the puzzle itself.
    struct Entry: Identifiable, Equatable {
        let id: String
        let revision: Int
        let title: String
        let theme: String
        let boardSize: Int
        let difficulty: Int
        let goal: PuzzleGoal
    }

    /// How today's (or a past day's) daily went on this device.
    struct DailyResult: Codable, Equatable {
        var number: Int
        var mistakes: Int
        var solved: Bool
        var solutionShown: Bool
    }

    enum DailyLoad: Equatable {
        /// `stale` means it came from the device's cache because the server could not be reached.
        case ready(DailyPuzzleResponse, stale: Bool)
        /// The server has no daily for that date.
        case notAvailable
        case failed(String)
    }

    /// What is kept between launches, per backend. Everything here can be rebuilt from the
    /// server except the queue.
    struct Saved: Codable, Equatable {
        static let currentVersion = 1

        var version = Saved.currentVersion
        var queue: [PuzzleAttemptRequest] = []
        /// Lesson puzzles solved on this device or reported solved by the server.
        var solved: Set<String> = []
        var dailyResults: [String: DailyResult] = [:]
        var dailySolvedDates: Set<String> = []
        var streak: PuzzleStreak?
        var dailies: [String: DailyPuzzleResponse] = [:]
        var catalog: PuzzleCatalog?
        /// Puzzles fetched because the bundle lacks them or has another revision.
        var overrides: [String: Puzzle] = [:]
    }

    static let maxQueue = 100
    static let cachedDailies = 7
    /// Changed puzzles fetched per refresh, so a big content update cannot flood the server.
    static let maxFetchesPerRefresh = 20

    private(set) var saved = Saved()
    private(set) var isRefreshing = false
    /// False until the first refresh has finished (the lists show bundled content meanwhile).
    private(set) var hasRefreshed = false

    private let library: PuzzleLibrary
    private let api: () -> any SquareOffAPI
    /// Makes sure a user or guest session exists; attempts cannot be stored without one.
    private let ensureSession: () async throws -> Void
    /// True when a session already exists. Reading progress never mints a guest on its own.
    private let hasSession: () -> Bool
    private let storageID: () -> String
    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: () -> Calendar
    private var isFlushing = false
    private var loadedKey = ""

    init(library: PuzzleLibrary = .bundled,
         api: @escaping () -> any SquareOffAPI,
         ensureSession: @escaping () async throws -> Void,
         hasSession: @escaping () -> Bool,
         storageID: @escaping () -> String,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init,
         calendar: @escaping () -> Calendar = { .current }) {
        self.library = library
        self.api = api
        self.ensureSession = ensureSession
        self.hasSession = hasSession
        self.storageID = storageID
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        reload()
    }

    // MARK: Storage

    private var storageKey: String { "puzzles.\(storageID())" }

    /// Loads the state kept for the current backend (called again when the backend is switched).
    func reload() {
        loadedKey = storageKey
        if let data = defaults.data(forKey: loadedKey),
           let stored = try? JSONDecoder().decode(Saved.self, from: data),
           stored.version == Saved.currentVersion {
            saved = stored
        } else {
            saved = Saved()
        }
        hasRefreshed = false
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: loadedKey)
    }

    /// The signed-in account changed. Signing in keeps what the guest did (the server moves the
    /// guest's attempts to the account); signing out or switching accounts starts clean.
    func accountChanged(from old: String?, to new: String?) {
        if old != nil, old != new {
            saved.solved = []
            saved.dailyResults = [:]
            saved.dailySolvedDates = []
            saved.streak = nil
            saved.dailies = saved.dailies.mapValues {
                DailyPuzzleResponse(puzzleDate: $0.puzzleDate, number: $0.number, puzzle: $0.puzzle)
            }
            persist()
        }
        Task { await refresh() }
    }

    // MARK: Content

    /// The player's local calendar day: the daily's date, and "today" for the streak.
    var today: PuzzleDay { PuzzleDay(now(), calendar: calendar()) }

    /// Lesson tracks in display order: the server's catalogue once it has been fetched, else the
    /// bundled packs.
    var tracks: [Track] {
        if let catalog = saved.catalog {
            let summaries = Dictionary(catalog.puzzles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return catalog.tracks.map { track in
                Track(id: track.trackID, title: track.title, description: track.description,
                      puzzles: track.puzzleIDs.compactMap { id in
                          summaries[id].map {
                              Entry(id: $0.id, revision: $0.revision, title: $0.title, theme: $0.theme,
                                    boardSize: $0.boardSize, difficulty: $0.difficulty, goal: $0.goal)
                          }
                      })
            }
        }
        return library.tracks.map { pack in
            Track(id: pack.packID, title: pack.title, description: pack.description,
                  puzzles: pack.puzzles.map {
                      Entry(id: $0.id, revision: $0.revision, title: $0.text.title, theme: $0.theme,
                            boardSize: $0.boardSize, difficulty: $0.difficulty, goal: $0.goal)
                  })
        }
    }

    func track(id: String) -> Track? { tracks.first { $0.id == id } }

    /// The first track that lists the puzzle, with the puzzle's place in it.
    func place(of puzzleID: String) -> (track: Track, index: Int)? {
        for track in tracks {
            if let index = track.puzzles.firstIndex(where: { $0.id == puzzleID }) { return (track, index) }
        }
        return nil
    }

    func nextPuzzleID(after puzzleID: String) -> String? {
        guard let (track, index) = place(of: puzzleID), track.puzzles.indices.contains(index + 1) else { return nil }
        return track.puzzles[index + 1].id
    }

    /// The copy on the device: a fetched one wins over the bundle.
    func localPuzzle(id: String) -> Puzzle? {
        saved.overrides[id] ?? library.puzzle(id: id)
    }

    /// The puzzle to play. Uses the device's copy when it is the revision the catalogue lists (or
    /// nothing is known about revisions); otherwise fetches it, falling back to the device's copy
    /// when the server cannot be reached.
    func puzzle(id: String) async throws -> Puzzle {
        let local = localPuzzle(id: id)
        let wanted = saved.catalog?.puzzles.first { $0.id == id }?.revision
        if let local, wanted == nil || wanted == local.revision { return local }
        do {
            let fetched = try await api().puzzle(id: id)
            saved.overrides[id] = fetched
            persist()
            return fetched
        } catch {
            if let local { return local }
            throw error
        }
    }

    // MARK: Progress

    func isSolved(_ puzzleID: String) -> Bool { saved.solved.contains(puzzleID) }

    func solvedCount(in track: Track) -> Int { track.puzzles.filter { saved.solved.contains($0.id) }.count }

    /// True once the server has said it runs a daily puzzle. Until then the daily card stays
    /// hidden (a server without puzzles, or a first launch offline).
    var hasDaily: Bool { saved.catalog?.daily != nil }

    var isDailySolvedToday: Bool { isDailySolved(on: today.description) }

    func isDailySolved(on date: String) -> Bool {
        saved.dailySolvedDates.contains(date) || saved.dailyResults[date]?.solved == true
    }

    /// The streak as of today: a run that ended before yesterday is over, whatever was cached.
    var currentStreak: Int {
        guard let streak = saved.streak, let last = streak.lastSolvedDate.flatMap(PuzzleDay.init) else { return 0 }
        return last.days(to: today) <= 1 ? streak.current : 0
    }

    // MARK: Refresh

    /// Sends what is queued, then brings the catalogue and the progress up to date. Safe to call
    /// often; every failure leaves what is on the device in place.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            hasRefreshed = true
        }
        await flush()
        if let catalog = try? await api().puzzleCatalog() {
            await adopt(catalog)
        }
        guard hasSession() else { return }
        if let progress = try? await api().puzzleProgress(date: today.description) {
            // What is still queued is solved here even if the server has not heard yet.
            let queued = saved.queue.filter { $0.context == .lesson && $0.solved }.map(\.puzzleID)
            saved.solved = Set(progress.solved).union(queued)
            saved.dailySolvedDates = Set(progress.dailySolvedDates)
                .union(saved.queue.filter { $0.context == .daily && $0.solved }.compactMap(\.puzzleDate))
            saved.streak = progress.streak
            persist()
        }
    }

    private func adopt(_ catalog: PuzzleCatalog) async {
        saved.catalog = catalog
        let listed = Dictionary(catalog.puzzles.map { ($0.id, $0.revision) }, uniquingKeysWith: { first, _ in first })
        // Drop fetched copies the server no longer lists, or that the bundle now matches.
        saved.overrides = saved.overrides.filter { id, puzzle in
            listed[id] == puzzle.revision && library.puzzle(id: id)?.revision != puzzle.revision
        }
        persist()
        let changed = catalog.puzzles.filter { localPuzzle(id: $0.id)?.revision != $0.revision }
        for summary in changed.prefix(Self.maxFetchesPerRefresh) {
            guard let fetched = try? await api().puzzle(id: summary.id) else { break }
            saved.overrides[summary.id] = fetched
        }
        persist()
    }

    // MARK: Daily

    /// The daily for a date, with the player's attempt when there is a session. Falls back to
    /// the copy cached on the device when the server cannot be reached.
    func daily(date: PuzzleDay) async -> DailyLoad {
        let key = date.description
        // A session first, so the answer says whether this player already solved it.
        try? await ensureSession()
        do {
            let response = try await api().dailyPuzzle(date: key)
            saved.dailies[key] = response
            for old in saved.dailies.keys.sorted().dropLast(Self.cachedDailies) { saved.dailies[old] = nil }
            if let streak = response.streak { saved.streak = streak }
            if let attempt = response.attempt, attempt.solved {
                saved.dailyResults[key] = DailyResult(number: response.number, mistakes: attempt.mistakes,
                                                      solved: true, solutionShown: attempt.solutionShown)
                if attempt.context == PuzzleContext.daily.rawValue { saved.dailySolvedDates.insert(key) }
            }
            persist()
            return .ready(response, stale: false)
        } catch let error as APIError where error.detail == APIError.dailyNotAvailableCode {
            return .notAvailable
        } catch {
            if let cached = saved.dailies[key] { return .ready(cached, stale: true) }
            return .failed((error as? APIError)?.friendlyDetail ?? "Check your connection and try again.")
        }
    }

    // MARK: Attempts

    /// Records a finished attempt: on the device at once, then on the server, or in the queue
    /// when the server cannot be reached. Returns the streak after it.
    @discardableResult
    func record(_ outcome: PuzzleOutcome, puzzle: Puzzle, context: PuzzleContext, date: PuzzleDay? = nil,
                number: Int? = nil) async -> PuzzleStreak? {
        let request = PuzzleAttemptRequest(
            puzzleID: puzzle.id,
            puzzleRevision: puzzle.revision,
            context: context,
            puzzleDate: context == .lesson ? nil : date?.description,
            solved: outcome.solved,
            mistakes: outcome.mistakes,
            hintsUsed: outcome.hintsUsed,
            solutionShown: outcome.solutionShown,
            durationMs: min(outcome.durationMs, 86_400_000),
            firstMove: outcome.firstMove.map { [$0.row, $0.col] },
            clientTime: Self.timestamp(now()),
            clientDate: today.description
        )
        noteLocally(request, number: number)

        do {
            try await ensureSession()
            let response = try await api().recordPuzzleAttempt(request)
            if let streak = response.streak { saved.streak = streak }
            // The server decides whether a daily earned its day (a late one comes back as archive).
            if context == .daily, let day = request.puzzleDate, response.attempt.context != PuzzleContext.daily.rawValue {
                saved.dailySolvedDates.remove(day)
            }
            persist()
        } catch {
            if !Self.isFinal(error) { enqueue(request) }
        }
        return saved.streak
    }

    /// What the device can say on its own, before (or without) the server's answer.
    private func noteLocally(_ request: PuzzleAttemptRequest, number: Int?) {
        switch request.context {
        case .lesson:
            if request.solved { saved.solved.insert(request.puzzleID) }
        case .daily, .archive:
            guard let day = request.puzzleDate else { break }
            if saved.dailyResults[day]?.solved != true {
                saved.dailyResults[day] = DailyResult(number: number ?? 0, mistakes: request.mistakes,
                                                      solved: request.solved, solutionShown: request.solutionShown)
            }
            guard request.context == .daily, request.solved, !saved.dailySolvedDates.contains(day) else { break }
            saved.dailySolvedDates.insert(day)
            // The streak the server will most likely report, so the badge moves at once.
            let last = saved.streak?.lastSolvedDate.flatMap(PuzzleDay.init)
            let run = last.map { $0.days(to: today) } == 1 ? (saved.streak?.current ?? 0) + 1 : 1
            saved.streak = PuzzleStreak(current: run, best: max(saved.streak?.best ?? 0, run), lastSolvedDate: day)
        }
        persist()
    }

    private func enqueue(_ request: PuzzleAttemptRequest) {
        saved.queue.append(request)
        if saved.queue.count > Self.maxQueue { saved.queue.removeFirst(saved.queue.count - Self.maxQueue) }
        persist()
    }

    var queuedCount: Int { saved.queue.count }

    /// Sends the queue in one batch. Each item is answered on its own: stored and refused items
    /// leave the queue, anything unanswered stays for next time.
    func flush() async {
        guard !saved.queue.isEmpty, !isFlushing else { return }
        isFlushing = true
        defer { isFlushing = false }

        let batch = Array(saved.queue.prefix(PuzzleAttemptBatchRequest.maxAttempts))
        do {
            try await ensureSession()
            let response = try await api().recordPuzzleAttempts(PuzzleAttemptBatchRequest(attempts: batch, clientDate: today.description))
            // Results come back in request order; an item refused with a code will never be
            // accepted, so it goes too.
            removeFromQueue(Array(batch.prefix(response.results.count)))
            if let streak = response.streak { saved.streak = streak }
            persist()
        } catch let error as APIError where error.status == 422 {
            // One malformed item fails the whole request: send them one at a time instead.
            for request in batch {
                do {
                    _ = try await api().recordPuzzleAttempt(request)
                    removeFromQueue([request])
                } catch {
                    if Self.isFinal(error) { removeFromQueue([request]) } else { break }
                }
            }
            persist()
        } catch {
            // Offline, signed out, rate limited or a server fault: keep everything.
        }
    }

    private func removeFromQueue(_ sent: [PuzzleAttemptRequest]) {
        for request in sent {
            if let index = saved.queue.firstIndex(of: request) { saved.queue.remove(at: index) }
        }
    }

    /// True when sending the same attempt again cannot succeed. A plain 404 or 405 is not final:
    /// that is a server without the puzzle routes, not a refusal of this attempt.
    static func isFinal(_ error: Error) -> Bool {
        guard let error = error as? APIError, error.isPermanentRefusal else { return false }
        if error.status == 405 { return false }
        if error.status == 404 { return error.detail == APIError.puzzleNotFoundCode }
        return true
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
