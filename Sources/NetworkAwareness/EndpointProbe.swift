import Foundation

public enum HTTPMethod: String, Codable, CaseIterable, Sendable {
    case get = "GET"
    case head = "HEAD"
}

public struct ProbeRequest: Equatable, Sendable {
    public var url: URL
    public var method: HTTPMethod
    /// Overall deadline for the whole request, including the body.
    public var timeout: TimeInterval
    /// Maximum response body bytes; the transfer is cancelled beyond this.
    public var bodyLimit: Int

    public init(url: URL, method: HTTPMethod = .get, timeout: TimeInterval = 10, bodyLimit: Int = 256 * 1024) {
        self.url = url
        self.method = method
        self.timeout = timeout
        self.bodyLimit = bodyLimit
    }
}

public enum ProbeOutcome: Equatable, Sendable, CustomStringConvertible {
    case success(status: Int)
    case httpError(status: Int)
    case redirectRejected(status: Int)
    case responseTooLarge(limit: Int)
    case timedOut
    case cancelled
    case transportError(String)

    public var isSuccess: Bool { if case .success = self { true } else { false } }

    public var description: String {
        switch self {
        case .success(let s): "HTTP \(s)"
        case .httpError(let s): "HTTP error \(s)"
        case .redirectRejected(let s): "Redirect rejected (HTTP \(s))"
        case .responseTooLarge(let limit): "Response exceeded \(limit) bytes"
        case .timedOut: "Timed out"
        case .cancelled: "Cancelled"
        case .transportError(let message): "Network error: \(message)"
        }
    }
}

/// What a check without a response got from the system. An observation about this one
/// request, never the reason of an outage.
public enum ProbeFailure: String, Codable, CaseIterable, Sendable {
    case timedOut, nameLookup, notConnected, connectionRefused, connectionLost, secureConnection, other

    public init(_ code: URLError.Code) {
        self = switch code {
        case .timedOut: .timedOut
        case .cannotFindHost, .dnsLookupFailed: .nameLookup
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: .notConnected
        case .cannotConnectToHost: .connectionRefused
        case .networkConnectionLost: .connectionLost
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected: .secureConnection
        default: .other
        }
    }
}

public struct ProbeResult: Sendable {
    public let url: URL
    public let startedAt: Date
    public let duration: TimeInterval
    public let outcome: ProbeOutcome
    public let httpStatus: Int?
    /// Actual HTTP bytes (headers + body) from transaction metrics; falls back
    /// to counted body bytes when metrics are unavailable.
    public let bytesSent: Int64
    public let bytesReceived: Int64
    public let observation: ConnectionObservation?
    /// nil for a response or a cancelled check.
    public let failure: ProbeFailure?

    public init(url: URL, startedAt: Date, duration: TimeInterval, outcome: ProbeOutcome,
                httpStatus: Int? = nil, bytesSent: Int64 = 0, bytesReceived: Int64 = 0,
                observation: ConnectionObservation? = nil, failure: ProbeFailure? = nil) {
        self.url = url
        self.startedAt = startedAt
        self.duration = duration
        self.outcome = outcome
        self.httpStatus = httpStatus
        self.bytesSent = bytesSent
        self.bytesReceived = bytesReceived
        self.observation = observation
        self.failure = httpStatus != nil || outcome == .cancelled ? nil : failure ?? (outcome == .timedOut ? .timedOut : .other)
    }

    /// Any HTTP response at all counts as reachable.
    public var isReachable: Bool { httpStatus != nil }

    public var errorDescription: String? {
        if case .success = outcome { return nil }
        return outcome.description
    }
}

public protocol HTTPProbing: Sendable {
    func probe(_ request: ProbeRequest) async -> ProbeResult
    func resetConnections()
}

/// Sends one bounded HTTP request and returns its outcome, transfer
/// statistics and the metrics of the connection that served it.
/// Redirects are never followed; TLS uses the system's default validation.
/// Cancelling the calling Swift task cancels the transfer.
public final class EndpointProbe: HTTPProbing, @unchecked Sendable {
    private let lock = NSLock()
    let delegate = ProbeDelegate()  // internal for tests
    private let configuration: URLSessionConfiguration
    private var session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        self.configuration = configuration
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    /// Drops pooled connections so the next probe opens a fresh one, e.g.
    /// after a network change. Otherwise a reused connection could report
    /// an interface that is no longer the one new traffic would take.
    public func resetConnections() {
        let old = lock.withLock {
            let old = session
            session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            return old
        }
        old.finishTasksAndInvalidate()
    }

    public func probe(_ url: URL) async -> ProbeResult {
        await probe(ProbeRequest(url: url))
    }

    public func probe(_ probeRequest: ProbeRequest) async -> ProbeResult {
        let session = lock.withLock { self.session }
        var request = URLRequest(url: probeRequest.url)
        request.httpMethod = probeRequest.method.rawValue
        request.timeoutInterval = probeRequest.timeout
        let started = Date()

        let task = session.dataTask(with: request)
        let delegate = self.delegate
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(probeRequest.timeout))
            if !Task.isCancelled { delegate.cancel(task, reason: .timedOut) }
        }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                delegate.register(task, method: probeRequest.method, bodyLimit: probeRequest.bodyLimit,
                                  continuation: continuation)
                task.resume()
            }
        } onCancel: {
            delegate.cancel(task, reason: .cancelled)
        }
        watchdog.cancel()

        let sent = outcome.transactions.reduce(Int64(0)) { $0 + $1.observation.requestBytesSent }
        let received = outcome.transactions.reduce(Int64(0)) { $0 + $1.observation.responseBytesReceived }
        return ProbeResult(
            url: probeRequest.url,
            startedAt: started,
            duration: Date().timeIntervalSince(started),
            outcome: outcome.outcome,
            httpStatus: outcome.status,
            bytesSent: sent,
            bytesReceived: received > 0 ? received : outcome.bodyBytes,
            observation: TransactionSnapshot.observedConnection(in: outcome.transactions),
            failure: outcome.failure
        )
    }
}

final class ProbeDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Outcome: Sendable {
        var outcome: ProbeOutcome
        var status: Int?
        var bodyBytes: Int64
        var transactions: [TransactionSnapshot]
        var failure: ProbeFailure?
    }

    private struct State {
        var continuation: CheckedContinuation<Outcome, Never>?
        var method: HTTPMethod = .get
        var bodyLimit = Int.max
        var bodyBytes: Int64 = 0
        var transactions: [TransactionSnapshot] = []
        var cancelReason: ProbeOutcome?
        var finished: Outcome?  // completed before register() ran
    }

    private let lock = NSLock()
    private var states: [ObjectIdentifier: State] = [:]
    /// Requests with bookkeeping still held (0 when idle; checked by tests).
    var openCount: Int { lock.withLock { states.count } }

    func register(_ task: URLSessionTask, method: HTTPMethod, bodyLimit: Int,
                  continuation: CheckedContinuation<Outcome, Never>) {
        let early: Outcome? = lock.withLock {
            let id = ObjectIdentifier(task)
            var state = states[id] ?? State()
            if let finished = state.finished {
                states[id] = nil
                return finished
            }
            state.continuation = continuation
            state.method = method
            state.bodyLimit = bodyLimit
            states[id] = state
            return nil
        }
        if let early { continuation.resume(returning: early) }
    }

    /// The first reason wins (e.g. a timeout is not overwritten by a later cancel).
    func cancel(_ task: URLSessionTask, reason: ProbeOutcome) {
        guard task.state != .completed else { return }
        lock.withLock {
            let id = ObjectIdentifier(task)
            var state = states[id] ?? State()
            if state.cancelReason == nil { state.cancelReason = reason }
            states[id] = state
        }
        task.cancel()
    }

    // Body content is counted and discarded, never stored.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let exceeded: Bool = lock.withLock {
            let id = ObjectIdentifier(dataTask)
            guard var state = states[id] else { return false }
            state.bodyBytes += Int64(data.count)
            let over = state.bodyBytes > Int64(state.bodyLimit) && state.cancelReason == nil
            if over { state.cancelReason = .responseTooLarge(limit: state.bodyLimit) }
            states[id] = state
            return over
        }
        if exceeded { dataTask.cancel() }
    }

    // Never follow redirects: the task completes with the 3xx response.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }

    // Delivered before didCompleteWithError.
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let snapshots = metrics.transactionMetrics.map(TransactionSnapshot.init)
        lock.withLock { states[ObjectIdentifier(task), default: State()].transactions = snapshots }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let (continuation, result): (CheckedContinuation<Outcome, Never>?, Outcome) = lock.withLock {
            let id = ObjectIdentifier(task)
            var state = states[id] ?? State()
            let result = Outcome(
                outcome: Self.outcome(reason: state.cancelReason, error: error, status: status),
                status: status,
                bodyBytes: state.bodyBytes,
                transactions: state.transactions,
                failure: state.cancelReason == nil ? (error as? URLError).map { ProbeFailure($0.code) } : nil
            )
            if let continuation = state.continuation {
                states[id] = nil
                return (continuation, result)
            }
            state.finished = result
            states[id] = state
            return (nil, result)
        }
        continuation?.resume(returning: result)
    }

    static func outcome(reason: ProbeOutcome?, error: Error?, status: Int?) -> ProbeOutcome {
        if let reason { return reason }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timedOut
            default: return .transportError(urlError.localizedDescription)
            }
        }
        if let error { return .transportError(error.localizedDescription) }
        guard let status else { return .transportError("No HTTP response") }
        switch status {
        case 200..<300: return .success(status: status)
        case 300..<400 where status != 304: return .redirectRejected(status: status)
        default: return .httpError(status: status)
        }
    }
}
