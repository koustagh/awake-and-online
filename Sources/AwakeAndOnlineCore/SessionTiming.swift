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

/// Why the app ended a session by itself, apart from the timer and the schedule. Since 1.1.0.
/// Kept next to `SessionEndReason`: older versions can't read a new value there and would lose the
/// whole history. They show such a session as "Stopped".
public struct AutomaticEnd: Codable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case lowActivity, lowBattery
        /// Since 1.2.0. The followed app or command exited.
        case taskExited
        /// Of a newer version.
        case other
    }

    public var kind: Kind
    /// For low activity: what was watched, the rate, and how long it stayed below.
    public var directions: [TransferDirection]?
    public var thresholdKB: Int?
    public var minutes: Int?
    /// For a low battery: the charge at the end and the limit in Settings.
    public var percent: Int?
    public var limit: Int?
    /// Name of the task that exited.
    public var task: String?

    public static func lowActivity(_ directions: [TransferDirection], thresholdKB: Int, minutes: Int) -> Self {
        Self(kind: .lowActivity, directions: directions, thresholdKB: thresholdKB, minutes: minutes)
    }

    public static func lowBattery(percent: Int, limit: Int) -> Self {
        var end = Self(kind: .lowBattery)
        (end.percent, end.limit) = (percent, limit)
        return end
    }

    public static func taskExited(_ name: String) -> Self {
        var end = Self(kind: .taskExited)
        end.task = name
        return end
    }

    init(kind: Kind, directions: [TransferDirection]? = nil, thresholdKB: Int? = nil, minutes: Int? = nil) {
        (self.kind, self.directions, self.thresholdKB, self.minutes) = (kind, directions, thresholdKB, minutes)
    }

    private enum Key: String, CodingKey { case kind, directions, thresholdKB, minutes, percent, limit, task }

    /// Never fails, for the same reason.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: Key.self)
        kind = (try? c?.decode(String.self, forKey: .kind)).flatMap(Kind.init) ?? .other
        directions = try? c?.decodeIfPresent([TransferDirection].self, forKey: .directions)
        thresholdKB = try? c?.decodeIfPresent(Int.self, forKey: .thresholdKB)
        minutes = try? c?.decodeIfPresent(Int.self, forKey: .minutes)
        percent = try? c?.decodeIfPresent(Int.self, forKey: .percent)
        limit = try? c?.decodeIfPresent(Int.self, forKey: .limit)
        task = try? c?.decodeIfPresent(String.self, forKey: .task)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(kind.rawValue, forKey: .kind)
        try c.encodeIfPresent(directions, forKey: .directions)
        try c.encodeIfPresent(thresholdKB, forKey: .thresholdKB)
        try c.encodeIfPresent(minutes, forKey: .minutes)
        try c.encodeIfPresent(percent, forKey: .percent)
        try c.encodeIfPresent(limit, forKey: .limit)
        try c.encodeIfPresent(task, forKey: .task)
    }

    /// For lists: "Ended after low activity".
    public var title: String {
        switch kind {
        case .lowActivity: "Ended after low activity"
        case .lowBattery: "Ended at low battery"
        case .taskExited: "Ended when \(task ?? "the task") exited"
        case .other: "Ended automatically"
        }
    }

    /// What was measured, and what it doesn't show.
    public var explanation: String {
        switch kind {
        case .lowActivity:
            "\(activity.prefix(1).uppercased() + activity.dropFirst()) of this Mac stayed below \(thresholdKB ?? 0) KB/s on average for \(ConnectivityDisplay.duration(Double(minutes ?? 0) * 60)). It doesn't show whether a transfer finished."
        case .lowBattery:
            "The battery was at \(percent ?? 0)% without a power adapter, and the session rules end a session at \(limit ?? 0)%. The app no longer keeps the Mac awake, and the session doesn't start again by itself."
        case .taskExited: "The app no longer keeps the Mac awake. " + TaskDisplay.caveat
        case .other: "A newer version of the app recorded the reason."
        }
    }

    private var activity: String {
        let names = (directions ?? []).map(\.rawValue)
        return (names.isEmpty ? "network" : names.joined(separator: " and ")) + " activity"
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

/// The conditions that end a session, in one place: the time, the exit of a task, low activity,
/// a low battery.
/// Whichever is met first ends it. The time has its own line in the menu.
public enum SessionRules {
    /// "when ffmpeg exits, after 15 min of low activity, or at 20% battery"; nil when only the time counts.
    /// A session of `awake-and-online run` lasts as long as its command: only the battery can end it earlier.
    public static func summary(_ settings: AppSettings, task: SessionTask? = nil) -> String? {
        let exit = task.flatMap { settings.endsWhenTaskExits && !$0.isSupervised ? "when \($0.name) exits" : nil }
        let activity = settings.isAutoStopActive && task?.isSupervised != true ? "after \(ConnectivityDisplay.duration(Double(settings.autoStopMinutes) * 60)) of low \(direction(settings))activity" : nil
        let battery = settings.batteryProtectionEnabled ? "at \(settings.batteryLimit)% battery" : nil
        let parts = [exit, activity, battery].compactMap(\.self)
        guard let last = parts.last else { return nil }
        return parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + ", or " + last
    }

    /// What is close to happening; nil while nothing is. `countdown` is the time Auto-Stop has left.
    public static func progress(_ settings: AppSettings, countdown: TimeInterval?, power: PowerStatus?) -> String? {
        var parts: [String] = []
        if let countdown { parts.append("Activity is low, about \(max(1, Int((countdown / 60).rounded(.up)))) min left") }
        if settings.batteryProtectionEnabled, let power, power.isOnBattery, let percent = power.percent { parts.append("Battery at \(percent)%") }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    private static func direction(_ settings: AppSettings) -> String {
        settings.watchedDirections.count == 1 ? settings.watchedDirections[0].rawValue + " " : ""
    }
}

/// Which traffic the low-activity rule looks at: the directions of Transfer Watch.
public enum WatchedActivity: String, CaseIterable, Identifiable, Sendable {
    case upload, download, both

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .upload: "Upload"
        case .download: "Download"
        case .both: "Upload and download"
        }
    }
}

public extension AppSettings {
    /// nil when nothing is watched.
    var watchedActivity: WatchedActivity? {
        get { transferWatchUpload ? (transferWatchDownload ? .both : .upload) : transferWatchDownload ? .download : nil }
        set {
            transferWatchUpload = newValue == .upload || newValue == .both
            transferWatchDownload = newValue == .download || newValue == .both
        }
    }

    /// The rule as one switch: it brings what it needs, the Network Monitor and something to watch.
    var endsAfterLowActivity: Bool {
        get { isAutoStopActive }
        set {
            autoStopEnabled = newValue
            guard newValue else { return }
            networkMonitorEnabled = true
            if watchedActivity == nil { watchedActivity = .both }
        }
    }
}
