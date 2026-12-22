import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func report(_ context: StatisticsReport.Context = .init(sessionStatus: "Not started"),
                    stats: SessionStatistics = SessionStatistics(),
                    network: NetworkMonitorStatistics = NetworkMonitorStatistics(),
                    test: TransferTestStatistics = TransferTestStatistics(),
                    details: Bool = false) -> String {
    StatisticsReport.make(context, stats: stats, network: network, test: test, now: now,
                          appVersion: "0.3.1", osVersion: "Version 26.0 (Build 25A1)", includeNetworkDetails: details)
}

/// Statistics with a connection to 10.0.0.2 → 2001:db8::1 and an IP inside a note.
private func diagnosedStats() -> SessionStatistics {
    var s = SessionStatistics()
    s.sessionStart = now - 120
    s.lastObservation = ConnectionObservation(localAddress: IPAddress(string: "10.0.0.2"), localPort: 50123,
                                              remoteAddress: IPAddress(string: "2001:db8::1"), remotePort: 443)
    var classification = ClassificationResult(classification: .nonTunnelInterface(name: "en0"))
    classification.notes = ["Route lookup chose 192.168.1.20."]
    classification.interfaceNames = ["en0"]
    s.classification = classification
    return s
}

@Suite struct StatisticsReportTests {
    @Test func containsHeaderAndEverySection() {
        let text = report()
        #expect(text.hasPrefix("Awake & Online Statistics\n"))
        #expect(text.contains("App version: 0.3.1"))
        #expect(text.contains("macOS: Version 26.0 (Build 25A1)"))
        #expect(text.contains("Report time: 2027-01-15T08:00:00Z"))
        for heading in ["OVERVIEW", "CONNECTIVITY", "APPLICATION NETWORK USAGE", "CONNECTION DIAGNOSTICS", "MOUSE JIGGLER",
                        "TRANSFER TEST", "SYSTEM NETWORK USAGE", "INTERFACES (IN TOTALS)",
                        "TUNNEL AND BRIDGE INTERFACES (NOT IN TOTALS)"] {
            #expect(text.contains("\n\(heading)\n"), "missing \(heading)")
        }
    }

    @Test func missingValuesAreDashesNotZeros() {
        let text = report()
        for line in ["Started: —", "Elapsed: —", "Availability: —", "Average response time: —",
                     "Route: —", "Local address: —", "Budget left: —",
                     "Current download / upload: —", "Power assertion: Not held"] {
            #expect(text.contains("\n\(line)\n"), "missing \(line)")
        }
        // System totals before two samples are unavailable, not "0 B".
        let system = text.components(separatedBy: "SYSTEM NETWORK USAGE")[1]
        #expect(system.contains("Downloaded: —") && !system.contains("Downloaded: 0 B"))
    }

    @Test func perInterfaceAndTunnelsListedSeparately() {
        var n = NetworkMonitorStatistics()
        let flags: InterfaceFlags = [.up, .running, .broadcast]
        n.ingest([InterfaceCounterSample(name: "en0", index: 4, flags: flags, bytesIn: 0, bytesOut: 0),
                  InterfaceCounterSample(name: "utun4", index: 20, flags: [.up, .pointToPoint], bytesIn: 0, bytesOut: 0)], at: now - 2)
        n.ingest([InterfaceCounterSample(name: "en0", index: 4, flags: flags, bytesIn: 4000, bytesOut: 2000),
                  InterfaceCounterSample(name: "utun4", index: 20, flags: [.up, .pointToPoint], bytesIn: 1000, bytesOut: 0)], at: now)
        let text = report(network: n)
        let parts = text.components(separatedBy: "TUNNEL AND BRIDGE INTERFACES (NOT IN TOTALS)")
        #expect(parts[0].contains("en0: ↓ 4.0 KB ↑ 2.0 KB, current 2.0 KB/s / 1.0 KB/s"))
        #expect(parts[1].contains("utun4: ↓ 1.0 KB ↑ 0 B"))
        #expect(!parts[0].contains("utun4"))
        #expect(text.contains("Combined: 6.0 KB"))
    }

    @Test func redactsAddressesAndCustomEndpointsByDefault() {
        let context = StatisticsReport.Context(sessionStatus: "Running", connectivity: .reachable,
                                               endpoint: "https://user:pw@status.corp.example/ping?token=abc",
                                               transferEndpoint: "https://files.corp.example/1GB")
        let text = report(context, stats: diagnosedStats())
        for secret in ["10.0.0.2", "2001:db8::1", "192.168.1.20", "corp.example", "token", "abc", "pw"] {
            #expect(!text.contains(secret), "leaked \(secret)")
        }
        #expect(text.contains("Local address: [redacted] port 50123"))
        #expect(text.contains("Notes: Route lookup chose [redacted]."))
        #expect(text.contains("Endpoint: Custom endpoint [redacted]"))
        #expect(text.contains("Route: Non-tunnel interface (en0)"))   // interface names are kept
        #expect(text.contains("Network details: redacted"))
    }

    @Test func includingDetailsStillDropsCredentialsAndParameters() {
        let context = StatisticsReport.Context(sessionStatus: "Running",
                                               endpoint: "https://user:pw@status.corp.example/ping?token=abc#frag")
        let text = report(context, stats: diagnosedStats(), details: true)
        #expect(text.contains("Local address: 10.0.0.2 port 50123"))
        #expect(text.contains("Remote address: 2001:db8::1 port 443"))
        #expect(text.contains("Endpoint: https://status.corp.example/ping?token=%5Bredacted%5D#%5Bredacted%5D")
                || text.contains("Endpoint: https://status.corp.example/ping?token=[redacted]#[redacted]"))
        #expect(!text.contains("user") && !text.contains("pw@") && !text.contains("abc"))
    }

    @Test func explainsWhyTheMouseDidNotMove() {
        var s = SessionStatistics()
        #expect(report(stats: s).contains("Last attempt: —\nCompleted cycles: 0\nSkipped attempts: 0\nLast skip reason: —"))
        s.recordMouse(.needsPermission, at: now)
        #expect(report(stats: s).contains("Accessibility: Not granted\nLast attempt: 2027-01-15T08:00:00Z\nCompleted cycles: 0\nSkipped attempts: 1\nLast skip reason: No Accessibility permission"))
    }

    @Test func presetsAreShownByName() {
        let context = StatisticsReport.Context(sessionStatus: "Running", endpoint: EndpointPreset.google.url)
        #expect(report(context).contains("Endpoint: Google Connectivity Check"))
    }

    @Test func ipRedactionLeavesTimesAndNumbersAlone() {
        let input = "at 10:15:30, HTTP 200, 2027-01-15T08:00:00Z, fe80::1%en0 and 10.0.0.2: done 1.5 MB"
        #expect(StatisticsReport.redactIPAddresses(input)
                == "at 10:15:30, HTTP 200, 2027-01-15T08:00:00Z, [redacted] and [redacted]: done 1.5 MB")
    }
}
