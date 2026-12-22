import Foundation
import Testing
import NetworkAwareness

/// Opt-in: hits the real network. Use it to record behavior on real VPN
/// configurations (full tunnel, split tunnel, per-app, proxy) before any
/// strict VPN-only mode is built.
///   AWAKE_LIVE_TESTS=1 swift test --filter LiveProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AWAKE_LIVE_TESTS"] == "1"))
struct LiveProbeTests {
    @Test func probeAndClassify() async throws {
        let endpoint = ProcessInfo.processInfo.environment["AWAKE_ENDPOINT"]
            ?? "https://www.apple.com/library/test/success.html"
        let result = await EndpointProbe().probe(try #require(URL(string: endpoint)))
        let route = result.observation?.remoteAddress.flatMap { RouteLookup.sourceAddress(toward: $0) }
        let classified = Classifier.classify(observation: result.observation, routeSource: route,
                                             interfaces: InterfaceInventory.current())
        print("""
        endpoint:       \(endpoint)
        reachable:      \(result.isReachable) status=\(result.httpStatus.map(String.init) ?? "-") error=\(result.errorDescription ?? "-")
        observation:    \(result.observation.map { String(describing: $0) } ?? "none")
        route source:   \(route.map { "\($0)" } ?? "none")
        classification: \(classified.classification)
        local address:  \(classified.localAddress.map { "\($0)" } ?? "-") via \(classified.addressSource?.rawValue ?? "-")
        notes:          \(classified.notes)
        """)
        #expect(result.isReachable)
    }
}
