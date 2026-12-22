import Foundation
import NetworkAwareness

/// Accumulates the length of possibly repeated time intervals (e.g. paused
/// time) without storing samples.
public struct IntervalAccumulator: Equatable, Sendable {
    public private(set) var accumulated: TimeInterval = 0
    public private(set) var runningSince: Date?

    public init() {}

    public var isRunning: Bool { runningSince != nil }

    public mutating func begin(at date: Date) {
        if runningSince == nil { runningSince = date }
    }

    public mutating func end(at date: Date) {
        guard let start = runningSince else { return }
        accumulated += max(0, date.timeIntervalSince(start))
        runningSince = nil
    }

    public func total(at now: Date) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }
}

/// Incremental aggregates for one session. HTTP figures cover only this app's
/// probe requests (headers + bodies, from URLSessionTaskMetrics). They are not
/// macOS-wide, physical-interface or encrypted VPN traffic.
public struct SessionStatistics: Equatable, Sendable {
    // Session
    public var sessionStart: Date?
    public var sessionEnd: Date?
    public private(set) var mouseCycles = 0
    public private(set) var mouseSkipped = 0
    public private(set) var lastMouseAttemptAt: Date?
    public private(set) var lastMouseSkip: JiggleAttempt?
    /// What the attempts came to, for the session report.
    public private(set) var mouse = MouseLog()
    /// Time with the display off, asleep Mac included.
    public var displayOff = IntervalAccumulator()
    public var displayOffAt: Date?
    public var keepAwake = IntervalAccumulator()
    public var paused = IntervalAccumulator()

    // HTTP activity
    public var successCount = 0
    public var failureCount = 0
    public var cancelledCount = 0
    public var lastStatus: Int?
    public var lastOutcome: ProbeOutcome?
    public var lastRequestAt: Date?
    public var lastSuccessAt: Date?
    /// Interruptions and monitoring gaps.
    public var timeline = ConnectivityTimeline()
    /// Whether the last completed check got any HTTP response (nil before the first).
    public var lastReachable: Bool?

    // Data transfer
    public var bytesSent: Int64 = 0
    public var bytesReceived: Int64 = 0
    public var lastRequestBytes: Int64?

    // Performance (only requests that received an HTTP response)
    public var lastResponseTime: TimeInterval?
    public var minResponseTime: TimeInterval?
    public var maxResponseTime: TimeInterval?
    private var responseTimeSum: TimeInterval = 0
    private var responseTimeCount = 0

    // Network
    public var networkChanges = 0
    public var classification: ClassificationResult?
    public var lastObservation: ConnectionObservation?

    public init() {}

    public mutating func recordMouse(_ attempt: JiggleAttempt, at date: Date) {
        lastMouseAttemptAt = date
        switch attempt {
        case .moved: mouse.moved += 1
        case .needsPermission: mouse.withoutPermission += 1
        case .notMoved, .noTarget: mouse.failed += 1
        case .userActive: break
        }
        if attempt == .moved {
            mouseCycles += 1
        } else {
            mouseSkipped += 1
            lastMouseSkip = attempt
        }
    }

    // MARK: Derived values

    public var completedCount: Int { successCount + failureCount }
    public var totalBytes: Int64 { bytesSent + bytesReceived }

    /// Successful share of completed requests; cancellations are excluded.
    public var availability: Double? {
        completedCount > 0 ? Double(successCount) / Double(completedCount) : nil
    }

    public var averageResponseTime: TimeInterval? {
        responseTimeCount > 0 ? responseTimeSum / Double(responseTimeCount) : nil
    }

    public var lastInterface: String? { classification?.interfaceNames.joined(separator: ", ").nilIfEmpty }

    public func elapsed(at now: Date) -> TimeInterval {
        guard let start = sessionStart else { return 0 }
        return max(0, (sessionEnd ?? now).timeIntervalSince(start))
    }

    /// Elapsed time minus paused time.
    public func activeDuration(at now: Date) -> TimeInterval {
        max(0, elapsed(at: now) - paused.total(at: sessionEnd ?? now))
    }

    public func uploadRate(at now: Date) -> Double? { rate(bytesSent, at: now) }
    public func downloadRate(at now: Date) -> Double? { rate(bytesReceived, at: now) }

    private func rate(_ bytes: Int64, at now: Date) -> Double? {
        let active = activeDuration(at: now)
        return active >= 1 ? Double(bytes) / active : nil
    }

    // MARK: Recording

    /// Records one finished request exactly once.
    public mutating func record(_ result: ProbeResult, classification: ClassificationResult?) {
        lastOutcome = result.outcome
        lastRequestAt = result.startedAt.addingTimeInterval(result.duration)
        bytesSent += result.bytesSent
        bytesReceived += result.bytesReceived
        lastRequestBytes = result.bytesSent + result.bytesReceived

        switch result.outcome {
        case .success:
            successCount += 1
            lastSuccessAt = lastRequestAt
        case .cancelled: cancelledCount += 1
        default: failureCount += 1
        }

        lastStatus = result.httpStatus
        if result.outcome != .cancelled { lastReachable = result.isReachable }
        if result.httpStatus != nil {
            lastResponseTime = result.duration
            responseTimeSum += result.duration
            responseTimeCount += 1
            minResponseTime = min(minResponseTime ?? result.duration, result.duration)
            maxResponseTime = max(maxResponseTime ?? result.duration, result.duration)
        }

        self.classification = classification
        if let observation = result.observation { lastObservation = observation }
    }

    /// A request cancelled by Stop/pause/toggle; its result is discarded later.
    public mutating func recordCancellation() {
        cancelledCount += 1
    }

    /// Bytes actually moved by a request whose result arrived after it was
    /// counted as cancelled. Adds transfer only, never another count.
    public mutating func addLateTransfer(_ result: ProbeResult) {
        bytesSent += result.bytesSent
        bytesReceived += result.bytesReceived
    }
}

/// Readable units. Decimal byte units (as Finder uses), POSIX number format.
public enum StatFormat {
    public static func bytes(_ count: Int64) -> String {
        let units = ["KB", "MB", "GB", "TB"]
        guard count >= 1000 else { return "\(count) B" }
        var value = Double(count)
        var unit = "B"
        for next in units where value >= 1000 {
            value /= 1000
            unit = next
        }
        return String(format: "%.1f %@", value, unit)
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        bytes(Int64(bytesPerSecond.rounded())) + "/s"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh %02dm %02ds", h, m, s) }
        if m > 0 { return String(format: "%dm %02ds", m, s) }
        return "\(s)s"
    }

    public static func responseTime(_ seconds: TimeInterval) -> String {
        seconds < 1 ? "\(Int((seconds * 1000).rounded())) ms" : String(format: "%.2f s", seconds)
    }

    public static func percent(_ fraction: Double) -> String {
        String(format: "%.1f %%", fraction * 100)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
