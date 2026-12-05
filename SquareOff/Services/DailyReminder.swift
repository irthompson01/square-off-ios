import Foundation
import Observation
import UserNotifications

/// One local notification to schedule.
nonisolated struct ReminderRequest: Equatable, Sendable {
    let id: String
    let title: String
    let body: String
    let fireDate: Date
}

/// The part of `UNUserNotificationCenter` the reminder needs (faked in tests).
nonisolated protocol ReminderScheduling: Sendable {
    /// Asks for permission if it was never asked; true when notifications may be shown.
    func requestAuthorization() async -> Bool
    /// Removes every pending request whose id starts with `prefix`, then adds `requests`.
    func replace(prefix: String, with requests: [ReminderRequest]) async
}

/// When the reminder fires. Pure, so the rule is testable without the notification centre.
nonisolated enum DailyReminderPlan {
    /// One time per day for the next `days` days, starting today if the time has not passed and
    /// today's puzzle is not solved yet, otherwise tomorrow.
    static func fireDates(now: Date, minutes: Int, solvedToday: Bool, days: Int = 7, calendar: Calendar = .current) -> [Date] {
        let startOfToday = calendar.startOfDay(for: now)
        var dates: [Date] = []
        var offset = 0
        while dates.count < days, offset < days + 2 {
            defer { offset += 1 }
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                  let fire = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) else { continue }
            if offset == 0, solvedToday || fire <= now { continue }
            dates.append(fire)
        }
        return dates
    }
}

/// The optional daily-puzzle reminder: a local notification at a time the player picks. It needs
/// notification permission but no push service. Because a repeating notification cannot know
/// whether today's puzzle is solved, a week of single ones is planned and re-planned whenever the
/// app comes forward or the daily is solved; a solved day is skipped.
@Observable
final class DailyReminder {
    nonisolated static let enabledKey = "dailyReminderEnabled"
    nonisolated static let minutesKey = "dailyReminderMinutes"
    nonisolated static let idPrefix = "daily-puzzle-"
    /// 9:00 in the morning.
    nonisolated static let defaultMinutes = 9 * 60
    /// `userInfo["route"]` of the notification: a tap opens the daily.
    nonisolated static let routeKey = "route"
    nonisolated static let dailyRoute = "daily"

    private(set) var isEnabled: Bool
    /// Minutes after midnight, local time.
    private(set) var minutes: Int

    private let scheduler: any ReminderScheduling
    private let defaults: UserDefaults
    private let now: () -> Date

    init(scheduler: any ReminderScheduling = SystemReminderScheduler(), defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.scheduler = scheduler
        self.defaults = defaults
        self.now = now
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        minutes = defaults.object(forKey: Self.minutesKey) as? Int ?? Self.defaultMinutes
    }

    var time: Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: now()) ?? now()
    }

    /// Turns the reminder on or off. Turning it on asks for notification permission; returns
    /// false (and stays off) when the player has refused it.
    @discardableResult
    func setEnabled(_ enabled: Bool, solvedToday: Bool) async -> Bool {
        if enabled, !(await scheduler.requestAuthorization()) {
            isEnabled = false
            defaults.set(false, forKey: Self.enabledKey)
            return false
        }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        await plan(solvedToday: solvedToday)
        return true
    }

    func setTime(_ date: Date, solvedToday: Bool) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        minutes = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
        defaults.set(minutes, forKey: Self.minutesKey)
        replan(solvedToday: solvedToday)
    }

    /// Call when the app comes forward and after the daily is solved.
    func replan(solvedToday: Bool) {
        Task { await plan(solvedToday: solvedToday) }
    }

    func plan(solvedToday: Bool) async {
        guard isEnabled else {
            await scheduler.replace(prefix: Self.idPrefix, with: [])
            return
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let requests = DailyReminderPlan.fireDates(now: now(), minutes: minutes, solvedToday: solvedToday).map { date in
            ReminderRequest(id: Self.idPrefix + formatter.string(from: date), title: "Daily puzzle",
                            body: "Today's puzzle is ready. One move, and your streak goes on.", fireDate: date)
        }
        await scheduler.replace(prefix: Self.idPrefix, with: requests)
    }
}

/// `UNUserNotificationCenter`, for real.
nonisolated struct SystemReminderScheduler: ReminderScheduling {
    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    func replace(prefix: String, with requests: [ReminderRequest]) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for request in requests {
            let content = UNMutableNotificationContent()
            content.title = request.title
            content.body = request.body
            content.sound = .default
            content.userInfo = [DailyReminder.routeKey: DailyReminder.dailyRoute]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: request.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: trigger))
        }
    }
}

/// Receives notification taps and hands them to the app. One instance lives for the whole run
/// (the notification centre keeps its delegate weakly).
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    /// What a tapped notification asks for: its `userInfo`, on the main actor.
    var onOpen: (([String: String]) -> Void)?
    /// A notification arrived while the app was in front. Returns whether to show its banner
    /// (not for the game that is already on screen).
    var onForeground: (([String: String]) -> Bool)?

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    // Both run on the main actor from start to finish. The system insists that it is told
    // "handled" on the main thread; a `nonisolated` async version answers from a background
    // thread, and the app is stopped for it when a notification is tapped.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        onOpen?(Self.strings(response.notification.request.content.userInfo))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let show = onForeground?(Self.strings(notification.request.content.userInfo)) ?? true
        return show ? [.banner, .sound, .list] : []
    }

    /// The payload's top-level values as strings (ids arrive as numbers).
    nonisolated static func strings(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        userInfo.reduce(into: [String: String]()) { result, pair in
            guard let key = pair.key as? String, !(pair.value is [AnyHashable: Any]) else { return }
            result[key] = "\(pair.value)"
        }
    }
}
