import Foundation
import NetworkAwareness

/// Display strings shared by the menu and windows. Pure, so the wording and
/// "unavailable" rules are unit-tested; the views only lay them out.
public enum SessionDisplay {
    /// "1:05" in the menu bar: hours and minutes left.
    public static func menuBarTime(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }

    /// Fixed-width clock, e.g. "01:24:08" (hours keep counting past 99).
    public static func clock(_ seconds: TimeInterval) -> String {
        let t = Int(max(0, seconds))
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    /// Same format as SwiftUI's `Text(_, style: .timer)`, which it stands in for while the menu is hidden.
    public static func timer(_ seconds: TimeInterval) -> String {
        let t = Int(abs(seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    /// Headline of the session area. Describes the app's session, never the user.
    public static func title(state: SessionState, origin: SessionOrigin) -> String {
        switch state {
        case .stopped: "Ready to start"
        case .running: origin == .scheduled ? "Scheduled session running" : "Session running"
        case .suspended: "Session paused"
        }
    }

    /// Why a session is paused, or nil when it isn't.
    public static func pauseDetail(_ reasons: Set<SuspendReason>) -> String? {
        reasons.isEmpty ? nil : reasons.map(\.title).sorted().joined(separator: ", ")
    }

    /// Short status for the Statistics window and the report.
    public static func status(state: SessionState, started: Bool) -> String {
        switch state {
        case .stopped: started ? "Stopped" : "Not started"
        case .running: "Running"
        case .suspended: "Paused"
        }
    }
}

public extension SuspendReason {
    var title: String {
        switch self {
        case .systemSleep: "Paused during system sleep"
        case .sessionInactive: "Paused while another user is active"
        }
    }
}

public extension ConnectivityStatus {
    /// Menu wording. Reachable means an HTTP response, not a connected VPN.
    var headline: String {
        switch self {
        case .off: "Connection not checked"
        case .waiting: "Waiting for the first check"
        case .checking: "Checking the connection…"
        case .reachable: "Last check was answered"
        case .unreachable: "Last check got no response"
        }
    }
}

public extension StatFormat {
    /// The one rounding rule for every length in words: seconds below two minutes, then
    /// completed minutes, as a clock counts. Before 1.0.0 tables cut and sentences rounded,
    /// so 48 min 43 s was "48m" in one place and "49 min" in another.
    static func length(_ seconds: TimeInterval) -> (hours: Int, minutes: Int, seconds: Int?) {
        let total = Int(max(0, seconds).rounded())
        return total < 120 ? (0, 0, total) : (total / 3600, total % 3600 / 60, nil)
    }

    /// Compact length for lists and figures: "2h 14m", "8h", "45m", "30s".
    static func compactDuration(_ seconds: TimeInterval) -> String {
        let l = length(seconds)
        if let s = l.seconds { return "\(s)s" }
        return [l.hours > 0 ? "\(l.hours)h" : nil, l.minutes > 0 ? "\(l.minutes)m" : nil].compactMap(\.self).joined(separator: " ")
    }

    /// Time that is left, to the second in the last hour: "2h 14m", "17m 22s", "40s".
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.up))
        if total >= 3600 { return "\(total / 3600)h \(total % 3600 / 60)m" }
        return total >= 60 ? "\(total / 60)m \(total % 60)s" : "\(total)s"
    }

    /// A round value at or above `rate` for the top of a chart, and its label: "3 MB/s".
    static func scale(_ rate: Double) -> (top: Double, label: String) {
        guard rate > 0 else { return (1, "0 B/s") }
        let power = pow(10, floor(log10(rate)))
        let top = max(1, ([1, 1.5, 2, 3, 4, 5, 6, 8, 10].first { $0 * power >= rate * 0.999 } ?? 10) * power)
        return (top, Self.rate(top).replacingOccurrences(of: ".0 ", with: " "))
    }

    /// "60 s", "2.5 s".
    static func seconds(_ value: TimeInterval) -> String {
        value.rounded() == value ? "\(Int(value)) s" : String(format: "%.1f s", value)
    }
}

/// Download and upload of one measurement.
public struct TransferPair: Equatable, Sendable {
    public let down: Int64
    public let up: Int64
    public var total: Int64 { down &+ up }

    public init(down: Int64, up: Int64) {
        self.down = down
        self.up = up
    }
}

public extension NetworkMonitorStatistics {
    /// This Mac's transfer since Start (standard interfaces only), or nil before
    /// the second sample: nothing has been measured yet, which is not zero.
    var sessionTransfer: TransferPair? {
        sampleCount > 1 ? TransferPair(down: Int64(clamping: bytesIn), up: Int64(clamping: bytesOut)) : nil
    }
}

public extension SessionSummary {
    /// How the session ended; an incomplete one has no known end.
    var endTitle: String { isIncomplete == true ? "Ended unexpectedly" : automaticEnd?.title ?? endReason.title }

    /// System-wide transfer of the session, or nil if Network Monitor didn't measure it.
    var macTransfer: TransferPair? {
        systemBytesDownloaded.map {
            TransferPair(down: Int64(clamping: $0), up: Int64(clamping: systemBytesUploaded ?? 0))
        }
    }

    /// Sort keys for the History table: unmeasured values sort below every measured one.
    var availabilitySortKey: Double { availability ?? -1 }
    var macTransferSortKey: Int64 { macTransfer?.total ?? -1 }
}

public extension JiggleAttempt {
    var summary: String {
        switch self {
        case .moved: "Moved"
        case .needsPermission: "No Accessibility permission"
        case .userActive: "Mouse in use"
        case .noTarget: "No room to move on this display"
        case .notMoved: "Pointer didn't move"
        }
    }
}

/// One-line state of each module under its switch in the menu.
public enum ModuleDetail {
    public static func jiggler(_ s: AppSettings, status: JigglerStatus, hasPermission: Bool) -> String {
        guard s.jigglerEnabled else { return "Off" }
        if !hasPermission { return "Needs Accessibility permission" }
        if status == .userActive { return "Skipping while the mouse is in use" }
        return "Every \(StatFormat.seconds(s.jiggleInterval)) · \(format(s.jiggleDistance)) pt"
    }

    public static func keepAwake(_ s: AppSettings, held: SessionController.KeepAwakeHold?) -> String {
        switch held {
        case .systemAndDisplaySleep: return "Preventing idle and display sleep"
        case .systemSleep: return "Preventing idle sleep"
        case nil:
            guard s.keepAwakeEnabled else { return "Off" }
            return s.keepDisplayAwake ? "Prevent system and display sleep" : "Prevent idle sleep"
        }
    }

    public static func connectivity(_ s: AppSettings) -> String {
        guard s.probeEnabled else { return "Off" }
        guard let host = URL(string: s.endpoint)?.host(), !host.isEmpty else { return "No endpoint set" }
        return "\(host) · every \(StatFormat.seconds(s.probeInterval))"
    }

    public static func networkMonitor(_ s: AppSettings) -> String {
        s.networkMonitorEnabled ? "All Mac traffic · every \(StatFormat.seconds(s.monitorInterval))" : "Off"
    }

    private static func format(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
    }
}

public extension SessionDisplay {
    /// Connectivity line of the menu: an enabled check that hasn't started yet
    /// is not "off".
    static func connectivityHeadline(_ status: ConnectivityStatus, enabled: Bool) -> String {
        status == .off && enabled ? "Checks start with the session" : status.headline
    }
}

public extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
    /// nil when it is empty.
    var nonEmpty: String? { isEmpty ? nil : self }
}
