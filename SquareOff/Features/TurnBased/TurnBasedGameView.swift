import SquareOffCore
import SquareOffNet
import SwiftUI

/// A turn-based game to present full screen.
nonisolated struct TurnBasedRoute: Identifiable, Hashable {
    let gameID: Int
    var id: Int { gameID }
}

/// The full-screen turn-based game: owns the session for one game id.
struct TurnBasedGameScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: TurnBasedGameSession

    init(route: TurnBasedRoute, app: AppModel) {
        let session = TurnBasedGameSession(gameID: route.gameID, api: { [unowned app] in app.backend.api },
                                           isOnline: { [unowned app] in app.social.isOnline($0) })
        session.notify = { [unowned app] text, isError in
            if isError { app.toasts.danger(text) } else { app.toasts.success(text) }
        }
        session.onChange = { [unowned app] in await app.social.gameChanged() }
        _session = State(initialValue: session)
    }

    var body: some View {
        TurnBasedGameView(session: session, onClose: { app.closeTurnBasedGame() }, onGames: {
            app.closeTurnBasedGame()
            app.selectedTab = .friends
        }, onPlayed: { Task { await app.push.requestIfNeeded() } })
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else {
                session.stop()
                return
            }
            session.start()
            await session.load()
        }
        .onDisappear { session.stop() }
    }
}

/// A turn-based game, laid out like a live one: board in the middle, both players above it, and
/// one action row under it. Cancel sits on the left of that row and the way on (Confirm move,
/// Rematch) on the right.
struct TurnBasedGameView: View {
    let session: TurnBasedGameSession
    let onClose: () -> Void
    let onGames: () -> Void
    var onPlayed: () -> Void = {}
    @State private var confirmResign = false

    var body: some View {
        GeometryReader { proxy in
            if let board = session.board, let game = session.game {
                if proxy.size.width >= 700 {
                    HStack(spacing: 0) {
                        sidebar(game, board: board).frame(width: proxy.size.width >= 1024 ? 400 : 340)
                        Theme.border.frame(width: 1)
                        VStack(spacing: 0) {
                            boardView(board).padding(24)
                            Theme.border.frame(height: 1)
                            actionRow(game).padding(.horizontal, 24)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        header(game)
                        statusStrip(game)
                        cards(board).padding(.horizontal, 12).padding(.top, 8)
                        boardView(board).padding(.horizontal, 12).padding(.vertical, 8)
                        Theme.border.frame(height: 1)
                        actionRow(game).padding(.horizontal, 12)
                    }
                }
            } else {
                placeholder
            }
        }
        .appBackground()
        .sensoryFeedback(.success, trigger: session.isActive) { was, now in was && !now && Haptics.isEnabled }
        .alert("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { Task { await session.resign() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(session.resignWarning)
        }
    }

    private func boardView(_ board: Game) -> some View {
        GameBoard(
            game: board,
            spins: session.spins,
            lastMove: session.lastMove,
            hidden: session.hiddenShapeOwners,
            canTap: session.canTap,
            markers: session.markers,
            placeCount: session.placeCount,
            scoreCount: session.scoreCount,
            onTap: { session.tap($0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func cards(_ board: Game) -> some View {
        HStack(spacing: 8) {
            ForEach(board.players) { player in
                PlayerCard(player: player, variant: .compact(dense: false), isActive: session.seatToMove == player.id,
                           isMine: player.id == session.mySeat)
            }
        }
    }

    // MARK: Phone chrome

    private func header(_ game: TurnBasedGame) -> some View {
        HStack(spacing: 8) {
            BackButton(title: "Games", accessibilityLabel: "All games", action: onClose)
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                Text("vs \(session.opponentName)")
                    .font(Theme.display(15, relativeTo: .subheadline))
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text("\(game.boardSize)×\(game.boardSize) · \(TurnBasedOptions.paceLabel(game.secondsPerMove))")
                    .font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            HStack {
                Spacer(minLength: 0)
                if game.isActive {
                    GhostIconButton(symbol: "flag", label: "Resign") { confirmResign = true }
                        .disabled(session.isSending)
                }
            }
            .frame(width: 80)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .background(Theme.overlay.opacity(0.85))
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
    }

    /// Whose move it is and how long is left, or how the game ended.
    private func statusStrip(_ game: TurnBasedGame) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            Text(statusText(game, now: timeline.date))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.foreground)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(statusTint.opacity(0.18))
        }
    }

    private var statusTint: Color {
        guard let seat = session.seatToMove, let player = session.board?.players.first(where: { $0.id == seat }) else { return Theme.controlFill }
        return Color(hex: player.colorHex)
    }

    private func statusText(_ game: TurnBasedGame, now: Date) -> String {
        if let result = session.resultText { return "Game over · \(result)" }
        var text = session.isYourMove ? "Your move" : "\(session.opponentName) to move"
        if let deadline = session.deadline { text += " · \(TurnBasedCopy.timeLeft(until: deadline, now: now)) left" }
        if !session.isYourMove, session.isOpponentOnline { text += " · online now" }
        return text
    }

    // MARK: Wide layout

    private func sidebar(_ game: TurnBasedGame, board: Game) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            BackButton(title: "Games", accessibilityLabel: "All games", action: onClose)
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Turn-based game")
                Text("vs \(session.opponentName)")
                    .font(Theme.display(24, relativeTo: .title2))
                    .foregroundStyle(Theme.foreground)
                    .accessibilityAddTraits(.isHeader)
                Text("\(game.boardSize)×\(game.boardSize) · \(TurnBasedOptions.paceLabel(game.secondsPerMove))")
                    .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
            }
            statusStrip(game).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            // Full-width cards here: usernames are who the players are, and two side by side cut them off.
            ForEach(board.players) { player in
                PlayerCard(player: player, variant: .sidebar, isActive: session.seatToMove == player.id, isMine: player.id == session.mySeat)
            }
            Spacer(minLength: 0)
            if game.isActive {
                Button { confirmResign = true } label: { Label("Resign", systemImage: "flag") }
                    .buttonStyle(DangerButtonStyle(soft: true, small: true, fullWidth: false))
                    .disabled(session.isSending)
            }
        }
        .padding(16)
        .background(Theme.overlay.opacity(0.6))
    }

    // MARK: Action row

    private func actionRow(_ game: TurnBasedGame) -> some View {
        HStack(spacing: 8) {
            if !game.isActive {
                Spacer(minLength: 0)
                Button("Your games", action: onGames)
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                Button { Task { await session.offerRematch() } } label: {
                    Label(session.rematchOffered ? "Rematch offered" : "Rematch", systemImage: session.rematchOffered ? "checkmark" : "arrow.triangle.2.circlepath")
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                .disabled(session.rematchOffered)
            } else if session.selected != nil {
                Button("Cancel") { session.cancelSelection() }
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    .disabled(session.isSending)
                Spacer(minLength: 0)
                Button {
                    Task {
                        await session.confirm()
                        onPlayed()
                    }
                } label: {
                    PendingLabel(title: "Confirm move", pendingTitle: "Sending…", symbol: "checkmark", isPending: session.isSending)
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                .disabled(session.isSending)
            } else {
                Text(session.isYourMove ? "Tap an empty tile, then confirm." : "Waiting for \(session.opponentName).")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 60)
        .animation(.easeOut(duration: 0.15), value: session.selected)
    }

    private var placeholder: some View {
        VStack(spacing: 0) {
            HStack {
                BackButton(title: "Games", accessibilityLabel: "All games", action: onClose)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            Spacer()
            if let error = session.loadError {
                EmptyState(symbol: "exclamationmark.triangle", title: "Could not open the game", text: error) {
                    Button("Try again") { Task { await session.load() } }
                        .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    Button("Your games", action: onGames)
                        .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                }
                .padding(24)
                .frame(maxWidth: 480)
            } else {
                ProgressView().controlSize(.large).tint(Theme.foregroundSecondary)
                Text("Loading the game").font(.subheadline).foregroundStyle(Theme.foregroundSecondary).padding(.top, 12)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// New turn-based game: opponent, board, pace and who starts (web `challenge-dialog.tsx`).
struct ChallengeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let opponent: PlayerSummary
    @State private var boardSize = TurnBasedOptions.defaultBoardSize
    @State private var pace = TurnBasedOptions.defaultPace
    @State private var firstMover = "random"
    @State private var isSending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "New turn-based game", symbol: "calendar.badge.clock", isCloseDisabled: isSending) { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Play one move at a time. A player who runs out of time loses the game.")
                        .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    PlayerLabel(card: opponent, detail: "Opponent").padding(12).frame(maxWidth: .infinity, alignment: .leading).card(radius: 12)
                    option("Board") {
                        SegmentedPills(options: TurnBasedOptions.boardSizes, selection: $boardSize, title: { "\($0)×\($0)" })
                    }
                    option("Pace") {
                        SegmentedPills(options: TurnBasedOptions.paces, selection: $pace, title: { "\($0 / 86_400) day\($0 == 86_400 ? "" : "s")" })
                    }
                    option("First move") {
                        SegmentedPills(options: ["random", "challenger", "challengee"], selection: $firstMover, title: {
                            $0 == "challenger" ? "I start" : $0 == "challengee" ? "They start" : "Random"
                        })
                    }
                    if let error { AlertBox(.danger, message: error) }
                    Button(action: send) {
                        PendingLabel(title: "Send challenge", pendingTitle: "Sending…", symbol: "paperplane", isPending: isSending)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isSending)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .padding(.top, 8)
    }

    private func option<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.foreground)
            control()
        }
    }

    private func send() {
        isSending = true
        error = nil
        Task {
            defer { isSending = false }
            do {
                try await app.social.challenge(opponent, boardSize: boardSize, secondsPerMove: pace, firstMover: firstMover)
                app.toasts.success("Challenge sent to \(opponent.username)")
                dismiss()
                // The first challenge is the moment a "your move" alert becomes useful.
                await app.push.requestIfNeeded()
            } catch let failure {
                error = SocialCenter.message(for: failure, fallback: "Could not send the challenge.")
            }
        }
    }
}

/// The turn-based part of the Friends tab: challenges to answer, games to move in, games waiting
/// on the other player, and recent results.
struct TurnBasedGamesSections: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let social = app.social
        if !social.incomingChallenges.isEmpty || !social.outgoingChallenges.isEmpty {
            section("Challenges") {
                ForEach(social.incomingChallenges) { challenge in
                    row(challenge.from, detail: "\(challenge.boardSize)×\(challenge.boardSize), \(TurnBasedOptions.paceLabel(challenge.secondsPerMove))") {
                        Button("Accept") { accept(challenge) }
                            .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                        Button("Decline") { run("Could not decline the challenge.") { try await social.decline(challenge) } }
                            .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                    }
                }
                ForEach(social.outgoingChallenges) { challenge in
                    row(challenge.to, detail: "\(challenge.boardSize)×\(challenge.boardSize), \(TurnBasedOptions.paceLabel(challenge.secondsPerMove)) · waiting for them") {
                        Button("Cancel") { run("Could not cancel the challenge.") { try await social.cancel(challenge) } }
                            .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    }
                }
            }
        }
        if !social.gamesToMove.isEmpty {
            section("Your move (\(social.gamesToMove.count))") {
                ForEach(social.gamesToMove) { game in gameRow(game, tint: Theme.accent) }
            }
        }
        if !social.gamesWaiting.isEmpty {
            section("Their move (\(social.gamesWaiting.count))") {
                ForEach(social.gamesWaiting) { game in gameRow(game) }
            }
        }
        if !social.finishedGames.isEmpty {
            section("Finished") {
                ForEach(social.finishedGames) { game in gameRow(game) }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title)
            VStack(spacing: 8) { content() }
        }
    }

    private func row<Trailing: View>(_ card: PlayerSummary, detail: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            PlayerLabel(card: card, detail: detail)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .card(radius: 12)
    }

    private func gameRow(_ game: TurnBasedGameSummary, tint: Color? = nil) -> some View {
        Button { app.openTurnBasedGame(game.gameID) } label: {
            HStack(spacing: 10) {
                PlayerLabel(card: game.opponent, isOnline: app.social.isOnline(game.opponent.userID), showsPresence: game.isActive,
                            detail: game.isActive ? "\(game.boardSize)×\(game.boardSize) · move \(game.ply + 1)" : "\(game.boardSize)×\(game.boardSize) · \(TurnBasedCopy.shortResult(game))")
                Spacer(minLength: 4)
                if game.isActive, let deadline = TurnBasedCopy.date(game.deadlineAt) {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        Label(TurnBasedCopy.timeLeft(until: deadline, now: timeline.date), systemImage: "clock")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.foregroundSecondary)
                            .monospacedDigit()
                    }
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .card(tint: tint, radius: 12)
        }
        .buttonStyle(.plain)
    }

    private func accept(_ challenge: Challenge) {
        Task {
            do {
                let game = try await app.social.accept(challenge)
                app.openTurnBasedGame(game)
                await app.push.requestIfNeeded()
            } catch {
                app.toasts.danger(SocialCenter.message(for: error, fallback: "Could not accept the challenge."))
            }
        }
    }

    private func run(_ fallback: String, _ work: @escaping () async throws -> Void) {
        Task {
            do { try await work() } catch { app.toasts.danger(SocialCenter.message(for: error, fallback: fallback)) }
        }
    }
}
