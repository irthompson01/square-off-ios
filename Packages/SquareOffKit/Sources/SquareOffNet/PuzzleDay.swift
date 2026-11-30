import Foundation

/// A calendar day as the puzzle routes use it (`YYYY-MM-DD`): the daily's date and the player's
/// local "today". Never a moment in time, so it has no time zone of its own.
public struct PuzzleDay: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Parses `YYYY-MM-DD` exactly; nil for anything else (the server answers 400 `invalid_date`).
    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        self.year = year
        self.month = month
        self.day = day
        guard PuzzleDay.calendar.date(from: components)
            .map({ PuzzleDay.calendar.dateComponents([.year, .month, .day], from: $0) })
            .map({ $0.year == year && $0.month == month && $0.day == day }) == true else { return nil }
    }

    /// The day `date` falls on in `calendar` (the player's local day by default).
    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 1970
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    public static func utc(_ date: Date) -> PuzzleDay { PuzzleDay(date, calendar: calendar) }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public func adding(_ days: Int) -> PuzzleDay {
        let start = PuzzleDay.calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
        return PuzzleDay.utc(PuzzleDay.calendar.date(byAdding: .day, value: days, to: start) ?? start)
    }

    /// Whole days from this day to `other` (negative when `other` is earlier).
    public func days(to other: PuzzleDay) -> Int {
        let from = PuzzleDay.calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
        let to = PuzzleDay.calendar.date(from: other.components) ?? from
        return PuzzleDay.calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// Noon on this day in `calendar`, for display and for scheduling.
    public func date(in calendar: Calendar = .current, hour: Int = 12, minute: Int = 0) -> Date? {
        var parts = components
        parts.hour = hour
        parts.minute = minute
        return calendar.date(from: parts)
    }

    public static func < (a: PuzzleDay, b: PuzzleDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    private var components: DateComponents { DateComponents(year: year, month: month, day: day) }

    /// Day arithmetic happens in UTC on the Gregorian calendar, where every day has 24 hours.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()
}
