import Foundation
import Observation
import SquareOffNet

struct AppleNativeCredential: Sendable {
    let identityToken: String
    let authorizationCode: String?
    let fullName: String?
    /// The raw nonce whose SHA-256 was handed to Apple.
    let rawNonce: String

    static let mock = AppleNativeCredential(identityToken: "mock-identity-token", authorizationCode: nil, fullName: "Demo Player", rawNonce: "mock-nonce")
}

enum AuthError: LocalizedError, Equatable {
    case invalidCredentials
    case alreadyRegistered
    case tooManyAttempts
    case unreachable
    case appleNoEmail
    case cancelled
    /// 401/403 `account_disabled`: an admin deactivated the account.
    case accountDisabled
    /// `POST /password/reset` refused the token (`reset_token_invalid` / `reset_token_expired`).
    case resetLinkInvalid
    /// 422 from a password endpoint, with the server's reason.
    case weakPassword(String)
    /// 403 `email_unverified`: a password account whose emailed link hasn't been opened yet.
    case emailUnverified
    /// 400 `captcha_failed` / 503 `captcha_unavailable` from `/register` (Cloudflare Turnstile).
    case captchaFailed
    case captchaUnavailable
    /// 400 `email_domain_blocked` (disposable address) / `email_domain_unreachable` (no mail server).
    case emailDomainBlocked
    case emailDomainUnreachable
    /// `POST /verify-email` refused the token.
    case verifyLinkExpired
    case verifyLinkInvalid
    /// 401 `account_required`: a guest session on a route that needs an account.
    case signInRequired
    /// 422 outside the password routes, with the server's reason.
    case invalidInput(String)
    case server(status: Int)
    /// A provider sign-in that came back with `?error=<code>` (web `oauth-errors.ts` wording).
    case oauth(String)

    var errorDescription: String? {
        switch self {
        case .oauth(let message): message
        case .invalidCredentials: "Wrong email/username or password."
        case .alreadyRegistered: "That username or email is already taken."
        case .tooManyAttempts: "Too many attempts. Try again in a minute."
        case .unreachable: "Can't reach the server. Check your connection and try again."
        case .appleNoEmail: "Apple didn't share an email for this account. Remove Square Off under Settings › Apple ID › Sign in with Apple and try again."
        case .cancelled: "Sign-in cancelled."
        case .accountDisabled: "This account has been disabled. Contact support if you think this is a mistake."
        case .resetLinkInvalid: "This reset link is invalid or has expired. Request a new one."
        case .weakPassword(let reason): reason
        case .emailUnverified: "Verify your email first. We sent you a link."
        case .captchaFailed: "The anti-bot check didn't pass. Try again."
        case .captchaUnavailable: "The anti-bot check is unavailable right now. Try again in a minute."
        case .emailDomainBlocked: "Please use a non-disposable email address."
        case .emailDomainUnreachable: "We can't deliver email to that domain."
        case .verifyLinkExpired: "This verification link has expired. Request a new one below."
        case .verifyLinkInvalid: "This verification link is invalid or was already used. Request a new one below."
        case .signInRequired: "Log in to continue."
        case .invalidInput(let reason): reason
        case .server(let status): "Sign-in failed (HTTP \(status))."
        }
    }

    static func wrap(_ error: Error) -> AuthError {
        if let auth = error as? AuthError { return auth }
        if let api = error as? APIError {
            switch api {
            case .http(let status, let body):
                if (status == 401 || status == 403), body.contains(SessionEndReason.disabled.rawValue) { return .accountDisabled }
                switch api.detail {
                case "email_unverified": return .emailUnverified
                case "captcha_failed": return .captchaFailed
                case "captcha_unavailable": return .captchaUnavailable
                case "email_domain_blocked": return .emailDomainBlocked
                case "email_domain_unreachable": return .emailDomainUnreachable
                case "verify_token_expired": return .verifyLinkExpired
                case "verify_token_invalid": return .verifyLinkInvalid
                case "already_registered": return .alreadyRegistered
                case APIError.accountRequiredCode: return .signInRequired
                default: break
                }
                if status == 400, body.contains("reset_token_") { return .resetLinkInvalid }
                if status == 422, body.contains("new_password") || body.contains("characters") {
                    return .weakPassword(api.detail ?? "Choose a longer password.")
                }
                if status == 422 { return .invalidInput(api.detail ?? "Check the form and try again.") }
                if status == 401 { return .invalidCredentials }
                if status == 429 { return .tooManyAttempts }
                if status == 409, body.contains("apple_no_email") { return .appleNoEmail }
                if (400...422).contains(status), body.lowercased().contains("already") { return .alreadyRegistered }
                return .server(status: status)
            case .timeout, .invalidResponse: return .unreachable
            }
        }
        if error is URLError { return .unreachable }
        return .server(status: 0)
    }
}

/// The signed-in or guest state for the current backend, restored from the stored token at
/// launch and on every return to the foreground.
@MainActor
@Observable
final class AccountStore {
    private(set) var account: Account = .guest(nil)
    private(set) var isRestoring = false
    /// The last restore could not reach the server (offline, 5xx): `account` is whatever was
    /// known before, and the stored user token is kept for the next try.
    private(set) var lastRestoreFailed = false
    /// Games the device's guest session had played that the last sign-in brought onto the
    /// account; nil when there was no guest, the server predates the claim, or the claim failed.
    private(set) var lastClaimedGames: Int?

    /// The "Logged in" toast's second line.
    var signInToastDescription: String {
        guard let claimed = lastClaimedGames, claimed > 0 else { return "Welcome back." }
        return claimed == 1
            ? "The game you played here as a guest is now in your account."
            : "\(claimed) games you played here as a guest are now in your account."
    }
    private var backend: Backend
    /// Told once per token when the server ends the session (revoked, disabled, expired).
    var onSessionEnded: ((SessionEndReason) -> Void)?
    /// Runs at the start of `signOut()`, before the session is given up.
    var beforeSignOut: (() async -> Void)?

    init(backend: Backend) {
        self.backend = backend
        account = .guest(backend.identity.guest)
        listen(to: backend)
    }

    func attach(_ backend: Backend) {
        self.backend = backend
        account = .guest(backend.identity.guest)
        listen(to: backend)
    }

    private func listen(to backend: Backend) {
        backend.sessions.onEnded = { [weak self] reason in self?.sessionEnded(reason) }
    }

    /// A 401 with a session code from any request: drop the token, fall back to the device
    /// guest and tell the app once. Later 401s for the same (now cleared) token are ignored.
    func sessionEnded(_ reason: SessionEndReason) {
        guard backend.tokenStore.accessToken() != nil else { return }
        backend.tokenStore.clear()
        account = .guest(backend.identity.guest)
        onSessionEnded?(reason)
        Task { await becomeGuest() }
    }

    /// Token → `/check-auth` → `/profile`. An expired token is dropped without a round-trip;
    /// a network error keeps the token for the next try but leaves the account as guest.
    /// Without a usable user token the device's guest session is made sure of instead (minted
    /// on a fresh install, renewed when its token is getting old).
    /// Launch, foreground and after a 403: confirm the stored token or fall back to a guest.
    /// Concurrent callers share one pass, and `ensureIdentity()` waits for it so a room opened
    /// right after launch doesn't mint a guest while a user token is still being checked.
    func restore() async {
        if let restoreTask { await restoreTask.value; return }
        let task = Task { await performRestore() }
        restoreTask = task
        await task.value
        restoreTask = nil
    }

    private var restoreTask: Task<Void, Never>?

    private func performRestore() async {
        isRestoring = true
        defer { isRestoring = false }
        guard let token = backend.tokenStore.accessToken() else {
            await becomeGuest()
            return
        }
        if JWT.isExpired(token) {
            backend.tokenStore.clear()
            await becomeGuest()
            return
        }
        do {
            guard try await backend.api.checkAuth() else {
                backend.tokenStore.clear()
                lastRestoreFailed = false
                await becomeGuest()
                return
            }
            account = .signedIn(try await backend.api.profile())
            lastRestoreFailed = false
        } catch {
            if let api = error as? APIError, api.isUnauthorized {
                backend.tokenStore.clear()
                lastRestoreFailed = false
                await becomeGuest()
                return
            }
            // Offline or a server error: keep what was known (a signed-in profile stays signed
            // in), keep the token, and don't mint a guest while a user token exists.
            lastRestoreFailed = true
        }
    }

    /// Guest state: the cached identity at once, then the session confirmed with the server.
    /// Failures are silent; the next player call recovers on its own (`RESTClient`).
    private func becomeGuest() async {
        account = .guest(backend.identity.guest)
        if let guest = try? await backend.identity.ensureGuest() { account = .guest(guest) }
    }

    func signIn(emailOrUsername: String, password: String) async throws {
        do {
            let login = try await backend.api.login(LoginRequest(emailOrUsername: emailOrUsername, password: password))
            try await adopt(token: login.accessToken, claimedGames: login.claimedGames)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// Creates the account. Since the 2026-11 server it comes back pending
    /// (`verificationRequired`) with no token: the caller shows "Check your email" and the user
    /// logs in after opening the link. An older server answers without the flag; log in then.
    @discardableResult
    func register(username: String, email: String, password: String, turnstileToken: String? = nil) async throws -> RegisterResponse {
        do {
            return try await backend.api.register(RegisterRequest(username: username, email: email, password: password, turnstileToken: turnstileToken))
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// Redeems the emailed verification token (`POST /verify-email`).
    func verifyEmail(token: String) async throws -> VerifyEmailResponse {
        do {
            return try await backend.api.verifyEmail(token: token)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// `POST /verify-email/resend`: the same answer whether or not the address has a pending account.
    func resendVerification(email: String) async throws {
        do {
            _ = try await backend.api.resendVerification(email: email)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    func signInWithApple(_ credential: AppleNativeCredential) async throws {
        do {
            let login = try await backend.api.appleNativeLogin(AppleNativeLoginRequest(
                identityToken: credential.identityToken, nonce: credential.rawNonce,
                authorizationCode: credential.authorizationCode, fullName: credential.fullName))
            try await adopt(token: login.accessToken, claimedGames: login.claimedGames)
            defaults.set(true, forKey: Self.signedInWithAppleKey)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// Whether this device's session came from Sign in with Apple (deletion then re-authorises
    /// so the server can revoke the Apple session).
    static let signedInWithAppleKey = "signedInWithApple"
    private var defaults: UserDefaults { .standard }
    var signedInWithApple: Bool { defaults.bool(forKey: Self.signedInWithAppleKey) }

    /// `POST /account/delete`, then the same local clean-up as signing out. `appleAuthorizationCode`
    /// is the fresh code from `AppleReauthorizer`, when the account is an Apple one and the
    /// prompt succeeded; the server deletes either way.
    func deleteAccount(appleAuthorizationCode: String? = nil) async throws {
        do {
            _ = try await backend.api.deleteAccount(AccountDeleteRequest(appleAuthorizationCode: appleAuthorizationCode))
        } catch {
            throw AuthError.wrap(error)
        }
        backend.tokenStore.clear()
        defaults.removeObject(forKey: Self.signedInWithAppleKey)
        await becomeGuest()
    }

    func requestPasswordReset(email: String) async throws {
        do {
            _ = try await backend.api.requestPasswordReset(email: email)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    func resetPassword(token: String, newPassword: String) async throws {
        do {
            _ = try await backend.api.resetPassword(token: token, newPassword: newPassword)
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// `authenticate` opens the provider's page and returns the `squareoff://auth?token=…`
    /// callback. The mock returns that callback URL directly, so no browser is needed.
    func signInWithProvider(_ provider: OAuthProvider, authenticate: (URL, String) async throws -> URL) async throws {
        let login: OAuthLoginResponse
        do {
            login = try await backend.api.oauthLoginURL(provider, client: .ios)
        } catch {
            throw AuthError.wrap(error)
        }
        let callback = login.url.scheme == OAuthCallback.scheme ? login.url : try await authenticate(login.url, OAuthCallback.scheme)
        if let code = OAuthCallback.errorCode(from: callback) {
            if code.hasSuffix("cancelled") || code.hasSuffix("canceled") { throw AuthError.cancelled }
            throw AuthError.oauth(OAuthCallback.message(for: code))
        }
        guard let token = OAuthCallback.token(from: callback) else { throw AuthError.server(status: 0) }
        try await adopt(token: token, claimedGames: OAuthCallback.claimedGames(from: callback))
    }

    /// `username` and `publicName` go out only when given: a handle change starts a 30-day
    /// cooldown, so the caller passes it only when it really changed.
    func updateProfile(firstName: String?, lastName: String?, colorHex: String?, username: String? = nil,
                       publicName: String? = nil) async throws {
        do {
            try await backend.api.updateProfile(ProfileUpdateRequest(firstName: firstName, lastName: lastName, color: colorHex,
                                                                     username: username, publicName: publicName))
            account = .signedIn(try await backend.api.profile())   // PATCH answers a different shape
        } catch let error as APIError where Self.handleRefusals.contains(error.detail ?? "") {
            throw AuthError.invalidInput(SocialCenter.message(for: error, fallback: "Check the form and try again."))
        } catch {
            throw AuthError.wrap(error)
        }
    }

    /// Refusals of a handle or display-name change, shown in the web client's words.
    private static let handleRefusals: Set<String> = [
        "username_taken", "username_change_too_soon", "username_invalid", "username_blocked", "display_name_invalid",
    ]

    /// Logs the account out; the device keeps playing on its guest session (reused when its
    /// token is still fresh, minted again otherwise).
    func signOut() async {
        // While the token still works: this device stops getting the account's notifications.
        await beforeSignOut?()
        try? await backend.api.logout()
        backend.tokenStore.clear()
        defaults.removeObject(forKey: Self.signedInWithAppleKey)
        await becomeGuest()
    }

    /// The identity to play online or record games with; creates the guest row on first use.
    func ensureIdentity() async throws -> Identity {
        if let restoreTask { await restoreTask.value }
        if let identity = account.identity { return identity }
        // A user token we couldn't confirm: minting a guest now would get 409 from the server.
        if lastRestoreFailed, backend.tokenStore.accessToken() != nil { throw AuthError.unreachable }
        let guest = try await backend.identity.ensureGuest(name: "Guest", colorHex: Theme.playerColors[0])
        account = .guest(guest)
        return Identity(playerID: guest.playerID, displayName: guest.name, colorHex: guest.colorHex)
    }

    /// Stores the user token and loads the profile; then the device's guest history follows
    /// the account. `claimedGames` is what the sign-in route itself claimed (it saw the guest
    /// Bearer); without it the explicit `POST /account/claim-guest` runs. Best effort either
    /// way: an older server (404), an expired guest token or a guest claimed elsewhere leaves
    /// the guest in place for a later try and never fails the sign-in.
    private func adopt(token: String?, claimedGames inline: Int? = nil) async throws {
        guard let token, !token.isEmpty else { throw AuthError.server(status: 0) }
        try backend.tokenStore.store(token)
        do {
            account = .signedIn(try await backend.api.profile())
        } catch {
            backend.tokenStore.clear()
            throw AuthError.wrap(error)
        }
        await claimGuestHistory(inline: inline)
    }

    private func claimGuestHistory(inline: Int?) async {
        lastClaimedGames = nil
        guard let guestToken = backend.identity.guestToken else {
            lastClaimedGames = inline
            return
        }
        if let inline {
            // The server already moved the games and retired the guest; forget it here too so
            // signing out later mints a fresh one instead of tripping over a revoked token.
            lastClaimedGames = inline
            backend.identity.reset()
            return
        }
        do {
            let result = try await backend.api.claimGuest(ClaimGuestRequest(guestToken: guestToken))
            lastClaimedGames = result.claimedGames
            backend.identity.reset()
        } catch {
            #if DEBUG
            print("[AccountStore] guest claim skipped: \((error as? APIError)?.detail ?? error.localizedDescription)")
            #endif
        }
    }
}

/// `squareoff://auth?token=<jwt>`: the OAuth return for the app. Swapping to a one-time code
/// later only changes `token(from:)`.
nonisolated enum OAuthCallback {
    static let scheme = "squareoff"

    static func token(from url: URL) -> String? {
        guard url.scheme == scheme, url.host() == "auth" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "token" }?.value
    }

    /// `&claimed_games=<n>` on a success callback: the server claimed the guest kept in its
    /// OAuth state (the browser session carried no Bearer, so the app cannot do it afterwards).
    static func claimedGames(from url: URL) -> Int? {
        guard url.scheme == scheme, url.host() == "auth" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "claimed_games" }?.value.flatMap(Int.init)
    }

    /// `squareoff://auth?error=<code>` (the web receives `?oauth_error=<code>`).
    static func errorCode(from url: URL) -> String? {
        guard url.scheme == scheme, url.host() == "auth" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "error" || $0.name == "oauth_error" }?.value
    }

    /// The web's `oauth-errors.ts` table.
    static func message(for code: String) -> String {
        let parts = code.split(separator: "_", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return "Sign-in failed. Please try again." }
        let provider: String
        switch parts[0] {
        case "apple": provider = "Apple"
        case "google": provider = "Google"
        case "github": provider = "GitHub"
        default: return "Sign-in failed. Please try again."
        }
        switch parts[1] {
        case "cancelled", "canceled": return "\(provider) sign-in was cancelled."
        case "expired": return "Your \(provider) sign-in session expired. Please try again."
        case "failed": return "\(provider) sign-in failed. Please try again."
        case "no_email" where provider == "Apple":
            return "Apple didn't share an email for this account. Remove Square Off under Apple ID › Sign in with Apple, then try again."
        default: return "Sign-in failed. Please try again."
        }
    }
}
