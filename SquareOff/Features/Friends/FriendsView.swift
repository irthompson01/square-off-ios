import SquareOffNet
import SwiftUI

/// The Friends tab: add a player by exact username or share an add-me link, answer requests,
/// see who is online, and remove, block or report.
struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var username = ""
    @State private var addError: String?
    @State private var isAdding = false
    @State private var copied = false
    @State private var confirmNewLink = false
    @State private var removing: Friend?
    @State private var blocking: PlayerSummary?
    @State private var reporting: PlayerSummary?
    @State private var challenging: PlayerSummary?
    @FocusState private var isUsernameFocused: Bool

    private var social: SocialCenter { app.social }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeading(title: "Friends", description: "Add the people you play with, see who is online and play them one move at a time.")
                if app.account.isSignedIn {
                    signedIn
                } else {
                    EmptyState(symbol: "person.2", title: "Sign in to use friends",
                               text: "Friends, invitations and who is online belong to an account. Puzzles and games work without one.") {
                        Button("Log in or sign up") {
                            app.pendingSignIn = .signIn
                            app.selectedTab = .profile
                        }
                        .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 672)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .appBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(app.account.profile?.id ?? "")|\(scenePhase == .active)") {
            guard scenePhase == .active, app.account.isSignedIn else { return }
            await social.loadFriendsTab()
        }
        .refreshable { await social.loadFriendsTab() }
        .alert("Create a new link?", isPresented: $confirmNewLink) {
            Button("Create new link") { run("Could not create a new link.", success: "New link created. The old one no longer works.") { try await social.rotateCode() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current add-me link stops working. Requests already sent are not affected.")
        }
        .alert("Remove \(removing?.card.username ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { friend in
            Button("Remove", role: .destructive) { run("Could not remove this friend.") { try await social.remove(friend) } }
            Button("Cancel", role: .cancel) {}
        } message: { friend in
            Text("\(friend.card.username) will not be told. You can send a new request later.")
        }
        .alert("Block \(blocking?.username ?? "")?", isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }), presenting: blocking) { card in
            Button("Block", role: .destructive) { run("Could not block this player.", success: "\(card.username) is blocked") { try await social.block(card) } }
            Button("Cancel", role: .cancel) {}
        } message: { card in
            Text("\(card.username) is removed from your friends and can no longer send you requests or challenges. Games in progress between you end. They are not told.")
        }
        .sheet(item: $challenging) { card in
            ChallengeSheet(opponent: card)
                .environment(app)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
        .sheet(item: $reporting) { card in
            ReportPlayerSheet(card: card)
                .environment(app)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.overlay)
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var signedIn: some View {
        addCard
        linkCard
        if let error = social.loadError {
            AlertBox(.danger, title: "Could not load your friends", message: error) {
                Button("Try again") { Task { await social.loadFriendsTab() } }
                    .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    .padding(.top, 4)
            }
        }
        let invites = social.inbox.challenges.filter(\.isLive)
        if !invites.isEmpty {
            section("Invitations") {
                ForEach(invites) { invite in
                    row(invite.from, online: true, detail: "Live game, \(invite.boardSize)×\(invite.boardSize), in their room now") {
                        Button("Join") { app.join(invite) }
                            .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                        Button("Decline") { Task { await social.declineInvite(invite) } }
                            .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                    }
                }
            }
        }
        TurnBasedGamesSections()
        if !social.friends.incoming.isEmpty || !social.friends.outgoing.isEmpty {
            section("Requests") {
                ForEach(social.friends.incoming) { request in
                    row(request.from, detail: "Wants to be friends") {
                        Button("Accept") { run("Could not accept the request.", success: "You and \(request.from.username) are now friends") { try await social.accept(request) } }
                            .buttonStyle(PrimaryButtonStyle(fullWidth: false))
                        Button("Decline") { run("Could not decline the request.", success: "Request declined") { try await social.decline(request) } }
                            .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                    }
                }
                ForEach(social.friends.outgoing) { request in
                    row(request.to, detail: "Waiting for them") {
                        Button("Cancel") { run("Could not cancel the request.") { try await social.cancel(request) } }
                            .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    }
                }
            }
        }
        section("Your friends (\(social.friends.friends.count))") {
            if social.friends.friends.isEmpty {
                if social.hasLoaded {
                    EmptyState(symbol: "person.2", title: "No friends yet", text: "Add someone by their username, or send them your add-me link.")
                } else if social.loadError == nil {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 12) {
                            SkeletonBar(width: 32, height: 32)
                            SkeletonBar(width: 140)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                }
            } else {
                ForEach(social.friendsOnlineFirst) { friend in
                    row(friend.card, online: social.isOnline(friend.id), showsPresence: true) {
                        Button("Challenge") { challenging = friend.card }
                            .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                        Menu {
                            Button("Remove friend", systemImage: "person.badge.minus") { removing = friend }
                            Button("Block", systemImage: "hand.raised") { blocking = friend.card }
                            Button("Report", systemImage: "flag") { reporting = friend.card }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.foregroundSecondary)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("More for \(friend.card.username)")
                    }
                }
            }
        }
        if !social.blocks.isEmpty {
            section("Blocked") {
                ForEach(social.blocks) { player in
                    row(player.card) {
                        Button("Unblock") { run("Could not unblock this player.", success: "\(player.card.username) is unblocked") { try await social.unblock(player) } }
                            .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    }
                }
            }
        }
    }

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField(label: "Add by username", error: addError) {
                TextField("Their exact username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .submitLabel(.send)
                    .focused($isUsernameFocused)
                    .foregroundStyle(Theme.foreground)
                    .onSubmit(sendRequest)
                    .onChange(of: username) { _, new in
                        if new.count > 32 { username = String(new.prefix(32)) }
                        addError = nil
                    }
            }
            Button(action: sendRequest) {
                PendingLabel(title: "Send request", pendingTitle: "Sending…", symbol: "person.badge.plus", isPending: isAdding)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isAdding || username.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(16)
        .card()
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Your add-me link")
            Text("Anyone with this link can send you a request. You still choose whether to accept it.")
                .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let link = app.friendLink(for: social.code) {
                HStack(spacing: 8) {
                    ShareLink(item: link) { Label("Share link", systemImage: "square.and.arrow.up") }
                        .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    Button {
                        UIPasteboard.general.url = link
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    } label: { Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                    Spacer(minLength: 0)
                    Button("New link") { confirmNewLink = true }
                        .buttonStyle(TertiaryButtonStyle(small: true, fullWidth: false))
                }
            } else {
                SkeletonBar(width: 180, height: 36)
            }
        }
        .padding(16)
        .card()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title)
            VStack(spacing: 8) { content() }
        }
    }

    private func row<Trailing: View>(_ card: PlayerSummary, online: Bool = false, showsPresence: Bool = false, detail: String? = nil,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            PlayerLabel(card: card, isOnline: online, showsPresence: showsPresence, detail: detail)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .card(radius: 12)
    }

    // MARK: Actions

    private func sendRequest() {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !isAdding else { return }
        isAdding = true
        addError = nil
        Task {
            defer { isAdding = false }
            do {
                let message = try await social.add(username: name)
                username = ""
                isUsernameFocused = false
                app.toasts.success(message)
            } catch {
                addError = SocialCenter.message(for: error, fallback: "Could not send the request.")
            }
        }
    }

    /// Runs one action; a refusal shows as a toast in the web's words.
    private func run(_ fallback: String, success: String? = nil, _ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
                if let success { app.toasts.success(success) }
            } catch {
                app.toasts.danger(SocialCenter.message(for: error, fallback: fallback))
            }
        }
    }
}

/// A player in a list: coloured initial, handle, optional display name, and a presence dot for
/// friends (green when online, grey otherwise).
struct PlayerLabel: View {
    let card: PlayerSummary
    var isOnline = false
    var showsPresence = false
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Text(String(card.username.prefix(1)).uppercased())
                    .font(Theme.display(14, relativeTo: .subheadline))
                    .foregroundStyle(Color.isLight(hex: card.color) ? Color.black.opacity(0.78) : .white)
                    .frame(width: 32, height: 32)
                    .background(Color(hex: card.color), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                if showsPresence {
                    Circle()
                        .fill(isOnline ? Theme.success : Theme.muted)
                        .frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Theme.surface, lineWidth: 2))
                        .offset(x: 2, y: 2)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(card.username).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.foreground).lineLimit(1)
                if let line = detail ?? card.displayName {
                    Text(line).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(showsPresence ? (isOnline ? "Online" : "Offline") : "")
    }
}

/// Report a player: a reason and an optional note. The report goes to the admins.
struct ReportPlayerSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let card: PlayerSummary
    @State private var reason: ReportReason = .harassment
    @State private var note = ""
    @State private var isSending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Report \(card.username)", symbol: "flag", isCloseDisabled: isSending) { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("The report goes to the Square Off admins. The player is not told who sent it.")
                        .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 0) {
                        ForEach(ReportReason.allCases) { option in
                            Button { reason = option } label: {
                                HStack {
                                    Text(option.title).font(.subheadline).foregroundStyle(Theme.foreground)
                                    Spacer()
                                    Image(systemName: reason == option ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(reason == option ? Theme.link : Theme.muted)
                                }
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(reason == option ? .isSelected : [])
                            if option != ReportReason.allCases.last { Theme.separator.frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .card(radius: 12)
                    LabeledField(label: "What happened? (optional)", error: error) {
                        TextField("A few words help us act on it", text: $note, axis: .vertical)
                            .lineLimit(3...6)
                            .foregroundStyle(Theme.foreground)
                            .padding(.vertical, 10)
                    }
                    Button(action: send) {
                        PendingLabel(title: "Send report", pendingTitle: "Sending…", symbol: "paperplane", isPending: isSending)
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

    private func send() {
        isSending = true
        error = nil
        Task {
            defer { isSending = false }
            do {
                try await app.social.report(card, reason: reason, note: note)
                app.toasts.success("Report sent. Thank you.")
                dismiss()
            } catch let failure {
                error = SocialCenter.message(for: failure, fallback: "Could not send the report.")
            }
        }
    }
}

/// An add-me link was opened (`/friends/add/<code>`): say whose it is and ask before sending
/// anything. Nothing reaches the other player until "Send request" is tapped.
struct AddFriendSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let code: String
    @State private var phase: Phase = .loading
    @State private var isSending = false
    @State private var error: String?

    private enum Phase {
        case loading
        case signedOut
        case found(FriendCodeOwner)
        case notFound
        case failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: "Add a friend", symbol: "person.badge.plus", isCloseDisabled: isSending) { dismiss() }
            VStack(alignment: .leading, spacing: 16) {
                switch phase {
                case .loading:
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking up the link").font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                    }
                case .signedOut:
                    AlertBox(.accent, title: "Sign in to add friends", message: "Log in or create an account, then open the link again.")
                    Button("Log in or sign up") {
                        dismiss()
                        app.pendingSignIn = .signIn
                        app.selectedTab = .profile
                    }
                    .buttonStyle(PrimaryButtonStyle())
                case .notFound:
                    AlertBox(.warning, title: "Link not found", message: "This add-me link is no longer valid. Ask your friend for a new one.")
                    Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                case .failed(let text):
                    AlertBox(.danger, title: "Could not open the link", message: text)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                case .found(let owner):
                    PlayerLabel(card: owner.card).padding(12).frame(maxWidth: .infinity, alignment: .leading).card(radius: 12)
                    if owner.isSelf {
                        Text("This is your own link. Share it with someone you want to play.")
                            .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    } else if owner.alreadyFriends {
                        Text("You are already friends with \(owner.card.username).")
                            .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                        Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Text("Send \(owner.card.username) a friend request? They will see your username and can accept or decline.")
                            .font(.subheadline).foregroundStyle(Theme.foregroundSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let error { AlertBox(.danger, message: error) }
                        Button(action: send) {
                            PendingLabel(title: "Send request", pendingTitle: "Sending…", symbol: "person.badge.plus", isPending: isSending)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(isSending)
                        Button("Not now") { dismiss() }
                            .buttonStyle(TertiaryButtonStyle())
                            .disabled(isSending)
                    }
                }
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .task(id: app.account.profile?.id) { await load() }
    }

    private func load() async {
        await app.accounts.restore()
        guard app.account.isSignedIn else {
            phase = .signedOut
            return
        }
        phase = .loading
        do {
            phase = .found(try await app.social.owner(ofCode: code))
        } catch let failure as APIError where failure.status == 404 {
            phase = .notFound
        } catch let failure {
            phase = .failed(SocialCenter.message(for: failure, fallback: "Check your connection and try again."))
        }
    }

    private func send() {
        isSending = true
        error = nil
        Task {
            defer { isSending = false }
            do {
                let message = try await app.social.add(code: code)
                app.toasts.success(message)
                dismiss()
                app.selectedTab = .friends
            } catch let failure {
                error = SocialCenter.message(for: failure, fallback: "Could not send the request.")
            }
        }
    }
}

/// A friend is hosting a room and invites this player in: a bar over the app with Join and a
/// way to wave it off. Hidden while a game or a puzzle covers the screen.
struct LiveInvitePrompt: View {
    @Environment(AppModel.self) private var app
    let invite: Inbox.ChallengeEntry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "gamecontroller.fill").foregroundStyle(Theme.link)
            (Text(invite.from.username).fontWeight(.semibold) + Text(" invites you to a live \(invite.boardSize)×\(invite.boardSize) game."))
                .font(.subheadline)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Join") { app.join(invite) }
                .buttonStyle(PrimaryButtonStyle(fullWidth: false))
            GhostIconButton(symbol: "xmark", label: "Decline invitation", size: 36) {
                Task { await app.social.declineInvite(invite) }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background(Theme.overlay, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.6)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .padding(.horizontal, 12)
        .frame(maxWidth: 560)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

/// In the host's waiting room: friends to invite, those online first.
struct InviteFriendsSection: View {
    @Environment(AppModel.self) private var app
    let roomCode: Int

    var body: some View {
        let social = app.social
        if app.account.isSignedIn, !social.friends.friends.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Invite friends")
                ForEach(social.friendsOnlineFirst) { friend in
                    HStack(spacing: 10) {
                        PlayerLabel(card: friend.card, isOnline: social.isOnline(friend.id), showsPresence: true)
                        Spacer(minLength: 4)
                        if social.invitedToRoom.contains(friend.id) {
                            Chip(text: "Invited", style: .success, symbol: "checkmark")
                        } else {
                            Button("Invite") { invite(friend) }
                                .buttonStyle(SecondaryButtonStyle(small: true, fullWidth: false))
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 8)
                    .padding(.vertical, 8)
                    .card(radius: 12)
                }
            }
        }
    }

    private func invite(_ friend: Friend) {
        Task {
            do {
                try await app.social.invite(friend, toRoom: roomCode)
                app.toasts.success("Invite sent to \(friend.card.username)")
            } catch {
                app.toasts.danger(SocialCenter.message(for: error, fallback: "Could not send the invite."))
            }
        }
    }
}
