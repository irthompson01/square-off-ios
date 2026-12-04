import SquareOffCore
import SwiftUI

/// The words around a puzzle that depend on where it came from (a lesson track or the daily).
struct PuzzleHeading: Equatable {
    var title: String
    var eyebrow: String
    var backLabel: String
}

/// A puzzle laid out like a live game: the board in the middle at the largest size that fits,
/// the task and both scores above it, the feedback under it, and every button on screen without
/// scrolling. Help (hint, solution) sits on the left of the button row and the way on (try again,
/// then whatever the caller offers once the puzzle is finished) on the right, so a second tap
/// never lands on a different action.
struct PuzzlePlayerView<Badge: View, Finished: View>: View {
    let session: PuzzleSession
    let heading: PuzzleHeading
    let onBack: () -> Void
    @ViewBuilder var badge: Badge
    /// Buttons shown on the right once the puzzle is finished.
    @ViewBuilder var finished: Finished

    private var run: PuzzleRun { session.run }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width >= 700 {
                HStack(spacing: 0) {
                    sidebar.frame(width: proxy.size.width >= 1024 ? 400 : 340)
                    Theme.border.frame(width: 1)
                    VStack(spacing: 0) {
                        board.padding(24)
                        Theme.border.frame(height: 1)
                        buttonBar.padding(.horizontal, 24)
                    }
                }
            } else {
                VStack(spacing: 0) {
                    header
                    VStack(spacing: 8) {
                        PuzzleTask(run: run)
                        scoreCards
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    board
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    PuzzleFeedbackPanel(run: run)
                        .frame(height: 104)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                    Theme.border.frame(height: 1)
                    buttonBar.padding(.horizontal, 12)
                }
            }
        }
        .appBackground()
        .sensoryFeedback(.success, trigger: run.isFinished) { _, done in done && Haptics.isEnabled }
        .sensoryFeedback(.warning, trigger: run.mistakes) { _, _ in Haptics.isEnabled }
        .onDisappear { session.stop() }
    }

    private var board: some View {
        GameBoard(
            game: run.game,
            spins: session.spins,
            lastMove: run.lastMove,
            history: run.shapeHistory,
            canTap: session.canTap,
            markers: session.markers,
            placeCount: session.placeCount,
            scoreCount: session.scoreCount,
            onTap: { session.tap($0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scoreCards: some View {
        HStack(spacing: 8) {
            ForEach(run.game.players) { player in
                PlayerCard(player: player, variant: .compact(dense: false), isActive: run.activeSeat == player.id,
                           isMine: player.id == Puzzle.solverSeat)
            }
        }
    }

    // MARK: Phone header

    private var header: some View {
        HStack(spacing: 8) {
            BackButton(title: "Back", accessibilityLabel: heading.backLabel, action: onBack)
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                Text(heading.title)
                    .font(Theme.display(15, relativeTo: .subheadline))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(heading.eyebrow)
                    .font(.caption2)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            // As wide as the back button at least, so the title stays centred.
            HStack { Spacer(minLength: 0); badge }.frame(width: 72)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Theme.overlay.opacity(0.85))
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
    }

    // MARK: Wide layout

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                BackButton(title: "Back", accessibilityLabel: heading.backLabel, action: onBack)
                Spacer()
                badge
            }
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(heading.eyebrow)
                Text(heading.title)
                    .font(Theme.display(24, relativeTo: .title2))
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            PuzzleTask(run: run)
            scoreCards
            PuzzleFeedbackPanel(run: run)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.overlay.opacity(0.6))
    }

    // MARK: Buttons

    private var buttonBar: some View {
        HStack(spacing: 8) {
            if !run.isFinished {
                Button { session.hint() } label: { Label("Hint", systemImage: "lightbulb") }
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    .disabled(run.status != .awaiting || run.isHintShowing || run.solutionShown)
                Button { session.reveal() } label: { Label("Solution", systemImage: "eye") }
                    .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                    .disabled(session.isScripting || run.solutionShown)
                    .accessibilityLabel("Show solution")
            }
            Spacer(minLength: 0)
            if run.status == .wrong {
                Button { session.retry() } label: { Label("Try again", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            }
            if run.isFinished { finished }
        }
        .frame(height: 60)
        .animation(.easeOut(duration: 0.15), value: run.status)
    }
}

/// What the player is asked to do: theme, difficulty, goal, which move of how many, the prompt.
struct PuzzleTask: View {
    let run: PuzzleRun

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Chip(text: PuzzleCopy.themeLabel(run.puzzle.theme), style: .accent)
                DifficultyPips(value: run.puzzle.difficulty)
                Spacer(minLength: 0)
                if run.stepCount > 1 {
                    Chip(text: "Move \(min(run.stepIndex + 1, run.stepCount)) of \(run.stepCount)")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(PuzzleCopy.goalLabel(run.puzzle.goal))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Text(run.puzzle.text.prompt)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Five dots, filled up to the difficulty.
struct DifficultyPips: View {
    let value: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { level in
                Circle()
                    .fill(level <= value ? Theme.warning : Theme.controlFill)
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Difficulty \(value) of 5")
    }
}

/// The line under the board: what the last move did, why a move was wrong, the hint, or the
/// result with the explanation once the puzzle is finished. It keeps one height, so the board
/// never moves; a long explanation scrolls inside it.
struct PuzzleFeedbackPanel: View {
    let run: PuzzleRun

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if run.isFinished {
                    message(run.solutionShown ? .default : .success,
                            title: PuzzleCopy.resultTitle(mistakes: run.mistakes, solutionShown: run.solutionShown),
                            lead: run.ending,
                            text: run.puzzle.text.explanation)
                } else {
                    if run.isHintShowing {
                        message(.warning, title: "Hint", text: run.puzzle.text.hint)
                    }
                    if let feedback = run.feedback {
                        message(status(for: feedback.tone), title: nil, text: feedback.text)
                    } else if !run.isHintShowing {
                        Text(run.solutionShown ? "The answer is marked. Play it to finish." : "Tap an empty tile to place Blue.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .animation(.easeOut(duration: 0.15), value: run.feedback)
        .accessibilityElement(children: .combine)
    }

    private func status(for tone: PuzzleRun.Feedback.Tone) -> AlertBox<EmptyView>.Status {
        switch tone {
        case .correct: .success
        case .wrong: .danger
        case .info: .accent
        }
    }

    private func message(_ status: AlertBox<EmptyView>.Status, title: String?, lead: String? = nil, text: String) -> some View {
        let tint: Color = switch status {
        case .default: Theme.foregroundSecondary
        case .accent: Theme.link
        case .success: Theme.success
        case .warning: Theme.warning
        case .danger: Theme.dangerText
        }
        return VStack(alignment: .leading, spacing: 2) {
            if let title {
                let heading = Text(title).fontWeight(.semibold).foregroundStyle(status == .default ? Theme.foreground : tint)
                if let lead {
                    // How the game ended, on the title's line: the panel has one height, and a
                    // line of its own would push the explanation's last line out of sight.
                    Text("\(heading)  \(Text(lead).fontWeight(.medium).foregroundStyle(Theme.foreground))")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    heading.font(.footnote)
                }
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(title == nil ? Theme.foreground : Theme.foregroundSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.35)))
    }
}

/// A flame and the number of days in a row the daily was solved. Hidden at zero.
struct StreakBadge: View {
    let days: Int

    var body: some View {
        if days > 0 {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.caption.weight(.bold))
                Text("\(days)").font(Theme.display(14, relativeTo: .subheadline)).monospacedDigit()
            }
            .foregroundStyle(Theme.warning)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Theme.warning.opacity(0.16), in: Capsule())
            .fixedSize()
            .accessibilityElement()
            .accessibilityLabel("\(days)-day streak")
        }
    }
}
