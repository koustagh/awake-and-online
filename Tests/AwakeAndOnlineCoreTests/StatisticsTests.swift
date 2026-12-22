import Foundation
import Testing
@testable import AwakeAndOnlineCore
import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_000_000)
private let url = URL(string: "https://example.test")!

private func result(_ outcome: ProbeOutcome, status: Int? = nil, duration: TimeInterval = 0.1,
                    sent: Int64 = 0, received: Int64 = 0) -> ProbeResult {
    ProbeResult(url: url, startedAt: t0, duration: duration, outcome: outcome, httpStatus: status,
                bytesSent: sent, bytesReceived: received)
}

@Suite struct StatisticsAggregationTests {
    @Test func countsAvailabilityAndResponseTimes() {
        var s = SessionStatistics()
        #expect(s.availability == nil && s.averageResponseTime == nil && s.lastRequestBytes == nil)

        s.record(result(.success(status: 200), status: 200, duration: 0.2, sent: 100, received: 1000), classification: nil)
        s.record(result(.httpError(status: 503), status: 503, duration: 0.4, sent: 100, received: 300), classification: nil)
        s.record(result(.timedOut, duration: 10), classification: nil)
        s.record(result(.cancelled, duration: 0.05, sent: 50), classification: nil)

        #expect(s.successCount == 1 && s.failureCount == 2 && s.cancelledCount == 1 && s.completedCount == 3)
        #expect(s.availability == 1.0 / 3.0)  // cancellation excluded
        #expect(s.bytesSent == 250 && s.bytesReceived == 1300 && s.totalBytes == 1550)
        #expect(s.lastRequestBytes == 50)
        // Only requests with an HTTP response contribute to response times.
        #expect(s.minResponseTime == 0.2 && s.maxResponseTime == 0.4)
        #expect(abs(s.averageResponseTime! - 0.3) < 1e-9)
        #expect(s.lastResponseTime == 0.4)  // last *response*, not the timeout
        #expect(s.lastStatus == nil && s.lastOutcome == .cancelled)
        #expect(s.lastRequestAt == t0.addingTimeInterval(0.05))
    }

    @Test func cancellationAndLateTransferAreNotDoubleCounted() {
        var s = SessionStatistics()
        s.recordCancellation()
        s.addLateTransfer(result(.cancelled, sent: 120, received: 80))
        #expect(s.cancelledCount == 1 && s.completedCount == 0 && s.availability == nil)
        #expect(s.bytesSent == 120 && s.bytesReceived == 80)
    }

    @Test func intervalAccumulator() {
        var a = IntervalAccumulator()
        a.begin(at: t0)
        a.begin(at: t0 + 5)  // ignored: already running
        #expect(a.total(at: t0 + 10) == 10)
        a.end(at: t0 + 10)
        a.end(at: t0 + 50)  // ignored: not running
        a.begin(at: t0 + 20)
        a.end(at: t0 + 25)
        #expect(a.total(at: t0 + 100) == 15 && !a.isRunning)
    }

    @Test func ratesUseActiveTime() {
        var s = SessionStatistics()
        s.sessionStart = t0
        s.paused.begin(at: t0 + 10)
        s.paused.end(at: t0 + 20)
        s.bytesSent = 2000
        s.bytesReceived = 10_000
        #expect(s.elapsed(at: t0 + 30) == 30 && s.activeDuration(at: t0 + 30) == 20)
        #expect(s.uploadRate(at: t0 + 30) == 100 && s.downloadRate(at: t0 + 30) == 500)
        #expect(SessionStatistics().uploadRate(at: t0) == nil)  // no session: unavailable, not zero
    }
}

@Suite struct StatFormatTests {
    @Test func bytes() {
        #expect(StatFormat.bytes(0) == "0 B")
        #expect(StatFormat.bytes(999) == "999 B")
        #expect(StatFormat.bytes(1000) == "1.0 KB")
        #expect(StatFormat.bytes(1_500_000) == "1.5 MB")
        #expect(StatFormat.bytes(2_500_000_000) == "2.5 GB")
        #expect(StatFormat.rate(1536) == "1.5 KB/s")
    }

    @Test func times() {
        #expect(StatFormat.duration(45) == "45s")
        #expect(StatFormat.duration(125) == "2m 05s")
        #expect(StatFormat.duration(3723) == "1h 02m 03s")
        #expect(StatFormat.responseTime(0.1234) == "123 ms")
        #expect(StatFormat.responseTime(1.234) == "1.23 s")
        #expect(StatFormat.percent(0.995) == "99.5 %")
    }
}

@MainActor @Suite struct SessionStatisticsLifecycleTests {
    private func controller(_ clock: TestClock, prober: FakeProber = FakeProber(),
                            configure: (inout AppSettings) -> Void = { _ in }) -> (SessionController, FakeJiggler) {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        configure(&settings)
        store.save(settings)
        let jiggler = FakeJiggler()
        let c = SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: jiggler, store: store,
                                  now: { clock.date })
        return (c, jiggler)
    }

    @Test func pausedAndKeepAwakeDurationsArePreservedAfterStop() {
        let clock = TestClock()
        let (c, _) = controller(clock)
        c.start()
        clock.advance(10)
        c.suspend(.systemSleep)
        clock.advance(5)
        c.resume(.systemSleep)
        clock.advance(5)
        c.stop()
        clock.advance(100)  // after Stop nothing keeps counting

        let s = c.statistics
        #expect(s.elapsed(at: clock.date) == 20)
        #expect(s.paused.total(at: clock.date) == 5)
        #expect(s.keepAwake.total(at: clock.date) == 15)  // assertion released while paused
        #expect(s.activeDuration(at: clock.date) == 15)
    }

    @Test func startResetsStatistics() {
        let clock = TestClock()
        let (c, jiggler) = controller(clock) { $0.jigglerEnabled = true }
        c.start()
        jiggler.onAttempt?(.moved)
        c.suspend(.sessionInactive)
        clock.advance(3)
        c.resume(.sessionInactive)
        c.stop()
        #expect(c.statistics.mouseCycles == 1 && c.statistics.paused.total(at: clock.date) == 3)

        clock.advance(60)
        c.start()
        #expect(c.statistics.sessionStart == clock.date && c.statistics.sessionEnd == nil)
        #expect(c.statistics.mouseCycles == 0 && c.statistics.paused.total(at: clock.date) == 0)
        c.stop()
    }

    @Test func mouseCyclesCountOnlyWhileRunning() {
        let (c, jiggler) = controller(TestClock()) { $0.jigglerEnabled = true }
        jiggler.onAttempt?(.moved)  // before start
        c.start()
        jiggler.onAttempt?(.moved)
        jiggler.onAttempt?(.moved)
        c.suspend(.systemSleep)
        jiggler.onAttempt?(.moved)
        c.resume(.systemSleep)
        c.stop()
        jiggler.onAttempt?(.moved)
        #expect(c.statistics.mouseCycles == 2)
    }

    @Test func skippedMouseAttemptsKeepTheirReason() {
        let clock = TestClock()
        let (c, jiggler) = controller(clock) { $0.jigglerEnabled = true }
        c.start()
        #expect(c.statistics.lastMouseAttemptAt == nil && c.statistics.lastMouseSkip == nil)
        clock.advance(30)
        jiggler.onAttempt?(.needsPermission)
        clock.advance(30)
        jiggler.onAttempt?(.userActive)
        clock.advance(30)
        jiggler.onAttempt?(.moved)
        let s = c.statistics
        #expect(s.mouseCycles == 1 && s.mouseSkipped == 2)
        #expect(s.lastMouseSkip == .userActive && s.lastMouseAttemptAt == clock.date)
        c.stop()
        c.start()
        #expect(c.statistics.mouseSkipped == 0 && c.statistics.lastMouseSkip == nil)
        c.stop()
    }

    @Test func stopCountsInFlightRequestAsCancelledOnce() async {
        let (c, _) = controller(TestClock(), prober: FakeProber(delay: .seconds(5))) {
            $0.probeEnabled = true
            $0.endpoint = "https://example.test"
        }
        c.start()
        try? await Task.sleep(for: .milliseconds(50))
        c.stop()
        c.stop()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(c.statistics.cancelledCount == 1 && c.statistics.completedCount == 0)
        #expect(c.statistics.availability == nil)
    }

    @Test func lateCancelledTransferAddsBytesOnly() async {
        let prober = FakeProber(delay: .milliseconds(150), ignoresCancellation: true)
        let (c, _) = controller(TestClock(), prober: prober) {
            $0.probeEnabled = true
            $0.endpoint = "https://example.test"
        }
        c.start()
        try? await Task.sleep(for: .milliseconds(30))
        c.stop()
        try? await Task.sleep(for: .milliseconds(300))
        let s = c.statistics
        #expect(s.cancelledCount == 1 && s.successCount == 0)
        #expect(s.bytesSent == 100 && s.bytesReceived == 200)  // bytes really moved, counted once
    }
}
