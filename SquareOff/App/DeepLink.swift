import Foundation

/// Every URL the app opens: the `squareoff://` scheme (OAuth return, invites, reset links) and
/// the universal links Apple routes here from square-off.com (`/guest/<code>`,
/// `/reset-password?token=…`). Parsing never trusts the host for the custom scheme beyond its
/// path, and ignores anything else.
nonisolated enum DeepLink: Equatable {
    /// `squareoff://join/<code>` or `https://<host>/guest/<code>`.
    case join(code: Int)
    /// `squareoff://reset-password?token=…` or `https://square-off.com/reset-password?token=…`.
    case passwordReset(token: String)
    /// `squareoff://verify-email?token=…` or `https://square-off.com/verify-email?token=…` (the
    /// sign-up confirmation email).
    case verifyEmail(token: String)
    /// `squareoff://auth?…`: consumed by the web auth session, nothing for the app to do.
    case authCallback(URL)
    /// `/puzzles`: the Learn tab.
    case puzzles
    /// `/puzzles/daily`, optionally `?date=YYYY-MM-DD` for a past daily.
    case dailyPuzzle(date: String?)
    /// `/puzzles/track/<track id>`.
    case puzzleTrack(id: String)
    /// `/puzzles/<puzzle id>`.
    case puzzle(id: String)
    /// `/game/<id>`: a turn-based game.
    case game(id: Int)
    /// `/friends`: the Friends tab.
    case friends
    /// `/friends/add/<code>`: an add-me link. Nothing is sent until the player confirms.
    case addFriend(code: String)

    static let scheme = OAuthCallback.scheme

    static func parse(_ url: URL) -> DeepLink? {
        let parts = url.pathComponents.filter { $0 != "/" }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let token = query.first { $0.name == "token" }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)

        if url.scheme == scheme {
            switch url.host() {
            case "auth": return .authCallback(url)
            case "join": return parts.last.flatMap(Int.init).map { .join(code: $0) }
            case "reset-password":
                if let token, !token.isEmpty { return .passwordReset(token: token) }
                return parts.first.map { .passwordReset(token: $0) }
            case "verify-email":
                if let token, !token.isEmpty { return .verifyEmail(token: token) }
                return parts.first.map { .verifyEmail(token: $0) }
            case "puzzles": return puzzleLink(parts, query: query)
            case "friends": return friendsLink(parts)
            case "game": return gameLink(parts)
            default: return nil
            }
        }
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        if let index = parts.firstIndex(of: "guest"), parts.indices.contains(index + 1), let code = Int(parts[index + 1]) {
            return .join(code: code)
        }
        if parts.first == "reset-password" {
            if let token, !token.isEmpty { return .passwordReset(token: token) }
            if parts.count > 1 { return .passwordReset(token: parts[1]) }
        }
        if parts.first == "verify-email" {
            if let token, !token.isEmpty { return .verifyEmail(token: token) }
            if parts.count > 1 { return .verifyEmail(token: parts[1]) }
        }
        if parts.first == "puzzles" { return puzzleLink(Array(parts.dropFirst()), query: query) }
        if parts.first == "friends" { return friendsLink(Array(parts.dropFirst())) }
        if parts.first == "game" { return gameLink(Array(parts.dropFirst())) }
        return nil
    }

    /// The part of a game link after `game`: one positive number.
    private static func gameLink(_ parts: [String]) -> DeepLink? {
        guard parts.count == 1, parts[0].allSatisfy(\.isNumber), let id = Int(parts[0]), id > 0 else { return nil }
        return .game(id: id)
    }

    /// The part of a friends link after `friends`: nothing, or `add/<code>`. Codes are 4 to 16
    /// letters and digits; they are upper-cased, as the server does.
    private static func friendsLink(_ parts: [String]) -> DeepLink? {
        guard let first = parts.first else { return .friends }
        guard first == "add", parts.count == 2 else { return nil }
        let code = parts[1].uppercased()
        guard (4...16).contains(code.count), code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return .addFriend(code: code)
    }

    /// The part of a puzzle link after `puzzles`: nothing, `daily`, `track/<id>` or a puzzle id.
    /// Ids are the server's (`^[a-z0-9-]{3,40}$`); anything else is not a link the app knows.
    private static func puzzleLink(_ parts: [String], query: [URLQueryItem]) -> DeepLink? {
        func isID(_ text: String) -> Bool {
            (3...40).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
        }
        guard let first = parts.first else { return .puzzles }
        switch first {
        case "daily":
            guard parts.count == 1 else { return nil }
            // A date that is not `YYYY-MM-DD` means today, as on the web.
            let date = query.first { $0.name == "date" }?.value
            let isDate = date.map { $0.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil } ?? false
            return .dailyPuzzle(date: isDate ? date : nil)
        case "track":
            guard parts.count == 2, isID(parts[1]) else { return nil }
            return .puzzleTrack(id: parts[1])
        default:
            guard parts.count == 1, isID(first) else { return nil }
            return .puzzle(id: first)
        }
    }
}

/// A password-reset token on its way to `ResetPasswordView` (identifiable for `.sheet(item:)`).
nonisolated struct ResetToken: Identifiable, Equatable {
    let token: String
    var id: String { token }
}

/// An email-verification token on its way to `VerifyEmailView`.
nonisolated struct VerifyToken: Identifiable, Equatable {
    let token: String
    var id: String { token }
}

/// Which sign-in sheet to open: log in, create an account, or the "check your email" state a
/// just-registered address is waiting in.
nonisolated enum SignInRoute: Identifiable, Equatable {
    case signIn
    case register
    case checkEmail(String)

    var id: String {
        switch self {
        case .signIn: "signIn"
        case .register: "register"
        case .checkEmail(let email): "checkEmail:\(email)"
        }
    }
}
