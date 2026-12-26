import Foundation

/// The switches a preset sets: the four modules and Transfer Watch, nothing else.
public struct ModuleSelection: Codable, Equatable, Sendable {
    public var jiggler = false
    public var keepAwake = false
    public var connectivity = false
    public var networkMonitor = false
    public var watchUpload = false
    public var watchDownload = false

    /// "Keep Awake, Connectivity, Network Monitor, upload watch"
    public var summary: String {
        [jiggler ? "Mouse Jiggler" : nil, keepAwake ? "Keep Awake" : nil, connectivity ? "Connectivity" : nil,
         networkMonitor ? "Network Monitor" : nil, watchUpload ? "upload watch" : nil, watchDownload ? "download watch" : nil]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// A shortcut for the module switches. Which one is in use is never stored: it is the one
/// whose switches match, so flipping a switch by hand simply leads to Custom.
///
/// Each one also remembers the last session name used with it.
/// Presets never touch the duration, the schedule, intervals, endpoints or notifications,
/// never start a session, and never switch Mouse Jiggler on: none of these needs it.
public enum SessionPreset: String, CaseIterable, Identifiable, Sendable {
    /// `keepAwake` since 1.2.0. The raw values are stored in the history: never rename one.
    case keepAwake, overnight, largeUpload, largeDownload, networkDiagnostics, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keepAwake: "Keep Awake session"
        case .overnight: "Monitored session"
        case .largeUpload: "Large upload"
        case .largeDownload: "Large download"
        case .networkDiagnostics: "Network diagnostics"
        case .custom: "Custom"
        }
    }

    /// For the narrow buttons in the menu.
    public var shortTitle: String {
        switch self {
        case .keepAwake: "Keep Awake"
        case .custom: title
        case .overnight: "Monitored"
        case .largeUpload: "Upload"
        case .largeDownload: "Download"
        case .networkDiagnostics: "Network"
        }
    }

    /// nil for Custom.
    public var modules: ModuleSelection? {
        switch self {
        case .keepAwake: ModuleSelection(keepAwake: true)
        case .overnight: ModuleSelection(keepAwake: true, connectivity: true, networkMonitor: true)
        case .largeUpload: ModuleSelection(keepAwake: true, connectivity: true, networkMonitor: true, watchUpload: true)
        case .largeDownload: ModuleSelection(keepAwake: true, connectivity: true, networkMonitor: true, watchDownload: true)
        case .networkDiagnostics: ModuleSelection(connectivity: true, networkMonitor: true)
        case .custom: nil
        }
    }
}

public extension AppSettings {
    var modules: ModuleSelection {
        get {
            ModuleSelection(jiggler: jigglerEnabled, keepAwake: keepAwakeEnabled, connectivity: probeEnabled,
                            networkMonitor: networkMonitorEnabled, watchUpload: transferWatchUpload, watchDownload: transferWatchDownload)
        }
        set {
            jigglerEnabled = newValue.jiggler
            keepAwakeEnabled = newValue.keepAwake
            probeEnabled = newValue.connectivity
            networkMonitorEnabled = newValue.networkMonitor
            transferWatchUpload = newValue.watchUpload
            transferWatchDownload = newValue.watchDownload
        }
    }

    var preset: SessionPreset { SessionPreset.allCases.first { $0.modules == modules } ?? .custom }

    /// What the chosen preset switches on, for the menu. nil for Custom, whose switches speak for themselves.
    var presetCaption: String? {
        guard let modules = preset.modules else { return nil }
        var text = "Switches on \(modules.summary)."
        if !watchedDirections.isEmpty, !notificationsEnabled { text += " Notifications are off, so low activity is only recorded." }
        if schedule.enabled { text += " Scheduled sessions use it too." }
        return text
    }

    /// What the report will be able to say: "Sleep, power, connection, traffic".
    /// Sleep and power are always recorded, because the app sees them anyway. A Mac without a battery has no power to report.
    func recorded(hasBattery: Bool) -> String { (["Sleep"] + (hasBattery ? ["power"] : []) + (probeEnabled ? ["connection"] : []) + (networkMonitorEnabled ? ["traffic"] : [])).joined(separator: ", ") }

    /// The next session in one or two sentences: the lid, who is contacted, and what the report will miss.
    var scopeCaption: String {
        var parts = [keepAwakeEnabled ? "Stays awake while the lid is open." : "The Mac may go to sleep."]
        if jigglerEnabled { parts.append("Mouse Jiggler is on.") }
        if probeEnabled {
            let host = URL(string: endpoint)?.host().flatMap { $0.isEmpty ? nil : $0 }
            parts.append(host.map { "Asks \($0) for a small page every \(StatFormat.seconds(probeInterval))." } ?? "No address to check is set.")
        }
        if let missing = Self.missing(connection: !probeEnabled, traffic: !networkMonitorEnabled) { parts.append("\(missing.text) \(missing.isPlural ? "aren't" : "isn't") recorded.") }
        return parts.joined(separator: " ")
    }

    /// During a session, while the switches are folded away: only what "Records" doesn't show and could surprise.
    var runningCaption: String? {
        [keepAwakeEnabled ? nil : "The Mac may go to sleep.", jigglerEnabled ? "Mouse Jiggler is on." : nil].compactMap(\.self).joined(separator: " ").nonEmpty
    }

    /// "Connection and traffic", for the menu and the report.
    static func missing(connection: Bool, traffic: Bool) -> (text: String, isPlural: Bool)? {
        switch (connection, traffic) {
        case (true, true): ("Connection and traffic", true)
        case (true, false): ("The connection", false)
        case (false, true): ("Traffic", false)
        case (false, false): nil
        }
    }

    /// What the switches in the menu don't show; nil when there is nothing.
    var watchCaption: String? {
        var parts: [String] = []
        if !watchedDirections.isEmpty {
            parts.append("Also watches \(watchedDirections.map { $0.title.lowercased() }.joined(separator: " and ")) activity"
                + (notificationsEnabled ? "." : ". Notifications are off, so a drop is only recorded."))
        }
        if schedule.enabled { parts.append("Scheduled sessions use these modules too.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Leaving Custom keeps its switches, and choosing Custom brings them back.
    mutating func apply(_ preset: SessionPreset) {
        let old = self.preset
        guard preset != old else { return }
        if old == .custom { customModules = modules }
        presetNames[old.rawValue] = SessionName.clean(sessionName)
        sessionName = presetNames[preset.rawValue] ?? ""
        if let modules = preset.modules ?? customModules { self.modules = modules }
    }
}
