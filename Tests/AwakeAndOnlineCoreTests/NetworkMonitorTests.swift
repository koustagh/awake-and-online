import Foundation
import Testing
@testable import AwakeAndOnlineCore
import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private let upFlags: InterfaceFlags = [.up, .running, .broadcast]

private func en(_ name: String, index: Int, _ bytesIn: UInt64, _ bytesOut: UInt64,
                flags: InterfaceFlags = upFlags) -> InterfaceCounterSample {
    InterfaceCounterSample(name: name, index: index, flags: flags, bytesIn: bytesIn, bytesOut: bytesOut)
}

private func en(_ bytesIn: UInt64, _ bytesOut: UInt64) -> InterfaceCounterSample {
    en("en0", index: 4, bytesIn, bytesOut)
}

// MARK: - Counter aggregation (deterministic)

@Suite struct NetworkMonitorStatisticsTests {
    @Test func firstSampleIsBaselineOnly() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(5_000_000, 1_000_000)], at: t0)
        #expect(n.bytesIn == 0 && n.bytesOut == 0)
        #expect(n.currentInRate == nil && n.averageInRate == nil && n.peakInRate == nil)
        #expect(n.interfaces["en0"]?.isPresent == true)
    }

    @Test func deltasRatesAverageAndPeak() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(1000, 100)], at: t0)
        n.ingest([en(5000, 300)], at: t0 + 2)      // +4000 / +200 over 2 s
        #expect(n.bytesIn == 4000 && n.bytesOut == 200)
        #expect(n.currentInRate == 2000 && n.currentOutRate == 100)
        n.ingest([en(6000, 1300)], at: t0 + 4)     // +1000 / +1000
        #expect(n.bytesIn == 5000 && n.bytesOut == 1200)
        #expect(n.currentInRate == 500 && n.currentOutRate == 500)
        #expect(n.peakInRate == 2000 && n.peakOutRate == 500)
        #expect(n.averageInRate == 1250 && n.averageOutRate == 300)
        #expect(n.interfaces["en0"]?.peakInRate == 2000)
    }

    @Test func counterResetCountsZeroAndRebaselines() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(10_000, 10_000)], at: t0)
        n.ingest([en(500, 200)], at: t0 + 2)       // went backwards: reset
        #expect(n.bytesIn == 0 && n.bytesOut == 0 && n.counterResets == 1)
        n.ingest([en(1500, 400)], at: t0 + 4)
        #expect(n.bytesIn == 1000 && n.bytesOut == 200)
    }

    @Test func recreatedInterfaceWithNewIndexIsAReset() {
        var n = NetworkMonitorStatistics()
        n.ingest([en("utun3", index: 20, 100, 100)], at: t0)
        n.ingest([en("utun3", index: 21, 900, 900)], at: t0 + 2)  // larger, but a new interface
        #expect(n.interfaces["utun3"]?.bytesIn == 0)
        #expect(n.interfaces["utun3"]?.counterResets == 1)
    }

    @Test func disappearingInterfaceKeepsTotalsAndRebaselinesOnReturn() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0), en("en5", index: 9, 100, 100)], at: t0)
        n.ingest([en(0, 0), en("en5", index: 9, 600, 100)], at: t0 + 2)
        n.ingest([en(0, 0)], at: t0 + 4)
        #expect(n.interfaces["en5"]?.isPresent == false)
        #expect(n.interfaces["en5"]?.bytesIn == 500)
        #expect(n.interfaces["en5"]?.inRate == nil)
        // Back with fresh counters: baseline only, nothing counted, not a reset.
        n.ingest([en(0, 0), en("en5", index: 12, 50, 50)], at: t0 + 6)
        #expect(n.interfaces["en5"]?.isPresent == true)
        #expect(n.interfaces["en5"]?.bytesIn == 500)
        #expect(n.counterResets == 0)
        #expect(n.bytesIn == 500)
    }

    @Test func newInterfaceMidSessionStartsAsBaseline() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0)], at: t0)
        n.ingest([en(0, 0), en("en7", index: 30, 9_999_999, 9_999_999)], at: t0 + 2)
        #expect(n.bytesIn == 0)
        n.ingest([en(0, 0), en("en7", index: 30, 10_000_999, 9_999_999)], at: t0 + 4)
        #expect(n.bytesIn == 1000)
    }

    @Test func tunnelBridgeAndLoopbackAreNotAddedToTotals() {
        var n = NetworkMonitorStatistics()
        let samples: (UInt64) -> [InterfaceCounterSample] = { v in [
            en("en0", index: 4, v, v),
            en("utun4", index: 20, v, v, flags: [.up, .pointToPoint]),
            en("bridge0", index: 8, v, v),
            en("lo0", index: 1, v, v, flags: [.up, .loopback]),
        ] }
        n.ingest(samples(0), at: t0)
        n.ingest(samples(1000), at: t0 + 1)
        #expect(n.bytesIn == 1000 && n.bytesOut == 1000)   // en0 only, no double counting
        #expect(n.interfaces["utun4"]?.bytesIn == 1000)    // still shown per interface
        #expect(n.interfaces["utun4"]?.countsTowardTotal == false)
        #expect(n.interfaces["bridge0"]?.countsTowardTotal == false)
        #expect(n.interfaces["lo0"]?.countsTowardTotal == false)
    }

    @Test func interruptDropsTheGap() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0)], at: t0)
        n.ingest([en(1000, 0)], at: t0 + 2)
        n.interrupt()                                      // paused
        #expect(n.currentInRate == nil)
        n.ingest([en(50_000, 0)], at: t0 + 100)           // baseline after pause
        n.ingest([en(51_000, 0)], at: t0 + 102)
        #expect(n.bytesIn == 2000 && n.measuredTime == 4)
        #expect(n.counterResets == 0)
    }

    @Test func nonIncreasingTimeCountsNothing() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0)], at: t0)
        n.ingest([en(1000, 0)], at: t0)
        #expect(n.bytesIn == 0 && n.currentInRate == nil)
    }
}

@Suite struct SystemInterfaceCountersTests {
    /// Reads real counters (read-only, sends nothing).
    @Test func readsLoopback() {
        let samples = SystemInterfaceCounters().read()
        #expect(samples.contains { $0.name == "lo0" && $0.kind == .loopback })
    }

    /// The interface list alone has counters cut to 32 bits; ours must match what netstat shows.
    @Test func countersAreExact() throws {
        func netstat() throws -> [String: UInt64] {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
            p.arguments = ["-ibn"]
            p.standardOutput = pipe
            try p.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            var result: [String: UInt64] = [:]
            for line in text.split(separator: "\n") where line.contains("<Link#") {
                let c = line.split(separator: " ")
                // From the right: Coll, Obytes, Oerrs, Opkts, Ibytes. The address column can be missing.
                if c.count >= 10 { result[c[0].trimmingCharacters(in: ["*"])] = UInt64(c[c.count - 5]) }
            }
            return result
        }
        let before = try netstat(), ours = SystemInterfaceCounters().read(), after = try netstat()
        var compared = 0
        for sample in ours {
            guard let low = before[sample.name], let high = after[sample.name], high >= low else { continue }
            #expect((low...high).contains(sample.bytesIn), "\(sample.name)")
            compared += 1
        }
        #expect(compared > 0)
    }
}

// MARK: - Transfer Test budget (deterministic)

private let url = URL(string: "https://test.example/file")!

private func plan(budget: Int64 = 1000, limit: Int = 600, duration: TimeInterval = 30) -> TransferTestPlan {
    TransferTestPlan(url: url, responseLimit: limit, budget: budget, duration: duration, timeout: 10)
}

private func result(_ outcome: ProbeOutcome = .success(status: 200), sent: Int64 = 0, received: Int64) -> ProbeResult {
    ProbeResult(url: url, startedAt: t0, duration: 0.1, outcome: outcome,
                httpStatus: 200, bytesSent: sent, bytesReceived: received)
}

@Suite struct TransferTestBudgetTests {
    @Test func bodyLimitIsCappedByRemainingBudget() throws {
        var t = TransferTestStatistics(plan: plan(), startedAt: t0)
        #expect(try t.nextRequest(at: t0).get().bodyLimit == 600)
        t.record(result(sent: 100, received: 600), at: t0 + 1)
        #expect(try t.nextRequest(at: t0 + 1).get().bodyLimit == 300)
        #expect(t.remainingBudget == 300)
    }

    @Test func stopsWhenBudgetReached() {
        var t = TransferTestStatistics(plan: plan(), startedAt: t0)
        t.record(result(.responseTooLarge(limit: 600), received: 1000), at: t0 + 1)
        #expect(t.isRunning)  // capped responses are expected, not failures
        #expect(t.nextRequest(at: t0 + 1) == .failure(.budgetReached))
    }

    @Test func stopsWhenDurationReachedAndCapsTimeout() throws {
        let t = TransferTestStatistics(plan: plan(duration: 30), startedAt: t0)
        #expect(try t.nextRequest(at: t0 + 25).get().timeout == 5)
        #expect(t.nextRequest(at: t0 + 30) == .failure(.durationReached))
    }

    @Test func failureStopsTheTest() {
        var t = TransferTestStatistics(plan: plan(), startedAt: t0)
        #expect(t.record(result(.httpError(status: 500), received: 10), at: t0 + 1) == .failed("HTTP error 500"))
        #expect(!t.isRunning && t.endedAt == t0 + 1)
    }

    @Test func validationRejectsPresetsAndOutOfRangeLimits() throws {
        var s = AppSettings()
        #expect(s.transferValidationError == .transferEndpointMissing)
        s.transferEndpoint = EndpointPreset.google.url!
        #expect(s.transferValidationError == .transferEndpointIsPreset)
        s.transferEndpoint = "http://test.example/file"
        #expect(s.transferValidationError == .endpointNotHTTPS)
        s.transferEndpoint = "https://test.example/file"
        s.transferBudgetMB = 0
        #expect(s.transferValidationError == .transferBudgetOutOfRange)
        s.transferBudgetMB = 2
        let p = try s.transferTestPlan()
        #expect(p.budget == 2_000_000 && p.responseLimit == 10_240 * 1024 && p.duration == 30)
    }
}

// MARK: - Settings: presets and upgrade

@Suite struct PresetAndUpgradeTests {
    @Test func presetsMatchAndFill() {
        #expect(EndpointPreset.matching("https://www.apple.com/library/test/success.html") == .apple)
        #expect(EndpointPreset.matching(" https://www.google.com/generate_204 ") == .google)
        #expect(EndpointPreset.matching("https://example.com") == .custom)
        #expect(EndpointPreset.custom.url == nil)
        var s = AppSettings()
        s.endpoint = EndpointPreset.apple.url!
        #expect(s.probeValidationError == nil)
        #expect(!s.probeEnabled)  // choosing a preset never enables requests
    }

    @Test func settingsFromOlderVersionKeepValuesAndGetNewDefaults() throws {
        let old = #"{"jigglerEnabled":true,"keepAwakeEnabled":false,"probeEnabled":true,"endpoint":"https://x.example","method":"HEAD","probeInterval":120,"timeout":5,"bodyLimitKB":64,"jiggleDistance":3,"jiggleInterval":40}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        #expect(s.endpoint == "https://x.example" && s.method == .head && s.probeInterval == 120)
        #expect(!s.networkMonitorEnabled && s.monitorInterval == 2)
        #expect(s.transferBudgetMB == 50 && s.transferEndpoint.isEmpty)
    }

    @Test func monitorIntervalValidatedOnlyWhenEnabled() {
        var s = AppSettings()
        s.monitorInterval = 0
        #expect(s.validationError == nil)
        s.networkMonitorEnabled = true
        #expect(s.validationError == .monitorIntervalOutOfRange)
    }
}

// MARK: - Lifecycle and cleanup

final class FakeCounters: InterfaceCounterReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _reads = 0
    var reads: Int { lock.withLock { _reads } }
    func read() -> [InterfaceCounterSample] {
        lock.withLock {
            _reads += 1
            return [en(UInt64(_reads) * 1000, UInt64(_reads) * 100)]
        }
    }
}

@MainActor @Suite struct NetworkMonitorLifecycleTests {
    private func make(prober: FakeProber = FakeProber(), configure: (inout AppSettings) -> Void = { _ in })
        -> (SessionController, FakeCounters) {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.monitorInterval = 60  // exactly one sample per start
        configure(&settings)
        store.save(settings)
        let counters = FakeCounters()
        let c = SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(),
                                  store: store, counters: counters)
        return (c, counters)
    }

    @Test func monitorRunsOnlyWhenEnabledAndSessionRuns() async {
        let (c, counters) = make()
        c.start()
        await settle(30)
        #expect(!c.isMonitoring && counters.reads == 0)   // off by default
        c.settings.networkMonitorEnabled = true
        await until { counters.reads == 1 }
        #expect(c.isMonitoring)
        c.stop()
        #expect(!c.isMonitoring)
        await settle(30)
        #expect(counters.reads == 1)                      // nothing after Stop
    }

    @Test func monitorNeedsNoEndpointAndSendsNoRequests() async {
        let prober = FakeProber()
        let (c, counters) = make(prober: prober) { $0.networkMonitorEnabled = true; $0.keepAwakeEnabled = false }
        #expect(c.start())
        await until { counters.reads >= 1 }
        #expect(counters.reads == 1 && prober.calls == 0)
        c.stop()
    }

    @Test func suspendStopsMonitorAndResumeRestartsIt() async {
        let (c, counters) = make { $0.networkMonitorEnabled = true }
        c.start()
        await until { counters.reads == 1 }
        c.suspend(.systemSleep)
        #expect(!c.isMonitoring)
        c.resume(.systemSleep)
        await until { counters.reads == 2 }
        #expect(c.isMonitoring)
        c.stop()
    }

    @Test func transferTestStopsAtBudget() async {
        // 600 KB responses, 1 MB budget: request 1 gets 600 KB, request 2 is capped to the rest.
        let prober = FakeProber(bytesReceived: 600_000)
        let (c, _) = make(prober: prober) {
            $0.transferEndpoint = "https://test.example/file"
            $0.transferBudgetMB = 1
            $0.transferResponseLimitKB = 1000
        }
        c.transferSpacing = .zero
        #expect(c.startTransferTest())
        await until { !c.transferTest.isRunning }
        #expect(c.transferTest.stopReason == .budgetReached)
        #expect(prober.calls == 2)
        #expect(prober.bodyLimits == [1_000_000, 1_000_000 - 600_100])  // both capped by budget
        #expect(c.transferTest.totalBytes <= 1_000_000 + 100)  // only request headers may exceed it
        #expect(c.state == .stopped)                           // independent of the session
    }

    @Test func transferTestCanBeStoppedAndCancelsRequest() async {
        let prober = FakeProber(delay: .seconds(60))
        let (c, _) = make(prober: prober) { $0.transferEndpoint = "https://test.example/file" }
        c.startTransferTest()
        await until { prober.calls == 1 }
        c.stopTransferTest()
        #expect(c.transferTest.stopReason == .cancelled && !c.transferTest.isRunning)
        await until { prober.cancelled == 1 }
        #expect(prober.calls == 1)
    }

    @Test func pauseCancelsTransferTestAndInvalidConfigDoesNotStart() async {
        let (bad, _) = make()
        #expect(!bad.startTransferTest())
        #expect(bad.lastError == AppSettings.ValidationError.transferEndpointMissing.message)

        let prober = FakeProber(delay: .seconds(60))
        let (c, _) = make(prober: prober) { $0.transferEndpoint = "https://test.example/file" }
        c.startTransferTest()
        await until { prober.calls == 1 }
        c.suspend(.systemSleep)
        #expect(c.transferTest.stopReason == .cancelled)
        #expect(!c.startTransferTest())                       // not while paused
    }
}
