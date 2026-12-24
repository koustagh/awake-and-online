import Foundation
import NetworkAwareness

/// User preferences. Persisted locally; the running/stopped session state is
/// deliberately not persisted, so a restart never resumes a session.
public struct AppSettings: Codable, Equatable, Sendable {
    public var jigglerEnabled = false
    public var keepAwakeEnabled = true
    public var probeEnabled = false
    /// Passive interface counters only; needs no endpoint and sends nothing.
    public var networkMonitorEnabled = false

    /// New users get the Apple connectivity check preset. Nothing is contacted
    /// until Connectivity is switched on and a session is started.
    public var endpoint = EndpointPreset.apple.url!
    public var method: HTTPMethod = .get
    public var probeInterval: TimeInterval = 60
    public var timeout: TimeInterval = 10
    public var bodyLimitKB = 256

    public var jiggleDistance: Double = 2
    public var jiggleInterval: TimeInterval = 30

    public var monitorInterval: TimeInterval = 2

    /// Off by default: ends the session when the Mac runs on battery power and the charge is this low.
    public var batteryProtectionEnabled = false
    public var batteryLimit = 20

    /// Ends the session when the followed app or command exits. It does nothing until somebody chooses one, and
    /// which one belongs to one session and is never stored: after a restart its process number means nothing.
    public var endsWhenTaskExits = true

    /// Also prevents display sleep (off by default: only idle system sleep is prevented).
    public var keepDisplayAwake = false
    public var durationPreset: SessionDurationPreset = .unlimited
    public var customDurationMinutes = 90
    /// Local time for `SessionDurationPreset.until`, in minutes after midnight.
    public var untilMinute = 17 * 60
    public var schedule = DailySchedule()
    /// Off by default; permission is requested only when switched on.
    public var notificationsEnabled = false
    /// Off by default: the menu bar icon also shows that the endpoint doesn't respond.
    public var menuBarShowsProblems = false
    /// Off by default: the menu bar also shows how long a timed session has left.
    public var menuBarShowsTime = false

    /// Transfer Watch, off by default. It works on the Network Monitor's samples.
    public var transferWatchUpload = false
    public var transferWatchDownload = false
    public var transferWatchThresholdKB = 50
    public var transferWatchMinutes = 5
    /// Off by default: ends the session once every watched direction has been below the threshold for this long.
    public var autoStopEnabled = false
    public var autoStopMinutes = 15

    /// Name of the next session; empty = none. Each preset remembers its own.
    public var sessionName = ""
    public var presetNames: [String: String] = [:]

    /// The switches to return to when Custom is chosen again after a preset.
    public var customModules: ModuleSelection?

    /// Manual Transfer Test: a separate, user-authorized endpoint (never a preset).
    public var transferEndpoint = ""
    public var transferResponseLimitKB = 10_240
    public var transferBudgetMB = 50
    public var transferDuration: TimeInterval = 30

    public init() {}

    /// Missing keys (settings saved by an older version) keep their defaults. So
    /// does a single value this version can't read (saved by a newer version, or
    /// damaged): it must not reset every other setting.
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func load<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let decoded = try? c.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        load(.jigglerEnabled, &jigglerEnabled)
        load(.keepAwakeEnabled, &keepAwakeEnabled)
        load(.probeEnabled, &probeEnabled)
        load(.networkMonitorEnabled, &networkMonitorEnabled)
        load(.endpoint, &endpoint)
        load(.method, &method)
        load(.probeInterval, &probeInterval)
        load(.timeout, &timeout)
        load(.bodyLimitKB, &bodyLimitKB)
        load(.jiggleDistance, &jiggleDistance)
        load(.jiggleInterval, &jiggleInterval)
        load(.monitorInterval, &monitorInterval)
        load(.transferEndpoint, &transferEndpoint)
        load(.transferResponseLimitKB, &transferResponseLimitKB)
        load(.transferBudgetMB, &transferBudgetMB)
        load(.transferDuration, &transferDuration)
        customModules = try? c.decodeIfPresent(ModuleSelection.self, forKey: .customModules)
        load(.transferWatchUpload, &transferWatchUpload)
        load(.transferWatchDownload, &transferWatchDownload)
        load(.transferWatchThresholdKB, &transferWatchThresholdKB)
        load(.transferWatchMinutes, &transferWatchMinutes)
        load(.autoStopEnabled, &autoStopEnabled)
        load(.autoStopMinutes, &autoStopMinutes)
        load(.batteryProtectionEnabled, &batteryProtectionEnabled)
        load(.batteryLimit, &batteryLimit)
        load(.endsWhenTaskExits, &endsWhenTaskExits)
        load(.menuBarShowsTime, &menuBarShowsTime)
        load(.keepDisplayAwake, &keepDisplayAwake)
        load(.durationPreset, &durationPreset)
        load(.customDurationMinutes, &customDurationMinutes)
        load(.untilMinute, &untilMinute)
        load(.schedule, &schedule)
        load(.sessionName, &sessionName)
        load(.presetNames, &presetNames)
        load(.menuBarShowsProblems, &menuBarShowsProblems)
        load(.notificationsEnabled, &notificationsEnabled)
    }

    public static let probeIntervalRange: ClosedRange<Double> = 10...3600
    public static let timeoutRange: ClosedRange<Double> = 1...60
    public static let bodyLimitKBRange: ClosedRange<Int> = 1...10_240
    public static let jiggleDistanceRange: ClosedRange<Double> = 1...20
    public static let jiggleIntervalRange: ClosedRange<Double> = 5...600
    public static let monitorIntervalRange: ClosedRange<Double> = 1...60
    public static let transferResponseLimitKBRange: ClosedRange<Int> = 1...102_400
    public static let transferBudgetMBRange: ClosedRange<Int> = 1...1024
    public static let transferDurationRange: ClosedRange<Double> = 5...600
    public static let transferWatchThresholdRange: ClosedRange<Int> = 1...100_000
    public static let transferWatchMinutesRange: ClosedRange<Int> = 1...120
    /// A few minutes at least: a short pause must never end a session.
    public static let autoStopMinutesRange: ClosedRange<Int> = 5...240
    public static let batteryLimitRange: ClosedRange<Int> = 5...95
    public static let customDurationRange: ClosedRange<Int> = 1...1440

    public enum ValidationError: Error, Equatable, Sendable {
        case endpointMissing, endpointInvalid, endpointNotHTTPS
        case probeIntervalOutOfRange, timeoutOutOfRange, timeoutExceedsInterval, bodyLimitOutOfRange
        case jiggleDistanceOutOfRange, jiggleIntervalOutOfRange
        case transferWatchThresholdOutOfRange, transferWatchMinutesOutOfRange, autoStopMinutesOutOfRange, batteryLimitOutOfRange
        case monitorIntervalOutOfRange, customDurationOutOfRange, scheduleInvalid
        case transferEndpointMissing, transferEndpointIsPreset
        case transferResponseLimitOutOfRange, transferBudgetOutOfRange, transferDurationOutOfRange

        public var message: String {
            switch self {
            case .endpointMissing: "Configure an endpoint in Settings to use Connectivity."
            case .endpointInvalid: "The endpoint is not a valid URL."
            case .endpointNotHTTPS: "The endpoint must use https://."
            case .probeIntervalOutOfRange: "Request interval must be 10–3600 seconds."
            case .timeoutOutOfRange: "Timeout must be 1–60 seconds."
            case .timeoutExceedsInterval: "Timeout must not exceed the request interval."
            case .bodyLimitOutOfRange: "Response body limit must be 1–10240 KB."
            case .jiggleDistanceOutOfRange: "Movement distance must be 1–20 points."
            case .jiggleIntervalOutOfRange: "Movement interval must be 5–600 seconds."
            case .monitorIntervalOutOfRange: "Sampling interval must be 1–60 seconds."
            case .transferWatchThresholdOutOfRange: "Low activity threshold must be 1–100000 KB/s."
            case .transferWatchMinutesOutOfRange: "Inactivity time must be 1–120 minutes."
            case .autoStopMinutesOutOfRange: "Quiet time before the session ends must be 5–240 minutes."
            case .batteryLimitOutOfRange: "Battery limit must be 5–95%."
            case .customDurationOutOfRange: "Choose a duration from 1 minute to 24 hours."
            case .scheduleInvalid: "Select at least one weekday and different start and stop times."
            case .transferEndpointMissing: "Configure a Transfer Test endpoint in Settings."
            case .transferEndpointIsPreset: "Connectivity check presets can't be used for a Transfer Test."
            case .transferResponseLimitOutOfRange: "Transfer response limit must be 1–102400 KB."
            case .transferBudgetOutOfRange: "Data budget must be 1–1024 MB."
            case .transferDurationOutOfRange: "Test duration must be 5–600 seconds."
            }
        }
    }

    public var probeValidationError: ValidationError? {
        let text = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .endpointMissing }
        if let error = Self.urlError(text) { return error }
        if !Self.probeIntervalRange.contains(probeInterval) { return .probeIntervalOutOfRange }
        if !Self.timeoutRange.contains(timeout) { return .timeoutOutOfRange }
        if timeout > probeInterval { return .timeoutExceedsInterval }
        if !Self.bodyLimitKBRange.contains(bodyLimitKB) { return .bodyLimitOutOfRange }
        return nil
    }

    /// Valid HTTPS URL with a host, or the reason it isn't.
    static func urlError(_ text: String) -> ValidationError? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              let host = url.host(), !host.isEmpty else { return .endpointInvalid }
        return scheme == "https" ? nil : .endpointNotHTTPS
    }

    public var monitorValidationError: ValidationError? {
        Self.monitorIntervalRange.contains(monitorInterval) ? nil : .monitorIntervalOutOfRange
    }

    public var watchedDirections: [TransferDirection] {
        (transferWatchUpload ? [.upload] : []) + (transferWatchDownload ? [.download] : [])
    }

    public var transferWatchValidationError: ValidationError? {
        if !Self.transferWatchThresholdRange.contains(transferWatchThresholdKB) { return .transferWatchThresholdOutOfRange }
        if !Self.transferWatchMinutesRange.contains(transferWatchMinutes) { return .transferWatchMinutesOutOfRange }
        return autoStopEnabled && !Self.autoStopMinutesRange.contains(autoStopMinutes) ? .autoStopMinutesOutOfRange : nil
    }

    /// Auto-Stop has something to work with: a watched direction and the Network Monitor.
    public var isAutoStopActive: Bool { autoStopEnabled && networkMonitorEnabled && !watchedDirections.isEmpty }

    public var transferValidationError: ValidationError? {
        let text = transferEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .transferEndpointMissing }
        if let error = Self.urlError(text) { return error }
        if EndpointPreset.isPresetHost(URL(string: text)?.host()) { return .transferEndpointIsPreset }
        if !Self.timeoutRange.contains(timeout) { return .timeoutOutOfRange }
        if !Self.transferResponseLimitKBRange.contains(transferResponseLimitKB) { return .transferResponseLimitOutOfRange }
        if !Self.transferBudgetMBRange.contains(transferBudgetMB) { return .transferBudgetOutOfRange }
        if !Self.transferDurationRange.contains(transferDuration) { return .transferDurationOutOfRange }
        return nil
    }

    public func transferTestPlan() throws(ValidationError) -> TransferTestPlan {
        if let error = transferValidationError { throw error }
        let url = URL(string: transferEndpoint.trimmingCharacters(in: .whitespacesAndNewlines))!
        return TransferTestPlan(url: url, responseLimit: transferResponseLimitKB * 1024,
                                budget: Int64(transferBudgetMB) * 1_000_000,
                                duration: transferDuration, timeout: timeout)
    }

    public var jigglerValidationError: ValidationError? {
        if !Self.jiggleDistanceRange.contains(jiggleDistance) { return .jiggleDistanceOutOfRange }
        if !Self.jiggleIntervalRange.contains(jiggleInterval) { return .jiggleIntervalOutOfRange }
        return nil
    }

    /// Validation of the enabled features only.
    public var validationError: ValidationError? {
        (probeEnabled ? probeValidationError : nil) ?? (jigglerEnabled ? jigglerValidationError : nil)
            ?? (networkMonitorEnabled ? monitorValidationError : nil)
            ?? (watchedDirections.isEmpty ? nil : transferWatchValidationError)
            ?? batteryValidationError
            ?? durationValidationError
            ?? (schedule.enabled && !schedule.isValid ? .scheduleInvalid : nil)
    }

    public var batteryValidationError: ValidationError? {
        batteryProtectionEnabled && !Self.batteryLimitRange.contains(batteryLimit) ? .batteryLimitOutOfRange : nil
    }

    /// Battery protection applies now. Without a battery, or without an answer from macOS, it never does.
    public func batteryIsTooLow(_ power: PowerStatus?) -> Bool {
        guard batteryProtectionEnabled, let power, power.isOnBattery, let percent = power.percent else { return false }
        return percent <= batteryLimit
    }

    public var durationValidationError: ValidationError? {
        switch durationPreset {
        case .custom: Self.customDurationRange.contains(customDurationMinutes) ? nil : .customDurationOutOfRange
        case .until: (0..<1440).contains(untilMinute) ? nil : .customDurationOutOfRange
        default: nil
        }
    }

    /// Length of a manually started session, nil = until stopped.
    public var sessionMinutes: Int? {
        durationPreset.minutes(custom: customDurationMinutes)
    }

    /// When a session started by hand at `date` ends; nil = until stopped.
    public func sessionEnd(from date: Date, calendar: Calendar) -> Date? {
        durationPreset == .until ? SessionEnd.next(minute: untilMinute, after: date, calendar: calendar)
            : sessionMinutes.map { date.addingTimeInterval(Double($0) * 60) }
    }

    public func probeRequest() throws(ValidationError) -> ProbeRequest {
        if let error = probeValidationError { throw error }
        let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines))!
        return ProbeRequest(url: url, method: method, timeout: timeout, bodyLimit: bodyLimitKB * 1024)
    }
}

public struct SettingsStore {
    private let defaults: UserDefaults
    private let key = "settings.v1"

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }

    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: key) }
    }

    /// Start of the schedule window that was last acted on.
    public func scheduleMarker() -> Date? { defaults.object(forKey: "schedule.handledWindowStart") as? Date }
    public func setScheduleMarker(_ date: Date?) { defaults.set(date, forKey: "schedule.handledWindowStart") }

    /// The one-time welcome window has been dismissed. Not part of `AppSettings`:
    /// it is UI state, and it is never reset by a settings change.
    public var welcomeShown: Bool {
        get { defaults.bool(forKey: "welcome.shown") }
        nonmutating set { defaults.set(newValue, forKey: "welcome.shown") }
    }
}

/// Lightweight connectivity check endpoints for Connectivity. Choosing one only
/// fills in the endpoint; nothing is requested until Connectivity is switched on
/// and a session runs. Not for bulk transfers (Transfer Test rejects them).
public enum EndpointPreset: String, CaseIterable, Identifiable, Sendable {
    case apple, google, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .apple: "Apple Connectivity Check"
        case .google: "Google Connectivity Check"
        case .custom: "Custom Endpoint"
        }
    }

    public var url: String? {
        switch self {
        case .apple: "https://www.apple.com/library/test/success.html"
        case .google: "https://www.google.com/generate_204"
        case .custom: nil
        }
    }

    /// The preset whose URL is exactly `endpoint`, otherwise `.custom`.
    public static func matching(_ endpoint: String) -> EndpointPreset {
        let text = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.first { $0.url == text } ?? .custom
    }

    static func isPresetHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return allCases.contains { $0.url.flatMap { URL(string: $0)?.host()?.lowercased() } == host }
    }
}
