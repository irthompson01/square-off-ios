import Foundation
import Observation
import SquareOffNet
import UIKit
import UserNotifications

/// The parts of the system the push flow touches (faked in tests).
nonisolated protocol PushSystem: Sendable {
    /// `nil` when the player has not been asked yet, else whether alerts are allowed.
    func authorization() async -> Bool?
    /// Shows the system prompt; true when the player allows notifications.
    func requestAuthorization() async -> Bool
    /// Asks Apple for this device's token; it arrives through the app delegate.
    func registerForRemoteNotifications() async
    func setBadge(_ count: Int) async
}

/// Push notifications for friends and turn-based games. The player is asked the first time a
/// challenge is sent or accepted, never at launch. The device token is registered for the
/// signed-in account and removed before that account signs out, because logging out on the
/// server leaves tokens in place.
@Observable
final class PushCenter {
    nonisolated static let tokenKey = "pushDeviceToken"
    nonisolated static let registeredUserKey = "pushRegisteredUser"

    /// This device's token as lowercase hex, once Apple has issued one.
    private(set) var token: String?
    /// False when the player has refused notifications (shown next to the switches).
    private(set) var isDenied = false

    private let api: () -> any SquareOffAPI
    private let userID: () -> String?
    private let system: any PushSystem
    private let defaults: UserDefaults
    let environment: DeviceRegistration.Environment

    init(api: @escaping () -> any SquareOffAPI, userID: @escaping () -> String?, system: any PushSystem = SystemPush(),
         defaults: UserDefaults = .standard, environment: DeviceRegistration.Environment = PushCenter.buildEnvironment) {
        self.api = api
        self.userID = userID
        self.system = system
        self.defaults = defaults
        self.environment = environment
        token = defaults.string(forKey: Self.tokenKey)
    }

    /// Development builds get sandbox tokens; TestFlight and the App Store get production ones.
    nonisolated static var buildEnvironment: DeviceRegistration.Environment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }

    /// The app came forward: if notifications are already allowed, refresh the token.
    func refresh() async {
        guard userID() != nil else { return }
        let allowed = await system.authorization()
        isDenied = allowed == false
        if allowed == true { await system.registerForRemoteNotifications() }
        await sync()
    }

    /// Called when a challenge is sent or accepted, or a move is played: asks once, then registers.
    func requestIfNeeded() async {
        guard userID() != nil else { return }
        switch await system.authorization() {
        case .some(true):
            await system.registerForRemoteNotifications()
        case .some(false):
            isDenied = true
        case .none:
            let allowed = await system.requestAuthorization()
            isDenied = !allowed
            if allowed { await system.registerForRemoteNotifications() }
        }
        await sync()
    }

    /// Apple issued (or re-issued) the token.
    func didRegister(deviceToken: Data) async {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        if hex != token {
            token = hex
            defaults.set(hex, forKey: Self.tokenKey)
            defaults.removeObject(forKey: Self.registeredUserKey)
        }
        await sync()
    }

    /// Makes sure the server has this token for the signed-in account. One call per account and
    /// token; the route allows 30 an hour.
    func sync() async {
        guard let token, let user = userID() else { return }
        let key = "\(user)|\(token)"
        guard defaults.string(forKey: Self.registeredUserKey) != key else { return }
        do {
            try await api().registerDevice(DeviceRegistration(token: token, environment: environment))
            defaults.set(key, forKey: Self.registeredUserKey)
        } catch {
            // Offline or refused: tried again the next time the app comes forward.
        }
    }

    /// Before the account signs out: this device stops receiving its notifications.
    func willSignOut() async {
        defaults.removeObject(forKey: Self.registeredUserKey)
        await system.setBadge(0)
        guard let token, userID() != nil else { return }
        try? await api().unregisterDevice(token: token)
    }

    func setBadge(_ count: Int) {
        Task { await system.setBadge(count) }
    }
}

/// The real thing.
nonisolated struct SystemPush: PushSystem {
    func authorization() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        case .denied: false
        default: nil
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func registerForRemoteNotifications() async {
        await MainActor.run { UIApplication.shared.registerForRemoteNotifications() }
    }

    func setBadge(_ count: Int) async {
        try? await UNUserNotificationCenter.current().setBadgeCount(max(0, count))
    }
}

/// Receives the device token from UIKit (SwiftUI has no hook for it) and hands it on.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Set by the app at launch.
    static var onDeviceToken: ((Data) -> Void)?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Self.onDeviceToken?(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No token (no network, or a build without the push entitlement): the app works without it.
    }
}

/// What a push from the server asks for when tapped. The payload carries a `type` and ids; the
/// `url` in it follows the server's settings, so it is not used for routing.
nonisolated enum PushRoute: Equatable {
    case friends
    case game(Int)
    case daily

    init?(_ info: [String: String]) {
        if info[DailyReminder.routeKey] == DailyReminder.dailyRoute {
            self = .daily
            return
        }
        switch info["type"] {
        case "friend_request", "challenge":
            self = .friends
        case "challenge_accepted", "your_move", "deadline_reminder", "game_over":
            guard let id = info["game_id"].flatMap(Int.init) else {
                self = .friends
                return
            }
            self = .game(id)
        default:
            return nil
        }
    }
}
