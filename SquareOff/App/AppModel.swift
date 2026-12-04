import Observation
import SquareOffCore
import SquareOffNet
import SwiftUI

/// What the setup screens hand to a new game.
nonisolated struct GameConfig: Equatable, Codable, Sendable {
    enum Mode: Equatable, Codable, Sendable {
        case cpu(CPULevel)
        case passAndPlay

        private enum CodingKeys: String, CodingKey { case kind, level }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch try c.decode(String.self, forKey: .kind) {
            case "cpu": self = .cpu(try c.decode(CPULevel.self, forKey: .level))
            default: self = .passAndPlay
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .cpu(let level):
                try c.encode("cpu", forKey: .kind)
                try c.encode(level, forKey: .level)
            case .passAndPlay:
                try c.encode("local", forKey: .kind)
            }
        }
    }

    var mode: Mode
    var boardSize = 8
    var timerSeconds = 0
    var players: [SetupPlayer]

    var title: String {
        switch mode {
        case .cpu(let level): "vs Computer · Level \(level.number) · \(boardSize)×\(boardSize)"
        case .passAndPlay: "Pass & Play · \(players.count) players · \(boardSize)×\(boardSize)"
        }
    }
}

nonisolated struct SetupPlayer: Equatable, Identifiable, Codable, Sendable {
    let id: Int
    var name: String
    var colorHex: String
}

enum AppTab: Hashable {
    case play, learn, friends, profile
}

/// An add-me code on its way to `AddFriendSheet` (identifiable for `.sheet(item:)`).
nonisolated struct FriendCodeLink: Identifiable, Equatable {
    let code: String
    var id: String { code }
}

@Observable
final class AppModel {
    /// The server stack in use (production, local docker or mock). Rebuilt by `switchBackend`.
    private(set) var backend: Backend
    let accounts: AccountStore
    let toasts = ToastCenter()
    var account: Account { accounts.account }
    var selectedTab: AppTab = .play
    /// Debug deep links (`-demoScreen`): screens to open once the root view appears.
    var pendingPlayRoute: PlayRoute?
    /// Profile opens the sign-in sheet on this route when it appears (after a reset, a
    /// verification, or `-demoScreen signin|register|checkEmail`).
    var pendingSignIn: SignInRoute?
    var pendingRulesSection: String?
    var pendingColorPicker = false
    /// `squareoff://join/<code>` or an invite link: the Online hub joins it when it appears.
    var pendingJoinCode: Int?
    /// A password-reset link was opened: `RootView` presents `ResetPasswordView` for it.
    var pendingPasswordReset: ResetToken?
    /// The sign-up confirmation link was opened: `RootView` presents `VerifyEmailView` for it.
    var pendingEmailVerification: VerifyToken?
    /// "Resend the link" without a known address: `RootView` presents `ResendVerificationView`.
    var pendingResendVerification = false
    /// "Request a new link" from an expired reset: Profile opens the forgot-password sheet.
    var pendingForgotPassword = false
    /// `-demoScreen feedback`: Profile opens the feedback sheet.
    var pendingFeedback = false
    /// `-demoOnline`: the Online hub pushes the waiting room as soon as it appears.
    var pendingOnlineRoom = false
    /// The local game on screen (presented full screen). Kept after it ends so Home can offer "Continue".
    var activeGame: GameSession?
    /// The online game on screen, if any. Takes precedence over `activeGame` in the cover.
    var activeOnlineGame: OnlineGameSession?
    var isGamePresented = false

    /// Lobby state machine for online play; survives backend switches by rebuilding transports lazily.
    @ObservationIgnored private(set) lazy var online: RoomCoordinator = {
        let coordinator = RoomCoordinator(
            makeTransport: { [unowned self] in self.backend.makeOnlineTransport() },
            identityProvider: { [unowned self] in try await self.accounts.ensureIdentity() }
        )
        coordinator.onPlay = { [weak self] session in self?.presentOnline(session) }
        return coordinator
    }()

    /// The unfinished local game on disk; `activeGame` is rebuilt from it at launch.
    let localGames: LocalGameStore

    /// Lesson tracks, the daily, progress and the attempt queue. Follows the current backend.
    @ObservationIgnored private(set) lazy var puzzles = PuzzleCenter(
        api: { [unowned self] in self.backend.api },
        ensureSession: { [unowned self] in _ = try await self.accounts.ensureIdentity() },
        hasSession: { [unowned self] in self.backend.tokens.accessToken() != nil },
        storageID: { [unowned self] in self.backend.configuration.id }
    )
    /// Friends, presence, the inbox and live invitations. Follows the current backend.
    @ObservationIgnored private(set) lazy var social = SocialCenter(
        api: { [unowned self] in self.backend.api },
        isSignedIn: { [unowned self] in self.account.isSignedIn }
    )
    /// Push notifications for friends and turn-based games.
    @ObservationIgnored private(set) lazy var push = PushCenter(
        api: { [unowned self] in self.backend.api },
        userID: { [unowned self] in self.account.profile?.id }
    )
    /// The turn-based game on screen (presented full screen), if any.
    var presentedTurnGame: TurnBasedRoute?
    /// A turn-based game asked for while something else covers the screen.
    private var queuedTurnGame: TurnBasedRoute?
    /// An add-me link was opened: `RootView` presents `AddFriendSheet` for it.
    var pendingFriendCode: FriendCodeLink?
    /// The optional local notification for the daily puzzle.
    let reminders = DailyReminder()
    /// The puzzle on screen (presented full screen), if any.
    var presentedPuzzle: PuzzleRoute?
    /// A puzzle asked for while a game covers the screen: shown once the game has gone.
    private var queuedPuzzle: PuzzleRoute?
    /// What is pushed on the Learn tab.
    var learnPath: [LearnRoute] = []

    init(configuration: BackendConfiguration = .load(), localGames: LocalGameStore = LocalGameStore()) {
        let backend = Backend(configuration: configuration)
        self.backend = backend
        self.localGames = localGames
        accounts = AccountStore(backend: backend)
        accounts.onSessionEnded = { [toasts] reason in
            switch reason {
            case .disabled:
                toasts.danger("Account disabled", description: AuthError.accountDisabled.errorDescription)
            default:
                toasts.show("You've been logged out", description: "Your session ended. Log in again to continue.", style: .warning)
            }
        }
        if let snapshot = localGames.load(),
           let restored = GameSession(restoring: snapshot, cpu: backend.makeCPUProvider(config: snapshot.config, notices: SessionNoticeRelay()), store: localGames),
           !restored.isOver {
            activeGame = restored
        } else {
            localGames.clear()
        }
    }

    /// Routes a URL the app was opened with (custom scheme or universal link).
    func open(_ url: URL) {
        switch DeepLink.parse(url) {
        case .join(let code):
            pendingJoinCode = code
            selectedTab = .play
            pendingPlayRoute = .play
        case .passwordReset(let token):
            pendingPasswordReset = ResetToken(token: token)
        case .verifyEmail(let token):
            pendingEmailVerification = VerifyToken(token: token)
        case .puzzles:
            showLearn(nil)
        case .dailyPuzzle(let date):
            showLearn(nil)
            openPuzzle(.daily(date: date.flatMap(PuzzleDay.init)))
        case .puzzleTrack(let id):
            showLearn(.track(id))
        case .puzzle(let id):
            showLearn(nil)
            openPuzzle(.lesson(id: id))
        case .addFriend(let code):
            selectedTab = .friends
            pendingFriendCode = FriendCodeLink(code: code)
        case .friends:
            selectedTab = .friends
        case .game(let id):
            selectedTab = .friends
            openTurnBasedGame(id)
        case .authCallback, nil:
            break
        }
    }

    // MARK: Friends

    /// The link a player shares so others can send them a request. Built here from the code:
    /// the URL the server returns follows the server's own settings.
    func friendLink(for code: FriendCode?) -> URL? {
        guard let code else { return nil }
        return backend.configuration.inviteOrigin.appending(path: "friends/add/\(code.code)")
    }

    /// Accepts a friend's live invitation and joins their room through the usual join flow.
    func join(_ invite: Inbox.ChallengeEntry) {
        Task {
            do {
                let room = try await social.acceptInvite(invite)
                pendingJoinCode = room
                selectedTab = .play
                pendingPlayRoute = .play
            } catch {
                toasts.danger(SocialCenter.message(for: error, fallback: "Could not join the room."))
            }
        }
    }

    /// True while something covers the tabs (a game or a puzzle): prompts wait.
    var isCovered: Bool { isGamePresented || presentedPuzzle != nil || presentedTurnGame != nil }

    // MARK: Turn-based games

    /// Presents a turn-based game full screen. Whatever covers the screen is put away first: a
    /// local game stays on the Continue card, a puzzle is closed; an online room is not left.
    func openTurnBasedGame(_ gameID: Int) {
        let route = TurnBasedRoute(gameID: gameID)
        if isGamePresented {
            guard activeOnlineGame == nil else {
                toasts.show("Finish your game first", description: "Leave the room to open a turn-based game.", style: .warning)
                return
            }
            activeGame?.stop()
            queuedTurnGame = route
            isGamePresented = false
            return
        }
        if presentedPuzzle != nil {
            queuedTurnGame = route
            presentedPuzzle = nil
            return
        }
        if let current = presentedTurnGame, current != route {
            queuedTurnGame = route
            presentedTurnGame = nil
            return
        }
        presentedTurnGame = route
    }

    func closeTurnBasedGame() {
        presentedTurnGame = nil
    }

    /// A puzzle or turn-based cover has gone: show what was waiting behind it.
    func coverDismissed() {
        guard let queued = queuedTurnGame, !isCovered else { return }
        queuedTurnGame = nil
        presentedTurnGame = queued
    }

    /// A push arrived with the app in front. The lists refresh; the banner is skipped for the
    /// game that is already on screen.
    func notificationArrived(_ info: [String: String]) -> Bool {
        guard info["type"] != nil else { return true }
        Task { await social.refreshInbox() }
        if case .game(let id) = PushRoute(info), presentedTurnGame?.gameID == id { return false }
        return true
    }

    // MARK: Puzzles

    /// Presents a puzzle full screen. A local game on screen is put away first (it stays on the
    /// Continue card); an online room is not left for a puzzle.
    func openPuzzle(_ route: PuzzleRoute) {
        if isGamePresented {
            guard activeOnlineGame == nil else {
                toasts.show("Finish your game first", description: "Leave the room to open a puzzle.", style: .warning)
                return
            }
            activeGame?.stop()
            queuedPuzzle = route
            isGamePresented = false
            return
        }
        presentedPuzzle = route
    }

    func closePuzzle() {
        presentedPuzzle = nil
    }

    /// Switches to the Learn tab, on its root or with one screen pushed.
    func showLearn(_ route: LearnRoute?) {
        selectedTab = .learn
        learnPath = route.map { [$0] } ?? []
    }

    /// A tapped notification: the daily reminder opens today's puzzle, a friend request or a
    /// challenge opens Friends, and anything about a game opens that game.
    func openNotification(_ info: [String: String]) {
        switch PushRoute(info) {
        case .daily:
            showLearn(nil)
            openPuzzle(.daily(date: nil))
        case .friends:
            selectedTab = .friends
            Task { await social.loadFriendsTab() }
        case .game(let id):
            selectedTab = .friends
            openTurnBasedGame(id)
        case nil:
            break
        }
    }

    /// The Continue card: bring the saved local game back on screen.
    func resumeGame() {
        guard let activeGame, !activeGame.isOver else { return }
        if activeOnlineGame != nil { return }
        isGamePresented = true
    }

    func discardGame() {
        activeGame?.leave()
        activeGame = nil
        localGames.clear()
    }

    /// The header arrow in a local game: back to the menu with the game kept for "Continue".
    func minimizeGame() {
        isGamePresented = false
    }

    /// Where leaving a game lands (web `handleLeave(to)`): Home pops to the root, Setup shows the Play page.
    enum GameExit { case home, setup }
    /// Set by `exitGame`; the root view pops its navigation stack and clears the flag.
    var pendingPopToRoot = false

    func exitGame(to destination: GameExit) {
        isGamePresented = false
        if activeOnlineGame == nil {
            // Leaving a local game forgets it (web `handleLeave` clears the saved game).
            activeGame = nil
            localGames.clear()
        }
        selectedTab = .play
        switch destination {
        case .home:
            pendingPopToRoot = true
        case .setup:
            pendingPlayRoute = .play
        }
    }

    func presentOnline(_ session: OnlineGameSession) {
        activeGame?.stop()
        activeGame = nil
        activeOnlineGame = session
        UserDefaults.standard.set(true, forKey: Self.hasPlayedGameKey)
        isGamePresented = true
    }

    /// The full-screen game went away. Online sessions are over at that point (the room was
    /// left or closed); local games stay around for "Continue".
    func gameDismissed() {
        if activeOnlineGame != nil {
            activeOnlineGame = nil
            online.gameEnded()
        }
        if let queued = queuedPuzzle {
            queuedPuzzle = nil
            presentedPuzzle = queued
        } else {
            coverDismissed()
        }
    }

    /// Set after the first game ever started on this device: Home stops nudging towards the rules.
    static let hasPlayedGameKey = "hasPlayedGame"
    /// Shown over the board during the very first game.
    static let coachLine = "Tap any tile. Complete a square or diamond to score."

    func start(_ config: GameConfig) {
        activeGame?.stop()
        if let onlineGame = activeOnlineGame {
            onlineGame.leave()
            activeOnlineGame = nil
            online.gameEnded()
        }
        let notices = SessionNoticeRelay()
        let session = GameSession(
            config: config,
            cpu: backend.makeCPUProvider(config: config, notices: notices),
            recorder: backend.makeRecorder(account: account, notices: notices),
            store: localGames
        )
        notices.session = session
        if !UserDefaults.standard.bool(forKey: Self.hasPlayedGameKey) {
            UserDefaults.standard.set(true, forKey: Self.hasPlayedGameKey)
            if session.game.moves.isEmpty { session.notice = Self.coachLine }
        }
        activeGame = session
        isGamePresented = true
    }

    /// Switches server stacks. A game in progress keeps the providers it was created with.
    func switchBackend(to kind: BackendKind) {
        guard kind != backend.configuration.kind else { return }
        var configuration = BackendConfiguration.standard(for: kind)
        configuration.cpuMovesFromServer = backend.configuration.cpuMovesFromServer
        apply(configuration)
    }

    func setCPUMovesFromServer(_ enabled: Bool) {
        var configuration = backend.configuration
        configuration.cpuMovesFromServer = enabled
        apply(configuration)
    }

    private func apply(_ configuration: BackendConfiguration) {
        configuration.save()
        backend = Backend(configuration: configuration)
        accounts.attach(backend)
        puzzles.reload()
        social.accountChanged()
        Task { await accounts.restore() }
    }
}
