import Foundation
import Testing
@testable import NetworkAwareness

/// Serves canned responses per host, so tests can run in parallel.
final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    enum Behavior: Sendable {
        case respond(status: Int, body: Data, chunkSize: Int = 4096)
        case hang
        case fail(URLError.Code)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var behaviors: [String: Behavior] = [:]
    nonisolated(unsafe) private static var methods: [String: String] = [:]

    static func register(_ behavior: Behavior) -> URL {
        let host = "h\(UUID().uuidString.prefix(8).lowercased()).test"
        lock.withLock { behaviors[host] = behavior }
        return URL(string: "https://\(host)/probe")!
    }

    static func method(for url: URL) -> String? { lock.withLock { methods[url.host()!] } }

    static func session() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let behavior = Self.lock.withLock {
            Self.methods[url.host()!] = request.httpMethod
            return Self.behaviors[url.host()!]
        }
        switch behavior {
        case .respond(let status, let body, let chunkSize):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Length": "\(body.count)"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            var offset = 0
            while offset < body.count {
                let end = min(offset + chunkSize, body.count)
                client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
                offset = end
            }
            client?.urlProtocolDidFinishLoading(self)
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .hang, nil:
            break
        }
    }

    override func stopLoading() {}
}

@Suite struct EndpointProbeTests {
    let probe = EndpointProbe(configuration: MockURLProtocol.session())

    @Test func successCountsBytes() async {
        let url = MockURLProtocol.register(.respond(status: 200, body: Data(count: 1000)))
        let result = await probe.probe(ProbeRequest(url: url))
        #expect(result.outcome == .success(status: 200))
        #expect(result.httpStatus == 200)
        #expect(result.bytesReceived >= 1000)
        #expect(MockURLProtocol.method(for: url) == "GET")
    }

    @Test func headMethodIsSent() async {
        let url = MockURLProtocol.register(.respond(status: 204, body: Data()))
        let result = await probe.probe(ProbeRequest(url: url, method: .head))
        #expect(result.outcome == .success(status: 204))
        #expect(MockURLProtocol.method(for: url) == "HEAD")
    }

    @Test func httpErrorIsDistinct() async {
        let url = MockURLProtocol.register(.respond(status: 503, body: Data("busy".utf8)))
        let result = await probe.probe(ProbeRequest(url: url))
        #expect(result.outcome == .httpError(status: 503))
        #expect(result.isReachable)
    }

    @Test func responseSizeLimit() async {
        let url = MockURLProtocol.register(.respond(status: 200, body: Data(count: 64 * 1024), chunkSize: 1024))
        let result = await probe.probe(ProbeRequest(url: url, bodyLimit: 8 * 1024))
        #expect(result.outcome == .responseTooLarge(limit: 8 * 1024))
    }

    @Test func bodyExactlyAtLimitIsAccepted() async {
        let url = MockURLProtocol.register(.respond(status: 200, body: Data(count: 2048)))
        let result = await probe.probe(ProbeRequest(url: url, bodyLimit: 2048))
        #expect(result.outcome == .success(status: 200))
    }

    @Test func overallTimeout() async {
        let url = MockURLProtocol.register(.hang)
        let result = await probe.probe(ProbeRequest(url: url, timeout: 0.3))
        #expect(result.outcome == .timedOut)
        #expect(result.duration < 2)
    }

    @Test func transportError() async {
        let url = MockURLProtocol.register(.fail(.cannotConnectToHost))
        let result = await probe.probe(ProbeRequest(url: url))
        guard case .transportError = result.outcome else {
            Issue.record("expected transport error, got \(result.outcome)")
            return
        }
    }

    @Test func taskCancellationCancelsRequest() async {
        let url = MockURLProtocol.register(.hang)
        let task = Task { await probe.probe(ProbeRequest(url: url, timeout: 30)) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let result = await task.value
        #expect(result.outcome == .cancelled)
        #expect(result.duration < 5)
    }

    /// Cancelling just as a request completes must not leave bookkeeping behind:
    /// entries are keyed by object identity, which a later task can reuse.
    @Test func cancellationRacingCompletionLeavesNothingBehind() async {
        let probe = EndpointProbe(configuration: MockURLProtocol.session())
        let url = MockURLProtocol.register(.respond(status: 200, body: Data("ok".utf8)))
        for i in 0..<500 {
            let task = Task { await probe.probe(ProbeRequest(url: url, timeout: 30)) }
            try? await Task.sleep(for: .microseconds(i % 150 * 4))
            task.cancel()
            _ = await task.value
        }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(probe.delegate.openCount == 0)
    }

    @Test func alreadyCancelledTaskDoesNotHang() async {
        let url = MockURLProtocol.register(.hang)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await probe.probe(ProbeRequest(url: url, timeout: 30))
        }
        #expect(await task.value.outcome == .cancelled)
    }

    @Test(arguments: [(200, ProbeOutcome.success(status: 200)), (302, .redirectRejected(status: 302)),
                      (304, .httpError(status: 304)), (404, .httpError(status: 404))])
    func statusMapping(status: Int, expected: ProbeOutcome) {
        #expect(ProbeDelegate.outcome(reason: nil, error: nil, status: status) == expected)
    }
}
