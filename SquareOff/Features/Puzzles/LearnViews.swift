import SquareOffCore
import SwiftUI

/// The Learn tab: today's puzzle, the lesson tracks and the rulebook.
struct LearnHomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeading(title: "Learn", description: "Short positions that teach one idea at a time. You are always Blue, and it is always your move.")
                if app.puzzles.hasDaily {
                    DailyCard()
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Lessons")
                    ForEach(app.puzzles.tracks) { track in
                        TrackCard(track: track)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Rules")
                    Button { app.showLearn(.rules) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "book")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Theme.link)
                                .frame(width: 40, height: 40)
                                .background(Theme.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("How to play").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.foreground)
                                Text("Rules, scoring, multipliers and strategies, with live examples.")
                                    .font(.caption).foregroundStyle(Theme.foregroundSecondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        }
                        .padding(14)
                        .card()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxWidth: 672)
            .frame(maxWidth: .infinity)
        }
        .appBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await app.puzzles.refresh()
        }
    }
}

/// One lesson track: its name, how far the player is, and the way in.
struct TrackCard: View {
    @Environment(AppModel.self) private var app
    let track: PuzzleCenter.Track

    var body: some View {
        let done = app.puzzles.solvedCount(in: track)
        let total = track.puzzles.count
        Button { app.showLearn(.track(track.id)) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(track.title).font(Theme.display(17, relativeTo: .headline)).foregroundStyle(Theme.foreground)
                    Spacer(minLength: 8)
                    Text("\(done)/\(total)").font(Theme.display(14, relativeTo: .subheadline)).monospacedDigit().foregroundStyle(Theme.foregroundSecondary)
                }
                if let description = track.description {
                    Text(description).font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .tint(done == total ? Theme.success : Theme.accent)
                HStack(spacing: 5) {
                    Text(done == 0 ? "Start" : done == total ? "Review" : "Continue")
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                }
                .font(Theme.display(14, relativeTo: .subheadline))
                .foregroundStyle(Theme.link)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("\(done) of \(total) solved")
    }
}

/// The puzzles of one track, in order. Nothing is locked.
struct PuzzleTrackView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let trackID: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BackButton(title: "Learn") { dismiss() }
                if let track = app.puzzles.track(id: trackID) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("Lessons")
                        PageHeading(title: track.title, description: track.description)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(track.puzzles.enumerated()), id: \.element.id) { index, entry in
                            PuzzleRow(number: index + 1, entry: entry, isSolved: app.puzzles.isSolved(entry.id)) {
                                app.openPuzzle(.lesson(id: entry.id))
                            }
                            if index < track.puzzles.count - 1 {
                                Theme.separator.frame(height: 1).padding(.leading, 56)
                            }
                        }
                    }
                    .card()
                } else {
                    EmptyState(symbol: "puzzlepiece", title: "Track not found", text: "This lesson track does not exist any more.")
                }
            }
            .padding(16)
            .frame(maxWidth: 672)
            .frame(maxWidth: .infinity)
        }
        .appBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct PuzzleRow: View {
    let number: Int
    let entry: PuzzleCenter.Entry
    let isSolved: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if isSolved {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.success)
                    } else {
                        Text("\(number)").font(Theme.display(12, relativeTo: .caption)).foregroundStyle(Theme.foregroundSecondary)
                    }
                }
                .frame(width: 28, height: 28)
                .background(isSolved ? Theme.success.opacity(0.16) : Theme.controlFill, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.foreground).lineLimit(1)
                    HStack(spacing: 8) {
                        Text("\(PuzzleCopy.themeLabel(entry.theme)) · \(entry.boardSize)×\(entry.boardSize)")
                            .font(.caption).foregroundStyle(Theme.muted)
                        DifficultyPips(value: entry.difficulty)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(number). \(entry.title)\(isSolved ? " (solved)" : "")")
    }
}

/// Today's puzzle: play it, or see that it is done. `compact` is the one-line card on Home.
struct DailyCard: View {
    @Environment(AppModel.self) private var app
    var compact = false

    var body: some View {
        let solved = app.puzzles.isDailySolvedToday
        Group {
            if compact {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            SectionLabel("Daily puzzle")
                            StreakBadge(days: app.puzzles.currentStreak)
                        }
                        Text(solved ? "Solved. Back tomorrow." : "Today's is waiting.")
                            .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                    }
                    Spacer(minLength: 8)
                    Button(solved ? "View" : "Play") { app.openPuzzle(.daily(date: nil)) }
                        .buttonStyle(solved ? AnyButtonStyle(SecondaryButtonStyle(fullWidth: false)) : AnyButtonStyle(PrimaryButtonStyle(fullWidth: false)))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionLabel("Daily puzzle")
                        Spacer()
                        StreakBadge(days: app.puzzles.currentStreak)
                    }
                    Text(solved ? "You solved today's puzzle. A new one arrives tomorrow."
                                : "One puzzle a day, the same for everyone. Retries are allowed.")
                        .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { app.openPuzzle(.daily(date: nil)) } label: {
                        Label(solved ? "View today's puzzle" : "Play today's puzzle", systemImage: solved ? "checkmark.circle" : "calendar")
                    }
                    .buttonStyle(solved ? AnyButtonStyle(SecondaryButtonStyle()) : AnyButtonStyle(PrimaryButtonStyle()))
                }
            }
        }
        .padding(compact ? 14 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(tint: solved ? Theme.success : nil)
        .accessibilityElement(children: .contain)
    }
}

/// Lets one call site pick between two button styles.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init<Style: ButtonStyle>(_ style: Style) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}
