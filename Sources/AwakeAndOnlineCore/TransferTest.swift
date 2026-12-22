import Foundation
import NetworkAwareness

/// Limits of one manual Transfer Test against a user-authorized endpoint.
public struct TransferTestPlan: Equatable, Sendable {
    public var url: URL
    /// Maximum response body bytes per request.
    public var responseLimit: Int
    /// Maximum HTTP bytes (sent + received) for the whole test.
    public var budget: Int64
    public var duration: TimeInterval
    /// Per-request timeout (also capped by the remaining duration).
    public var timeout: TimeInterval

    public init(url: URL, responseLimit: Int, budget: Int64, duration: TimeInterval, timeout: TimeInterval) {
        self.url = url
        self.responseLimit = responseLimit
        self.budget = budget
        self.duration = duration
        self.timeout = timeout
    }
}

public enum TransferTestStopReason: Error, Equatable, Sendable, CustomStringConvertible {
    case budgetReached, durationReached, failed(String), cancelled

    public var description: String {
        switch self {
        case .budgetReached: "Data budget reached"
        case .durationReached: "Duration reached"
        case .failed(let message): "Stopped: \(message)"
        case .cancelled: "Cancelled"
        }
    }
}

/// State and totals of one Transfer Test. Pure: decides the next bounded
/// request and when to stop. Requests are sequential; each response body is
/// capped at min(response limit, remaining budget), so the budget can be
/// exceeded only by one request's headers plus the data chunk that crossed it.
public struct TransferTestStatistics: Equatable, Sendable {
    public private(set) var plan: TransferTestPlan?
    public private(set) var startedAt: Date?
    public private(set) var endedAt: Date?
    public private(set) var requests = 0
    public private(set) var bytesSent: Int64 = 0
    public private(set) var bytesReceived: Int64 = 0
    public private(set) var stopReason: TransferTestStopReason?

    public init() {}

    public init(plan: TransferTestPlan, startedAt: Date) {
        self.plan = plan
        self.startedAt = startedAt
    }

    public var isRunning: Bool { startedAt != nil && stopReason == nil }
    public var totalBytes: Int64 { bytesSent + bytesReceived }
    public var remainingBudget: Int64? { plan.map { max(0, $0.budget - totalBytes) } }

    public func elapsed(at now: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    public func downloadRate(at now: Date) -> Double? {
        let time = elapsed(at: now)
        return time >= 1 ? Double(bytesReceived) / time : nil
    }

    /// The next request to send, or why the test must stop now.
    public func nextRequest(at now: Date) -> Result<ProbeRequest, TransferTestStopReason> {
        guard let plan, isRunning else { return .failure(stopReason ?? .cancelled) }
        let remainingTime = plan.duration - elapsed(at: now)
        if remainingTime <= 0 { return .failure(.durationReached) }
        let remaining = plan.budget - totalBytes
        if remaining <= 0 { return .failure(.budgetReached) }
        let limit = Int(min(Int64(plan.responseLimit), remaining))
        return .success(ProbeRequest(url: plan.url, method: .get,
                                     timeout: min(plan.timeout, remainingTime), bodyLimit: limit))
    }

    /// Adds one finished request. Returns a reason when the result ends the test.
    @discardableResult
    public mutating func record(_ result: ProbeResult, at now: Date) -> TransferTestStopReason? {
        requests += 1
        bytesSent += result.bytesSent
        bytesReceived += result.bytesReceived
        let reason: TransferTestStopReason? = switch result.outcome {
        case .success: nil
        // Capped by the remaining budget or the per-request limit: expected.
        case .responseTooLarge: nil
        case .timedOut where elapsed(at: now) >= (plan?.duration ?? 0): .durationReached
        case .cancelled: .cancelled
        default: .failed(result.outcome.description)
        }
        if let reason { finish(reason, at: now) }
        return reason
    }

    /// Bytes of a request whose result arrived after the test was stopped.
    public mutating func addLateTransfer(_ result: ProbeResult) {
        bytesSent += result.bytesSent
        bytesReceived += result.bytesReceived
    }

    public mutating func finish(_ reason: TransferTestStopReason, at now: Date) {
        guard isRunning else { return }
        stopReason = reason
        endedAt = now
    }
}
