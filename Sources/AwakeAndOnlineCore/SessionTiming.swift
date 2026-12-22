import Foundation

/// Length of a manually started session.
public enum SessionDurationPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case unlimited, m15, m30, h1, h2, h4, h8, custom
    /// Since 1.0.0: until the next time the clock shows `AppSettings.untilMinute`.
    case until

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .unlimited: "Until stopped"
        case .m15: "15 minutes"
        case .m30: "30 minutes"
        case .h1: "1 hour"
        case .h2: "2 hours"
        case .h4: "4 hours"
        case .h8: "8 hours"
        case .custom: "Custom"
        case .until: "Until a time"
        }
    }

    /// Minutes, or nil for a session without a fixed length.
    public func minutes(custom: Int) -> Int? {
        switch self {
        case .unlimited, .until: nil
        case .m15: 15
        case .m30: 30
        case .h1: 60
        case .h2: 120
        case .h4: 240
        case .h8: 480
        case .custom: custom
        }
    }
}

public enum SessionOrigin: String, Codable, Sendable {
    case manual, scheduled
}

public enum SessionEndReason: String, Codable, Sendable {
    case manual, timerExpired, scheduleEnded, quit

    public var title: String {
        switch self {
        case .manual: "Stopped"
        case .timerExpired: "Timer expired"
        case .scheduleEnded: "Schedule ended"
        case .quit: "App quit"
        }
    }
}

/// Opt-in daily schedule: on the selected weekdays a session runs from the
/// start time to the stop time. A stop time at or before the start time means
/// the window ends the next day (overnight). Times are local wall-clock times,
/// evaluated with the current calendar, so DST and manual clock changes are
/// handled by re-evaluating rather than by counting elapsed time.
public struct DailySchedule: Codable, Equatable, Sendable {
    public var enabled = false
    /// Calendar weekdays: 1 = Sunday … 7 = Saturday.
    public var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    /// Minutes after local midnight.
    public var startMinute = 9 * 60
    public var stopMinute = 17 * 60

    public init() {}

    /// Missing keys keep their defaults, so a new field never resets the schedule.
    /// An unreadable value fails the whole schedule, which then stays off.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? weekdays
        startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? startMinute
        stopMinute = try c.decodeIfPresent(Int.self, forKey: .stopMinute) ?? stopMinute
    }

    public var isValid: Bool {
        !weekdays.isEmpty && weekdays.isSubset(of: 1...7) && (0..<1440).contains(startMinute)
            && (0..<1440).contains(stopMinute) && startMinute != stopMinute
    }

    /// The window that starts on the day of `day`, if that weekday is selected.
    func window(startingOn day: Date, calendar: Calendar) -> DateInterval? {
        let midnight = calendar.startOfDay(for: day)
        guard weekdays.contains(calendar.component(.weekday, from: midnight)),
              let start = calendar.date(bySettingHour: startMinute / 60, minute: startMinute % 60, second: 0, of: midnight)
        else { return nil }
        let stopDay = stopMinute > startMinute ? midnight : calendar.date(byAdding: .day, value: 1, to: midnight)!
        guard let end = calendar.date(bySettingHour: stopMinute / 60, minute: stopMinute % 60, second: 0, of: stopDay),
              end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func windows(around date: Date, calendar: Calendar) -> [DateInterval] {
        (-1...7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: date).flatMap { window(startingOn: $0, calendar: calendar) }
        }
    }

    /// The window containing `date` (start inclusive, end exclusive).
    public func activeWindow(at date: Date, calendar: Calendar) -> DateInterval? {
        guard enabled, isValid else { return nil }
        return windows(around: date, calendar: calendar).first { $0.start <= date && date < $0.end }
    }

    /// The next start or stop time strictly after `date`.
    public func nextTransition(after date: Date, calendar: Calendar) -> Date? {
        guard enabled, isValid else { return nil }
        return windows(around: date, calendar: calendar)
            .flatMap { [$0.start, $0.end] }
            .filter { $0 > date }
            .min()
    }
}

/// Clock arithmetic for the end of a session. Pure, so midnight and daylight saving time are tested.
public enum SessionEnd {
    /// The next time the local clock shows `minute` (minutes after midnight), strictly after `date`.
    /// A time that daylight saving time skips becomes the next one that exists; a time that
    /// comes twice means the first one still ahead.
    public static func next(minute: Int, after date: Date, calendar: Calendar) -> Date? {
        guard (0..<1440).contains(minute) else { return nil }
        let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
        return [Calendar.RepeatedTimePolicy.first, .last].compactMap {
            calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime, repeatedTimePolicy: $0)
        }.min()
    }

    /// "17:30", or "00:15 tomorrow" when the day changes before that.
    public static func text(_ end: Date, from now: Date, calendar: Calendar = .current, time: (Date) -> String = TransferWatchDisplay.clock) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: end)).day ?? 0
        return switch days {
        case 0: time(end)
        case 1: time(end) + " tomorrow"
        default: end.formatted(.dateTime.weekday(.abbreviated)) + " " + time(end)
        }
    }
}
