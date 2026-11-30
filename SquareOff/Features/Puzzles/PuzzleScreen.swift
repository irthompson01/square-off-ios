import SquareOffCore
import SquareOffNet
import SwiftUI

/// The full-screen puzzle: loads the lesson or the daily a route names, shows it in
/// `PuzzlePlayerView`, records the attempt once, and offers the way on.
struct PuzzleScreen: View {
    @Environment(AppModel.self) private var app
    /// The puzzle on screen. "Next puzzle" changes it without closing the cover.
    @State private var route: PuzzleRoute
    @State private var phase: Phase = .loading

    init(route: PuzzleRoute) {
        _route = State(initialValue: route)
    }

    private enum Phase {
        case loading
        case lesson(PuzzleSession)
        case daily(PuzzleSession, DailyPuzzleResponse, PuzzleDay)
        /// The daily was already solved (on this device or another): no board, until asked.
        case dailySolved(DailyPuzzleResponse, PuzzleDay)
        case message(title: String, text: String)
    }

    private var puzzles: PuzzleCenter { app.puzzles }

    var body: some View {
        Group {
            switch phase {
            case .loading:
                PuzzleNotice(title: loadingTitle, text: nil, isLoading: true, onClose: close)
            case .lesson(let session):
                lessonPlayer(session)
            case .daily(let session, let daily, let day):
                dailyPlayer(session, daily: daily, day: day)
            case .dailySolved(let daily, let day):
                DailySolvedView(daily: daily, day: day, isToday: day == puzzles.today, result: puzzles.saved.dailyResults[day.description],
                                streak: puzzles.currentStreak, onReplay: { replay(daily, day: day) }, onMore: morePuzzles, onClose: close)
            case .message(let title, let text):
                PuzzleNotice(title: title, text: text, isLoading: false, onClose: close)
            }
        }
        .appBackground()
        .task(id: route) { await load() }
    }

    private var loadingTitle: String {
        if case .daily = route { return "Loading the daily puzzle" }
        return "Loading puzzle"
    }

    // MARK: Loading

    private func load() async {
        phase = .loading
        switch route {
        case .lesson(let id):
            do {
                let puzzle = try await puzzles.puzzle(id: id)
                guard let session = try? PuzzleSession(puzzle: puzzle) else {
                    phase = .message(title: "Puzzle not supported", text: "This puzzle needs a newer version of the app. Update Square Off to play it.")
                    return
                }
                session.onFinished = { outcome in
                    Task { await puzzles.record(outcome, puzzle: puzzle, context: .lesson) }
                }
                #if DEBUG
                Self.applyDemoState(to: session)
                #endif
                phase = .lesson(session)
            } catch let error as APIError where error.status == 404 {
                phase = .message(title: "Puzzle not found", text: "It may have been renamed or removed.")
            } catch {
                phase = .message(title: "Could not load the puzzle", text: "Check your connection and try again.")
            }
        case .daily(let requested):
            let day = requested ?? puzzles.today
            switch await puzzles.daily(date: day) {
            case .notAvailable:
                phase = .message(title: "No puzzle today", text: "There is no daily puzzle for this date.")
            case .failed(let text):
                phase = .message(title: "Could not load the puzzle", text: text)
            case .ready(let daily, _):
                if puzzles.isDailySolved(on: day.description) || daily.attempt?.solved == true {
                    phase = .dailySolved(daily, day)
                } else {
                    startDaily(daily, day: day, records: true)
                }
            }
        }
    }

    private func startDaily(_ daily: DailyPuzzleResponse, day: PuzzleDay, records: Bool) {
        guard let session = try? PuzzleSession(puzzle: daily.puzzle) else {
            phase = .message(title: "Puzzle not supported", text: "Today's puzzle needs a newer version of the app. Update Square Off to play it.")
            return
        }
        if records {
            let isToday = day == puzzles.today
            session.onFinished = { outcome in
                Task {
                    await puzzles.record(outcome, puzzle: daily.puzzle, context: isToday ? .daily : .archive, date: day, number: daily.number)
                    app.reminders.replan(solvedToday: puzzles.isDailySolvedToday)
                }
            }
        }
        #if DEBUG
        if records { Self.applyDemoState(to: session) }
        #endif
        phase = .daily(session, daily, day)
    }

    /// "Play it again" on a solved daily: the board without recording anything.
    private func replay(_ daily: DailyPuzzleResponse, day: PuzzleDay) {
        startDaily(daily, day: day, records: false)
    }

    // MARK: Players

    private func lessonPlayer(_ session: PuzzleSession) -> some View {
        let place = puzzles.place(of: session.puzzle.id)
        let heading = PuzzleHeading(
            title: session.puzzle.text.title,
            eyebrow: place.map { "\($0.track.title) · \($0.index + 1) of \($0.track.puzzles.count)" } ?? "Puzzle",
            backLabel: place.map { "Back to \($0.track.title)" } ?? "All puzzles"
        )
        return PuzzlePlayerView(session: session, heading: heading, onBack: close) {
            EmptyView()
        } finished: {
            if let place {
                Button("Back to the track") { showTrack(place.track.id) }
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
            } else {
                Button("All puzzles", action: morePuzzles)
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
            }
            if let next = puzzles.nextPuzzleID(after: session.puzzle.id) {
                Button { route = .lesson(id: next) } label: {
                    HStack(spacing: 5) {
                        Text("Next puzzle")
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
        }
        .id(session.id)
    }

    private func dailyPlayer(_ session: PuzzleSession, daily: DailyPuzzleResponse, day: PuzzleDay) -> some View {
        let isToday = day == puzzles.today
        let heading = PuzzleHeading(
            title: "Daily #\(daily.number)",
            eyebrow: (isToday ? "Daily puzzle" : "Daily puzzle archive") + " · " + DailyCopy.longDate(day),
            backLabel: "All puzzles"
        )
        return PuzzlePlayerView(session: session, heading: heading, onBack: close) {
            StreakBadge(days: puzzles.currentStreak)
        } finished: {
            Button("More puzzles", action: morePuzzles)
                .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
            if isToday, session.run.outcome?.solved == true {
                ShareLink(item: DailyCopy.shareText(number: daily.number, mistakes: session.run.mistakes, streak: puzzles.currentStreak)) {
                    Label("Share result", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
        }
        .id(session.id)
    }

    #if DEBUG
    /// `-demoPuzzleState hint|wrong|refuted|solution|solved`: the puzzle in that state at once,
    /// for screenshots; nothing is recorded. `play` is different: it plays the solution the way
    /// a player would, with the real pauses, and the attempt is recorded.
    private static func applyDemoState(to session: PuzzleSession) {
        guard let state = UserDefaults.standard.string(forKey: "demoPuzzleState") else { return }
        session.playsSounds = false
        let accept = session.puzzle.solution[0].accept
        let wrong = session.run.game.board.emptyCells.last { !accept.contains($0) }
        switch state {
        case "play":
            Task {
                for step in session.puzzle.solution {
                    try? await Task.sleep(for: .seconds(1))
                    session.tap(step.accept[0])
                    while session.isScripting { try? await Task.sleep(for: .milliseconds(100)) }
                }
            }
        case "hint": session.hint()
        case "solution": session.reveal()
        case "wrong":
            if let wrong { session.tap(wrong) }
        case "refuted":
            if let wrong { session.tap(wrong) }
            session.finishScript()
        case "solved":
            session.onFinished = nil
            for step in session.puzzle.solution {
                session.tap(step.accept[0])
                session.finishScript()
            }
        default: break
        }
    }
    #endif

    // MARK: Leaving

    private func close() {
        app.closePuzzle()
    }

    private func morePuzzles() {
        app.closePuzzle()
        app.showLearn(nil)
    }

    private func showTrack(_ id: String) {
        app.closePuzzle()
        app.showLearn(.track(id))
    }
}

/// Words and dates for the daily that the screens share.
enum DailyCopy {
    /// Where a shared result points.
    static let shareURL = "https://square-off.com/puzzles/daily"

    static func shareText(number: Int, mistakes: Int, streak: Int) -> String {
        PuzzleCopy.shareText(number: number, mistakes: mistakes, streak: streak, url: shareURL)
    }

    /// "Monday, November 30".
    static func longDate(_ day: PuzzleDay) -> String {
        guard let date = day.date() else { return day.description }
        return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    static func tries(_ mistakes: Int) -> String {
        mistakes == 0 ? "Solved first try." : "Solved in \(mistakes + 1) tries."
    }
}

/// Loading and dead-end states of the puzzle cover: a title, a line of text and the way out.
private struct PuzzleNotice: View {
    let title: String
    let text: String?
    let isLoading: Bool
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BackButton(title: "Back", accessibilityLabel: "All puzzles", action: onClose)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            Spacer()
            VStack(spacing: 14) {
                if isLoading {
                    ProgressView().controlSize(.large).tint(Theme.foregroundSecondary)
                    Text(title).font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                } else {
                    EmptyState(symbol: "puzzlepiece", title: title, text: text ?? "") {
                        Button("All puzzles", action: onClose)
                            .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 480)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// The daily after it has been solved: the result, and what to do next. No board until asked.
private struct DailySolvedView: View {
    let daily: DailyPuzzleResponse
    let day: PuzzleDay
    let isToday: Bool
    let result: PuzzleCenter.DailyResult?
    let streak: Int
    let onReplay: () -> Void
    let onMore: () -> Void
    let onClose: () -> Void

    private var mistakes: Int { daily.attempt?.mistakes ?? result?.mistakes ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BackButton(title: "Back", accessibilityLabel: "All puzzles", action: onClose)
                Spacer()
                StreakBadge(days: streak)
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            Spacer()
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(isToday ? "Daily puzzle" : "Daily puzzle archive")
                    Text("Daily #\(daily.number)")
                        .font(Theme.display(28, relativeTo: .title))
                        .foregroundStyle(Theme.foreground)
                        .accessibilityAddTraits(.isHeader)
                    Text(DailyCopy.longDate(day)).font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                }
                AlertBox(.success,
                         title: isToday ? "You solved today's puzzle" : "You solved this puzzle",
                         message: DailyCopy.tries(mistakes) + (isToday ? " A new puzzle arrives tomorrow." : ""))
                VStack(spacing: 8) {
                    if isToday {
                        ShareLink(item: DailyCopy.shareText(number: daily.number, mistakes: mistakes, streak: streak)) {
                            Label("Share result", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                    Button("Play it again", action: onReplay).buttonStyle(SecondaryButtonStyle())
                    Button("More puzzles", action: onMore).buttonStyle(TertiaryButtonStyle())
                }
            }
            .padding(20)
            .frame(maxWidth: 480)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
