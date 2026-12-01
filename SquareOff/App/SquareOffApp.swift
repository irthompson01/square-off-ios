import SquareOffCore
import SquareOffNet
import SwiftUI

@main
struct SquareOffApp: App {
    @State private var app: AppModel
    /// Notification taps (the daily reminder and pushes). Kept for the life of the app.
    @State private var notifications: NotificationRouter
    /// UIKit hands the push token to an app delegate; SwiftUI has no other hook for it.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        // `-demoSignedIn`: the mock backend restores the demo account from this token at launch.
        if UserDefaults.standard.bool(forKey: "demoSignedIn") {
            UserDefaults.standard.set("mock:\(MockSquareOffAPI.demoUsername)", forKey: "mockAccessToken")
        }
        #if ADMIN_CONSOLE
        // The console's demos sign in as a superadmin unless `-demoRole standard` asks for the gate.
        Backend.mockDemoRole = UserDefaults.standard.string(forKey: "demoRole") ?? "superadmin"
        #endif
        // `-demoOnline host|guest|spectator|quickmatch` forces the mock backend with quick bots.
        if UserDefaults.standard.string(forKey: "demoOnline") != nil {
            var rooms = MockRoomServer.Configuration()
            rooms.botJoinDelay = .seconds(1.5)
            rooms.botHostStartDelay = .seconds(1)
            Backend.mockRoomConfiguration = rooms
            self.init(model: AppModel(configuration: .mock))
            return
        }
        #endif
        self.init(model: AppModel())
    }

    private init(model: AppModel) {
        _app = State(initialValue: model)
        // The delegate has to be in place before launch finishes, or a tap on a notification
        // that started the app is lost.
        let router = NotificationRouter()
        router.onOpen = { [model] info in model.openNotification(info) }
        router.onForeground = { [model] info in model.notificationArrived(info) }
        router.install()
        AppDelegate.onDeviceToken = { [model] token in Task { await model.push.didRegister(deviceToken: token) } }
        model.social.onInboxChange = { [model] inbox in
            model.push.setBadge(inbox.counts.friendRequests + inbox.counts.challenges + inbox.counts.yourMove)
        }
        model.accounts.beforeSignOut = { [model] in await model.push.willSignOut() }
        _notifications = State(initialValue: router)
    }

    var body: some Scene {
        WindowGroup {
            root
                .environment(app)
                .preferredColorScheme(.dark)
                .tint(Theme.link)
                .onAppear(perform: openDemoGameIfRequested)
        }
    }

    @ViewBuilder
    private var root: some View {
        #if ADMIN_CONSOLE
        AdminRootView()
        #else
        RootView()
        #endif
    }

    #if DEBUG
    private static var didOpenDemoGame = false
    #endif

    /// Debug launch arguments for screenshots / quick iteration:
    /// `-demoGame cpu|server|local4|busy|scoring|over`,
    /// `-demoScreen rules|setup|stats|profile|color|signin|register|checkEmail|verify|resend|forgot|feedback`
    /// (`-rulesSection <id>` with rules), `-demoScreen learn|lessons|puzzle|daily` (`-demoTrack <id>`,
    /// `-demoPuzzle <id>`), `-demoScreen friends|addFriend|turnGame` (`-demoFriendCode <code>`,
    /// `-demoTurnGame <id>`), `-demoInvite YES`
    /// (a friend's live invitation, mock backend), `-demoLogin <username> -demoPassword <password>`,
    /// `-demoResetToken <token>`, `-demoVerifyToken <token>`,
    /// `-demoOnline host|guest|spectator|quickmatch` and `-backend production|local|mock`.
    private func openDemoGameIfRequested() {
        #if DEBUG
        let players = (1...4).map { SetupPlayer(id: $0, name: "Player \($0)", colorHex: Theme.playerColors[$0 - 1]) }
        switch UserDefaults.standard.string(forKey: "demoScreen") {
        case "rules":
            app.selectedTab = .learn
            app.pendingRulesSection = UserDefaults.standard.string(forKey: "rulesSection")
        case "setup": app.pendingPlayRoute = .play
        case "stats": app.pendingPlayRoute = .stats
        case "profile": app.selectedTab = .profile
        case "color":
            app.pendingPlayRoute = .play
            app.pendingColorPicker = true
        case "signin":
            app.selectedTab = .profile
            app.pendingSignIn = .signIn
        case "register":
            app.selectedTab = .profile
            app.pendingSignIn = .register
        case "checkEmail":
            app.selectedTab = .profile
            app.pendingSignIn = .checkEmail("you@example.com")
        case "verify":
            // The confirmation link as a universal link would open it; the mock's token verifies
            // the newest pending sign-up (register one first for the success path).
            app.pendingEmailVerification = VerifyToken(token: MockSquareOffAPI.demoVerifyToken)
        case "resend":
            app.pendingResendVerification = true
        case "forgot":
            app.selectedTab = .profile
            app.pendingForgotPassword = true
        case "feedback":
            app.selectedTab = .profile
            app.pendingFeedback = true
        case "lessons": app.showLearn(.track(UserDefaults.standard.string(forKey: "demoTrack") ?? "basics"))
        case "learn": app.showLearn(nil)
        case "friends": app.selectedTab = .friends
        case "turnGame":
            // `-demoTurnGame <id>` picks the game; on the mock, 4002 is the demo account's game to move in.
            app.selectedTab = .friends
            app.openTurnBasedGame(UserDefaults.standard.object(forKey: "demoTurnGame") as? Int ?? Int(UserDefaults.standard.string(forKey: "demoTurnGame") ?? "") ?? 4002)
        case "addFriend":
            app.selectedTab = .friends
            app.pendingFriendCode = FriendCodeLink(code: UserDefaults.standard.string(forKey: "demoFriendCode") ?? MockSquareOffAPI.demoFriendCode)
        case "puzzle":
            // `-demoPuzzle <id>` picks the puzzle; the default shows a two-move tactic.
            app.showLearn(nil)
            app.openPuzzle(.lesson(id: UserDefaults.standard.string(forKey: "demoPuzzle") ?? "fork-5x5-001"))
        case "daily":
            app.showLearn(nil)
            app.openPuzzle(.daily(date: nil))
        default: break
        }
        // `-demoResetToken <token>`: the reset sheet as a universal link would open it.
        if let token = UserDefaults.standard.string(forKey: "demoResetToken") {
            app.pendingPasswordReset = ResetToken(token: token)
        }
        // `-demoVerifyToken <token>`: the verification sheet (a bad token shows the resend form).
        if let token = UserDefaults.standard.string(forKey: "demoVerifyToken") {
            app.pendingEmailVerification = VerifyToken(token: token)
        }
        // `-demoLogin <username> -demoPassword <password>`: sign in at launch on the chosen backend
        // (for checks against the docker stack, where there is no way to type into the simulator).
        if let name = UserDefaults.standard.string(forKey: "demoLogin"), let password = UserDefaults.standard.string(forKey: "demoPassword") {
            Task {
                await app.accounts.restore()
                if app.account.profile?.username != name { try? await app.accounts.signIn(emailOrUsername: name, password: password) }
            }
        }
        // `-demoInvite YES`: a friend invites the demo account into a bot room (mock backend).
        if UserDefaults.standard.bool(forKey: "demoInvite"), let mock = app.backend.api as? MockSquareOffAPI {
            let roomServer = app.backend.roomServer
            Task {
                await app.accounts.restore()
                await roomServer?.seedBotRoom(code: 42424, boardSize: 8, timer: 20, hostLevel: .maxMin)
                await mock.seedIncomingLiveChallenge(roomCode: 42424, boardSize: 8)
                await app.social.refreshInbox()
            }
        }
        if let online = UserDefaults.standard.string(forKey: "demoOnline") {
            app.pendingPlayRoute = .play
            app.pendingOnlineRoom = true
            let roomServer = app.backend.roomServer
            Task {
                switch online {
                case "guest":
                    await roomServer?.seedBotRoom(code: 42424, boardSize: 8, timer: 20, hostLevel: .maxMin)
                    await app.online.join(code: 42424)
                case "spectator":
                    await roomServer?.seedBotMatchInProgress(code: 31313, boardSize: 8, moves: 20)
                    await app.online.join(code: 31313)
                case "quickmatch":
                    await app.online.quickMatch(boardSize: 8, timer: 20)
                default:
                    await app.online.host(boardSize: 8, timer: 20, listPublic: true)
                }
            }
            return
        }
        guard let kind = UserDefaults.standard.string(forKey: "demoGame"), !Self.didOpenDemoGame else { return }
        Self.didOpenDemoGame = true
        // A demo replaces any saved "Continue" game.
        app.discardGame()
        switch kind {
        case "local4":
            app.start(GameConfig(mode: .passAndPlay, boardSize: 8, timerSeconds: 20, players: players))
        case "busy":
            // A 12×12 Pass & Play game played most of the way by two CPUs: lots of overlapping shapes.
            app.start(GameConfig(mode: .passAndPlay, boardSize: 12, timerSeconds: 0, players: Array(players.prefix(2))))
            if let session = app.activeGame {
                while session.game.moves.count < 126 {
                    session.tap(CPUStrategy.maxMinOptimal.chooseMove(in: session.game))
                }
            }
        case "scoring":
            // The store's first screenshot: an 8×8 game a dozen moves in, both sides with shapes
            // on the board and scores on the cards, Player 1 to move. Seeded, so it is stable.
            app.start(GameConfig(mode: .passAndPlay, boardSize: 8, timerSeconds: 0, players: Array(players.prefix(2))))
            if let session = app.activeGame {
                // Find a seed whose first moves leave Player 1 ahead with a shape and on turn,
                // on a copy of the game; then replay those taps for real.
                var chosen: [Cell] = []
                search: for seed in 1...80 {
                    var rng = SplitMix64(seed: UInt64(seed))
                    var trial = session.game
                    var moves: [Cell] = []
                    while moves.count < 28 {
                        let cell = CPUStrategy.maxMinOptimal.chooseMove(in: trial, using: &rng)
                        guard (try? trial.place(at: cell)) != nil else { break }
                        moves.append(cell)
                        let p1 = trial.players[0], p2 = trial.players[1]
                        if p1.squares.count >= 1, p1.shapeCount >= 2, p2.shapeCount >= 1, p1.score > p2.score, trial.currentPlayer.id == 1 {
                            chosen = moves
                            break search
                        }
                    }
                }
                for cell in chosen { session.tap(cell) }
                session.notice = nil
            }
        case "over":
            // A finished 6×6 Pass & Play game, for the end-of-game screens: a strong player against
            // a random one, so the board fills with shapes and there is a clear winner.
            app.start(GameConfig(mode: .passAndPlay, boardSize: 6, timerSeconds: 0, players: Array(players.prefix(2))))
            if let session = app.activeGame {
                var rng = SplitMix64(seed: 7)
                while !session.isOver {
                    let strategy: CPUStrategy = session.game.moves.count % 2 == 0 ? .maxMinOptimal : .random
                    session.tap(strategy.chooseMove(in: session.game, using: &rng))
                }
            }
        case "server", "cnn":
            // Level 8 against the server's engine (needs `-backend local` and the docker stack, or production).
            app.start(GameConfig(mode: .cpu(.impossible), boardSize: 8, timerSeconds: 0, players: [SetupPlayer(id: 1, name: "Player 1", colorHex: Theme.playerColors[0])]))
            app.activeGame?.tap(Cell(row: 3, col: 3))
        default:
            app.start(GameConfig(mode: .cpu(.maxMin), boardSize: 8, timerSeconds: 0, players: [SetupPlayer(id: 1, name: "Player 1", colorHex: Theme.playerColors[0])]))
        }
        #endif
    }
}

/// Play · Learn · Profile. On iPad the tab bar sits at the top and can expand into a sidebar.
struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var playPath = NavigationPath()

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            Tab("Play", systemImage: "square.grid.2x2", value: AppTab.play) {
                NavigationStack(path: $playPath) {
                    HomeView()
                        .navigationDestination(for: PlayRoute.self) { route in
                            switch route {
                            case .play: PlayView()
                            case .online: PlayView(mode: .online, onlineTab: .quick)
                            case .stats: StatsView(backTitle: "Home")
                            }
                        }
                }
            }
            Tab("Learn", systemImage: "book", value: AppTab.learn) {
                NavigationStack(path: $app.learnPath) {
                    LearnHomeView()
                        .navigationDestination(for: LearnRoute.self) { route in
                            switch route {
                            case .rules: RulesView(backTitle: "Learn")
                            case .track(let id): PuzzleTrackView(trackID: id)
                            }
                        }
                }
            }
            Tab("Friends", systemImage: "person.2", value: AppTab.friends) {
                NavigationStack { FriendsView() }
            }
            .badge(app.social.badge)
            Tab("Profile", systemImage: "person", value: AppTab.profile) {
                NavigationStack { ProfileView() }
            }
        }
        .onChange(of: app.pendingPlayRoute, initial: true) { _, route in
            guard let route else { return }
            if playPath.isEmpty { playPath.append(route) }
            app.pendingPlayRoute = nil
        }
        .onChange(of: app.pendingRulesSection, initial: true) { _, section in
            // "How to play" from Home or a debug link: the rulebook is one level down in Learn.
            guard section != nil, app.learnPath.last != .rules else { return }
            app.learnPath = [.rules]
        }
        .onChange(of: app.account.profile?.id) { old, new in
            app.puzzles.accountChanged(from: old, to: new)
            app.social.accountChanged()
            if new != nil { Task { await app.push.refresh() } }
        }
        .overlay(alignment: .top) {
            if let invite = app.social.liveInvite, !app.isCovered {
                // On iPad the tab bar sits at the top: the prompt goes under it, not over it.
                LiveInvitePrompt(invite: invite).padding(.top, sizeClass == .regular ? 64 : 4)
            }
        }
        .animation(.easeOut(duration: 0.2), value: app.social.liveInvite?.id)
        .onChange(of: app.pendingPopToRoot) { _, pop in
            guard pop else { return }
            playPath = NavigationPath()
            app.pendingPopToRoot = false
        }
        .tabViewStyle(.sidebarAdaptable)
        .appBackground()
        .overlay(alignment: .bottom) { ToastOverlay(center: app.toasts) }
        .syncsMusic()
        .task {
            await app.accounts.restore()
            await app.puzzles.refresh()
            app.reminders.replan(solvedToday: app.puzzles.isDailySolvedToday)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // The inbox poll is also the presence heartbeat: it runs only while the app is in front.
            if phase == .active {
                app.social.activate()
                Task { await app.push.refresh() }
            } else {
                app.social.deactivate()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                app.activeGame?.saveNow()
                app.activeOnlineGame?.sceneDidEnterBackground()
                app.online.sceneDidEnterBackground()
            }
            guard phase == .active else { return }
            Task {
                await app.accounts.restore()
                await app.puzzles.flush()
                app.reminders.replan(solvedToday: app.puzzles.isDailySolvedToday)
            }
            app.activeOnlineGame?.sceneDidBecomeActive()
            app.online.sceneDidBecomeActive()
        }
        .onOpenURL { url in app.open(url) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { app.open(url) }
        }
        .sheet(item: $app.pendingPasswordReset) { reset in
            ResetPasswordView(token: reset.token)
                .environment(app)
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
        .sheet(item: $app.pendingEmailVerification) { verification in
            VerifyEmailView(token: verification.token)
                .environment(app)
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
        .sheet(item: $app.pendingFriendCode) { link in
            AddFriendSheet(code: link.code)
                .environment(app)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
        .sheet(isPresented: $app.pendingResendVerification) {
            ResendVerificationView(prefill: "")
                .environment(app)
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
        .fullScreenCover(isPresented: $app.isGamePresented, onDismiss: app.gameDismissed) {
            Group {
                if let online = app.activeOnlineGame {
                    GameView(session: online)
                } else if let session = app.activeGame {
                    GameView(session: session)
                }
            }
            .environment(app)
            .overlay(alignment: .bottom) { ToastOverlay(center: app.toasts) }
        }
        .fullScreenCover(item: $app.presentedPuzzle, onDismiss: app.coverDismissed) { route in
            PuzzleScreen(route: route)
                .environment(app)
                .overlay(alignment: .bottom) { ToastOverlay(center: app.toasts) }
        }
        .fullScreenCover(item: $app.presentedTurnGame, onDismiss: app.coverDismissed) { route in
            TurnBasedGameScreen(route: route, app: app)
                .environment(app)
                .overlay(alignment: .bottom) { ToastOverlay(center: app.toasts) }
        }
    }
}
