import Foundation

/// Summary of one completed session. Contains only counters and timestamps:
/// never request or response bodies, packet contents, URLs visited by other
/// apps or credentials.
public struct SessionSummary: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Date
    public var end: Date
    public var activeDuration: TimeInterval
    public var origin: SessionOrigin
    public var endReason: SessionEndReason
    /// Modules that were on at any time while the session ran.
    public var modules: [String]
    public var checksSucceeded: Int
    public var checksFailed: Int
    public var checksCancelled: Int
    public var availability: Double?
    public var averageResponseTime: TimeInterval?
    public var appBytesSent: Int64
    public var appBytesReceived: Int64
    /// nil when the Network Monitor did not measure anything.
    public var systemBytesDownloaded: UInt64?
    public var systemBytesUploaded: UInt64?
    public var networkChanges: Int
    /// Since 0.4.3. nil in older sessions and when Connectivity was off. New fields must stay
    /// optional: a missing required one would make the whole history unreadable.
    public var connectivityLog: ConnectivityLog?
    /// Since 0.5.0. True when the app ended without stopping the session (crash, forced quit,
    /// power loss). `end` is then the last saved state; what happened after it is not known.
    public var isIncomplete: Bool?
    /// Since 0.5.0. The course of the session, compacted.
    public var timeline: SessionTimeline?
    /// Since 0.5.0. nil when Transfer Watch was off.
    public var transferWatch: TransferWatchLog?
    /// Since 0.6.0. nil when the session has no name.
    public var name: String?
    /// Since 0.6.0. Raw value of the `SessionPreset` at Start.
    public var preset: String?
    /// Since 1.0.0. nil when Mouse Jiggler was off.
    public var mouse: MouseLog?
    /// Since 1.0.0. When the display first turned off and for how long in total; nil when it stayed on.
    public var displayOffAt: Date?
    public var displayOffDuration: TimeInterval?
    /// Since 1.1.0. Set when the app ended the session by itself; `endReason` is then `manual`.
    public var automaticEnd: AutomaticEnd?
    /// Since 1.1.0. nil on a Mac without a battery.
    public var power: PowerLog?
    /// Since 1.2.0. nil when no app or command was followed.
    public var task: TaskLog?

    var endedBecauseOfLowActivity: Bool { automaticEnd?.kind == .lowActivity }
    var endedWithTask: Bool { automaticEnd?.kind == .taskExited && task != nil }

    /// The name, the task, or the preset it was started with.
    public var title: String {
        name ?? task?.name ?? preset.flatMap(SessionPreset.init(rawValue:)).flatMap { $0 == .custom ? nil : $0.title } ?? "Session"
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// What the attempts of Mouse Jiggler came to. Skips while the mouse was in use aren't counted.
public struct MouseLog: Codable, Equatable, Sendable {
    public var moved = 0
    public var withoutPermission = 0
    /// The pointer stayed where it was, or had no room to move.
    public var failed = 0

    public init(moved: Int = 0, withoutPermission: Int = 0, failed: Int = 0) {
        (self.moved, self.withoutPermission, self.failed) = (moved, withoutPermission, failed)
    }
}

/// Local session history: one small JSON file, newest first, capped.
public struct HistoryStore: Sendable {
    public static let maximumEntries = 100
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    /// ~/Library/Application Support/online.awakeand.app/history.json. A test build has
    /// its own bundle identifier, so it never shares files with the installed app.
    public static func standard() -> HistoryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return HistoryStore(fileURL: base.appending(path: "\(Bundle.main.bundleIdentifier ?? "online.awakeand.app")/history.json"))
    }

    public func load() -> [SessionSummary] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([SessionSummary].self, from: data) else { return [] }
        return Array(entries.prefix(Self.maximumEntries))
    }

    /// Prepends `summary`, keeps the newest `maximumEntries`, returns the result.
    @discardableResult
    public func append(_ summary: SessionSummary) -> [SessionSummary] { add(summary).entries }

    /// Also says whether the file was written (the disk can be full).
    func add(_ summary: SessionSummary) -> (entries: [SessionSummary], saved: Bool) {
        let previous = load()
        if previous.isEmpty { keepUnreadableFile() }
        // A session is stored once, even if the app ended between saving it and removing its checkpoint.
        if previous.contains(where: { $0.id == summary.id }) { return (previous, true) }
        let entries = Array(([summary] + previous).prefix(Self.maximumEntries))
        return (entries, save(entries))
    }

    /// Changes the name of one saved session. Nothing else in the file changes.
    func rename(_ id: SessionSummary.ID, to name: String?) -> [SessionSummary] {
        var entries = load()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return entries }
        entries[index].name = name
        return save(entries) ? entries : load()
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// A file this version can't decode (damaged, or written by a newer version)
    /// is moved aside as history.unreadable.json instead of being overwritten.
    private func keepUnreadableFile() {
        guard let data = try? Data(contentsOf: fileURL),
              (try? JSONDecoder().decode([SessionSummary].self, from: data)) == nil else { return }
        let backup = fileURL.deletingPathExtension().appendingPathExtension("unreadable.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: fileURL, to: backup)
    }

    private func save(_ entries: [SessionSummary]) -> Bool {
        guard let data = try? JSONEncoder().encode(entries) else { return false }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: fileURL, options: .atomic)) != nil
    }
}

public enum HistoryCSV {
    public static let header = "start,end,duration_s,active_s,origin,end_reason,modules,checks_ok,checks_failed,checks_cancelled,availability_pct,avg_response_ms,app_bytes_sent,app_bytes_received,system_bytes_downloaded,system_bytes_uploaded,network_changes"
        + ",check_interval_s,checks_failed_no_response,interruptions,longest_interruption_first_failure,longest_interruption_last_failure"
        + ",longest_interruption_next_response,longest_interruption_failed_checks,longest_interruption_est_s,longest_interruption_no_network_checks"
        + ",monitoring_gaps,unmonitored_s,asleep_s,unknown_gap_s,name,task,task_exited,task_exit_status,task_signal"

    /// RFC 4180 CSV, ISO 8601 UTC timestamps, plain numbers; empty = unavailable.
    public static func export(_ entries: [SessionSummary]) -> String {
        let iso = ISO8601DateFormatter()
        func seconds(_ value: TimeInterval?) -> String { value.map { "\(Int($0.rounded()))" } ?? "" }
        let rows = entries.map { e in
            let log = e.connectivityLog, longest = log?.longestInterruption
            let fields: [String] = [
                iso.string(from: e.start), iso.string(from: e.end),
                "\(Int(e.duration.rounded()))", "\(Int(e.activeDuration.rounded()))",
                e.origin.rawValue, e.isIncomplete == true ? "incomplete" : e.automaticEnd?.kind.rawValue ?? e.endReason.rawValue, e.modules.joined(separator: ";"),
                "\(e.checksSucceeded)", "\(e.checksFailed)", "\(e.checksCancelled)",
                e.availability.map { String(format: "%.1f", $0 * 100) } ?? "",
                e.averageResponseTime.map { "\(Int(($0 * 1000).rounded()))" } ?? "",
                "\(e.appBytesSent)", "\(e.appBytesReceived)",
                e.systemBytesDownloaded.map(String.init) ?? "", e.systemBytesUploaded.map(String.init) ?? "",
                "\(e.networkChanges)",
            ]
            func count(_ value: Int?) -> String { value.map(String.init) ?? "" }
            func time(_ value: Date?) -> String { value.map { iso.string(from: $0) } ?? "" }
            // One failed check has no length.
            let length = (longest?.failedChecks ?? 0) > 1 ? longest?.estimatedDuration : nil
            let added: [String] = [
                seconds(log?.checkInterval), count(log?.unansweredChecks), count(log?.interruptionCount),
                time(longest?.firstFailure), time(longest?.lastFailure), time(longest?.nextResponse),
                count(longest?.failedChecks), seconds(length), count(longest?.failedWithoutNetwork),
                count(log?.gapCount), seconds(log?.unmonitoredDuration),
                seconds(log?.unmonitored(.systemSleep)), seconds(log?.unmonitored(.unknown)), text(e.name),
                text(e.task?.name), time(e.task?.exitedAt), count(e.task?.exitStatus), count(e.task?.signal),
            ]
            return (fields + added).map(escape).joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\r\n") + "\r\n"
    }

    /// A name typed by the user must not run as a formula in a spreadsheet.
    private static func text(_ name: String?) -> String {
        guard let name, let first = name.first else { return "" }
        return "=+-@".contains(first) ? "'" + name : name
    }

    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
