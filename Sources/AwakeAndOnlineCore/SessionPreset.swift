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
    case overnight, largeUpload, largeDownload, networkDiagnostics, custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overnight: "Overnight monitoring"
        case .largeUpload: "Large upload"
        case .largeDownload: "Large download"
        case .networkDiagnostics: "Network diagnostics"
        case .custom: "Custom"
        }
    }

    /// nil for Custom.
    public var modules: ModuleSelection? {
        switch self {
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
        if let autoStopCaption { text += " " + autoStopCaption }
        if schedule.enabled { text += " Scheduled sessions use it too." }
        return text
    }

    /// What the switches in the menu don't show; nil when there is nothing.
    var watchCaption: String? {
        var parts: [String] = []
        if !watchedDirections.isEmpty {
            parts.append("Also watches \(watchedDirections.map { $0.title.lowercased() }.joined(separator: " and ")) activity"
                + (notificationsEnabled ? "." : ". Notifications are off, so a drop is only recorded."))
        }
        if let autoStopCaption { parts.append(autoStopCaption) }
        if batteryProtectionEnabled { parts.append("On battery power, the session ends at \(batteryLimit)%.") }
        if schedule.enabled { parts.append("Scheduled sessions use these modules too.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Before a session, so that nobody is surprised by its end.
    private var autoStopCaption: String? {
        isAutoStopActive ? "The session ends by itself after \(ConnectivityDisplay.duration(Double(autoStopMinutes) * 60)) of low activity." : nil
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
