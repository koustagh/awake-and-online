import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: TimeInterval) -> Moment { Moment(date: t0 + seconds, uptime: 500 + seconds) }

/// Feeds one sample every 2 s, as the app does by default.
private struct Feed {
    var watch: TransferWatch
    var time: TimeInterval = 0

    init(up: Bool = true, down: Bool = false, minutes: Int = 5) {
        var s = AppSettings()
        s.transferWatchUpload = up
        s.transferWatchDownload = down
        s.transferWatchMinutes = minutes
        watch = TransferWatch(s)!
    }

    /// Rates in KB/s.
    mutating func run(_ seconds: TimeInterval, up: Double = 0, down: Double = 0) -> [TransferWatch.Alert] {
        var alerts: [TransferWatch.Alert] = []
        for _ in 0..<Int(seconds / 2) {
            time += 2
            alerts += watch.ingest(TrafficSample(bytesIn: UInt64(down * 2_000), bytesOut: UInt64(up * 2_000), duration: 2), at: at(time))
        }
        return alerts
    }
}

@Suite struct TransferWatchTests {
    @Test func offByDefault() {
        #expect(AppSettings().watchedDirections.isEmpty && TransferWatch(AppSettings()) == nil)
    }

    @Test func oneAlertWhenActivityStopsAndOneWhenItResumes() {
        var f = Feed()
        #expect(f.run(600, up: 900) == [.started(.upload, since: t0)] && f.watch.status(.upload) == .active(since: t0, resumed: false))
        #expect(f.run(290, up: 4).isEmpty && f.watch.status(.upload) == .slowing(since: t0 + 600))
        #expect(f.run(20, up: 4) == [.low(.upload, since: t0 + 600)])
        #expect(f.run(7_200, up: 4).isEmpty)                         // never repeated
        #expect(f.run(50, up: 900).isEmpty && f.run(20, up: 900) == [.resumed(.upload)])
        let log = f.watch.summary
        #expect(log.periodCount == 1 && log.periods[0].resumed && log.periods[0].start == t0 + 600)
        #expect(log.periods[0].duration == 7_510 && log.periods[0].end == t0 + 8_110)
    }

    @Test func withoutSustainedActivityThereIsNoAlert() {
        var f = Feed()
        #expect(f.run(3_600, up: 3).isEmpty)
        for _ in 0..<20 { #expect(f.run(20, up: 900).isEmpty && f.run(60, up: 1).isEmpty) }  // bursts
        #expect(f.watch.status(.upload) == .waiting && f.watch.summary.periodCount == 0)
    }

    @Test func pausesBetweenChunksAreNotLow() {
        var f = Feed(minutes: 1)
        _ = f.run(120, up: 900)
        for _ in 0..<60 { #expect(f.run(6, up: 0).isEmpty && f.run(4, up: 900).isEmpty) }
        for _ in 0..<20 { #expect(f.run(50, up: 0).isEmpty && f.run(10, up: 900).isEmpty) }
        #expect(f.watch.summary.periodCount == 0)
    }

    @Test func burstsDuringALowPeriodDoNotEndIt() {
        var f = Feed(minutes: 1)
        _ = f.run(120, up: 900)
        #expect(f.run(70).count == 1)
        for _ in 0..<30 { #expect(f.run(20, up: 900).isEmpty && f.run(40).isEmpty) }
        #expect(f.watch.summary.periodCount == 1 && f.watch.summary.periods[0].duration == 1_870)
    }

    @Test func directionsAreIndependent() {
        var f = Feed(up: true, down: true, minutes: 1)
        #expect(f.run(120, up: 900, down: 900).count == 2)
        #expect(f.run(120, up: 900, down: 2) == [.low(.download, since: t0 + 120)])
        #expect(f.watch.status(.upload) == .active(since: t0, resumed: false))
        var only = Feed(up: false, down: true, minutes: 1)
        _ = only.run(120, up: 900, down: 900)
        #expect(only.run(600, up: 0, down: 900).isEmpty)             // upload isn't watched
    }

    @Test func unmeasuredTimeIsNeverLow() {
        var f = Feed()
        _ = f.run(120, up: 900)
        #expect(f.run(280).isEmpty)
        f.watch.interrupt()                                          // sleep
        f.time += 30_000
        #expect(f.run(280).isEmpty)                                  // a full five minutes of evidence again
        #expect(f.run(30) == [.low(.upload, since: t0 + 30_400)])
        f.watch.interrupt()
        let period = f.watch.summary.periods[0]
        #expect(!period.resumed && period.end == t0 + 30_710 && period.duration == 310)
        f.time += 5_000
        #expect(f.run(3_600).isEmpty && f.watch.summary.periodCount == 1)
        #expect(f.run(80, up: 900) == [.resumed(.upload)])
    }

    @Test func logIsBoundedAndReadsAnything() throws {
        var f = Feed(minutes: 1)
        for n in 0..<50 { _ = f.run(80, up: 900); _ = f.run(70 + Double(n) * 10) }
        #expect(f.watch.summary.periods.count == 20 && f.watch.summary.periodCount == 50)
        let data = try JSONEncoder().encode(f.watch.summary)
        #expect(try JSONDecoder().decode(TransferWatchLog.self, from: data) == f.watch.summary)
        #expect(data.count < 5_000)
        for text in ["{}", "[]", #"{"thresholdKB":50,"directions":["sideways"],"periods":[{"direction":"sideways"}]}"#] {
            #expect(try JSONDecoder().decode([TransferWatchLog].self, from: Data("[\(text)]".utf8)).first?.periods.isEmpty == true)
        }
    }

    @Test func wordingNeverClaimsAnUploadFailed() {
        var period = LowActivityPeriod(direction: .upload, start: t0, end: t0 + 300, duration: 300)
        let text = TransferWatchDisplay.alert(period, thresholdKB: 50) { _ in "3:01" }
        #expect(text.title == "Upload activity below 50 KB/s")
        #expect(text.body == "Since 3:01, about 5 min. This is all traffic of this Mac, so it doesn't show whether a transfer finished or stopped.")
        period.endpointUnreachable = true
        #expect(TransferWatchDisplay.alert(period, thresholdKB: 50).body.hasSuffix("Around the start, the endpoint didn't respond."))
        period.noNetwork = true
        #expect(TransferWatchDisplay.context(period) == "Around the start, macOS reported no network connection")
        #expect(TransferWatchDisplay.title(period) { _ in "3:01" } == "Upload: about 5 min or longer, from 3:01")
    }

    @Test func settingsAreValidatedOnlyWhenUsedAndKept() throws {
        var s = AppSettings()
        s.transferWatchThresholdKB = 0
        #expect(s.validationError == nil)
        s.transferWatchUpload = true
        #expect(s.validationError == .transferWatchThresholdOutOfRange)
        s.transferWatchThresholdKB = 200
        s.transferWatchMinutes = 0
        #expect(s.validationError == .transferWatchMinutesOutOfRange)
        s.transferWatchMinutes = 10
        #expect(s.validationError == nil)
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)) == s)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).transferWatchThresholdKB == 50)
    }
}

// MARK: - Controller

/// Every read moves the clock by one sampling interval and the counters by the current rates,
/// so hours pass in milliseconds through the app's own loop.
private final class World: InterfaceCounterReading, @unchecked Sendable {
    private let lock = NSLock()
    private var _seconds: TimeInterval = 0, _up: UInt64 = 0, _limit: TimeInterval = 0
    private var _in: UInt64 = 0, _out: UInt64 = 0
    var isPresent = true
    var seconds: TimeInterval { lock.withLock { _seconds } }

    /// Lets `duration` seconds pass with an upload of `up` bytes per second.
    func plan(_ duration: TimeInterval, up: UInt64) { lock.withLock { _limit = _seconds + duration; _up = up } }
    var isDone: Bool { lock.withLock { _seconds >= _limit } }
    func skip(_ duration: TimeInterval) { lock.withLock { _seconds += duration; _limit = _seconds } }

    func read() -> [InterfaceCounterSample] {
        lock.withLock {
            if _seconds < _limit { _seconds += 1; _out += _up; _in += 100 }
            let lo = InterfaceCounterSample(name: "lo0", index: 1, flags: [.up, .running, .loopback], bytesIn: 1, bytesOut: 1)
            let tunnel = InterfaceCounterSample(name: "utun4", index: 20, flags: [.up, .running, .pointToPoint], bytesIn: _in, bytesOut: _out)
            let wifi = InterfaceCounterSample(name: "en0", index: 4, flags: [.up, .running, .broadcast], bytesIn: _in, bytesOut: _out)
            return isPresent ? [lo, tunnel, wifi] : [lo]
        }
    }
}

private final class SwitchProber: HTTPProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var _fails = false
    var fails: Bool { get { lock.withLock { _fails } } set { lock.withLock { _fails = newValue } } }
    func probe(_ request: ProbeRequest) async -> ProbeResult {
        let fails = fails
        return ProbeResult(url: request.url, startedAt: t0, duration: 0.01, outcome: fails ? .timedOut : .success(status: 200), httpStatus: fails ? nil : 200)
    }
    func resetConnections() {}
}

@MainActor @Suite struct TransferWatchControllerTests {
    private let world = World()
    private let notifier = FakeNotifier()

    private func controller(prober: any HTTPProbing = FakeProber(), configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.endpoint = "https://example.test/health"
        settings.networkMonitorEnabled = true
        settings.transferWatchUpload = true
        settings.transferWatchMinutes = 2
        settings.notificationsEnabled = true
        configure(&settings)
        store.save(settings)
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        let world = world
        let c = SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store,
                                  counters: world, history: HistoryStore(fileURL: url), notifier: notifier,
                                  now: { t0 + world.seconds }, uptime: { world.seconds })
        c.monitorPause = { _ in await Task.yield() }
        return c
    }

    // MARK: Recovery

    /// One check at the current moment, as the controller reports it.
    private func check(_ c: SessionController, _ prober: SwitchProber, fails: Bool) async {
        prober.fails = fails
        let before = c.statistics.completedCount
        c.settings.probeEnabled = false
        c.settings.probeEnabled = true
        await until { c.statistics.completedCount > before }
    }

    @Test func saysThatActivityStayedLowAfterTheEndpointCameBack() async throws {
        let prober = SwitchProber(), c = controller(prober: prober) { $0.probeEnabled = true; $0.probeInterval = 900; $0.transferWatchMinutes = 5 }
        c.start()
        await until { c.statistics.completedCount == 1 }
        await pass(300, up: 1_000_000)
        await check(c, prober, fails: false)
        await pass(30, up: 1_000_000)
        await pass(30, up: 100)
        await check(c, prober, fails: true)
        await pass(60, up: 100)
        await check(c, prober, fails: true)
        await pass(60, up: 100)
        await check(c, prober, fails: false)
        await pass(600, up: 100)
        c.stop()
        // The low period reached its five minutes after the response: one notification, not two.
        #expect(notifier.posts == ["Endpoint check failed", "Endpoint responded again", "Upload activity still low"])
        let s = try #require(c.history.first), r = try #require(s.transferWatch?.recoveries?.first)
        #expect(s.transferWatch?.recoveries?.count == 1 && !r.resumed && abs(r.duration - 600) <= 20)
        #expect(s.timeline?.events.contains { $0.kind == .uploadStillLow } == true)
        let report = SessionReport(s) { _ in "3:22" }
        #expect(report.headline == "Endpoint responded again at 3:22. Upload activity remained low for the following \(ConnectivityDisplay.duration(r.duration)).")
        #expect(report.issues.map { $0.observations.map(\.title) } == [["Upload activity stayed low after the endpoint responded", "2 checks got no response"]])
        #expect(try JSONDecoder().decode(TransferWatchLog.self, from: JSONEncoder().encode(#require(s.transferWatch))) == s.transferWatch)
    }

    @Test func resumedActivityIsNotAStuckTransfer() async {
        let prober = SwitchProber(), c = controller(prober: prober) { $0.probeEnabled = true; $0.probeInterval = 900; $0.transferWatchMinutes = 5 }
        c.start()
        await until { c.statistics.completedCount == 1 }
        await pass(300, up: 1_000_000)
        await check(c, prober, fails: true)
        await pass(120, up: 0)
        await check(c, prober, fails: false)
        await pass(60, up: 0)
        await pass(120, up: 1_000_000)
        await pass(400, up: 0)                                       // a later drop has another reason
        c.stop()
        #expect(c.history.first?.transferWatch?.recoveries == nil && c.history.first?.transferWatch?.periodCount == 1)
    }

    @Test func onlyADropAroundTheSilenceCounts() {
        func recoveries(_ body: (inout Feed) -> Void) -> [TransferRecovery]? {
            var f = Feed()
            _ = f.run(300, up: 900)
            body(&f)
            _ = f.run(900, up: 1)
            return f.watch.summary.recoveries
        }
        func outage(_ f: inout Feed, lastAnswer: TimeInterval?) {
            f.watch.checkFailed(at: at(f.time), lastAnswer: lastAnswer.map(at))
            _ = f.run(60, up: 1)
            f.watch.checkAnswered(at: at(f.time))
        }
        #expect(recoveries { outage(&$0, lastAnswer: 290) }?.count == 1)
        // The endpoint still answered after the traffic had stopped.
        #expect(recoveries { _ = $0.run(120, up: 1); outage(&$0, lastAnswer: 410) } == nil)
        // No answer before: nothing shows that the endpoint became silent.
        #expect(recoveries { outage(&$0, lastAnswer: nil) } == nil)
        // It never answered again.
        #expect(recoveries { $0.watch.checkFailed(at: at($0.time), lastAnswer: at(290)) } == nil)
        // The Mac slept in between.
        #expect(recoveries { outage(&$0, lastAnswer: 290); _ = $0.run(100, up: 1); $0.watch.interrupt() } == nil)
        // Silent again before anything could be said: the time counts from the last answer.
        let again = recoveries { outage(&$0, lastAnswer: 290); _ = $0.run(100, up: 1); outage(&$0, lastAnswer: 360) }
        #expect(again?.count == 1 && again?.first?.firstFailure == t0 + 300 && again?.first?.response == t0 + 520)
    }

    @Test func recoveryWordingClaimsNoCauseAndNoFailure() {
        var r = TransferRecovery(direction: .upload, firstFailure: t0, response: t0 + 480, end: t0 + 1_080, duration: 600)
        let text = TransferWatchDisplay.stillLow(r, thresholdKB: 50) { _ in "03:22" }
        #expect(text.title == "Upload activity still low")
        #expect(text.body == "Endpoint responded again at 03:22. Upload activity remained low for the following 10 min. Low is below 50 KB/s on average for the whole Mac, so it doesn't show whether a transfer failed or finished.")
        r.resumed = true
        #expect(TransferWatchDisplay.sequence(r) { _ in "03:22" }.hasSuffix("10 min, then resumed."))
    }

    // MARK: Auto-Stop

    private func autoStop(_ s: inout AppSettings) {
        s.autoStopEnabled = true
        s.autoStopMinutes = 10
    }

    /// Lets time pass until the session has ended or `duration` is over.
    private func passUntilStopped(_ c: SessionController, _ duration: TimeInterval, up: UInt64) async {
        world.plan(duration, up: up)
        await until { world.isDone || c.state == .stopped }
    }

    @Test func endsAfterSustainedLowActivityAndSaysWhy() async throws {
        let c = controller { autoStop(&$0) }
        c.start()
        await pass(300, up: 1_000_000)
        await passUntilStopped(c, 3_000, up: 100)
        #expect(c.state == .stopped)
        let s = try #require(c.history.first)
        #expect(abs(s.duration - 900) <= 15 && s.endReason == .manual && s.automaticEnd?.kind == .lowActivity)
        #expect(s.timeline?.events.last?.kind == .autoStopped)
        #expect(notifier.posts == ["Upload activity below 50 KB/s", "Session: ended after low activity"])
        let report = SessionReport(s)
        #expect(report.headline == "Ended after low activity." && report.issues.isEmpty)
        #expect(report.entries.last?.detail?.contains("doesn't show whether a transfer finished") == true)
        #expect(HistoryCSV.export([s]).contains("lowActivity"))
        await settle(50)
        #expect(c.state == .stopped)                                 // never started again
    }

    @Test func autoStopIsOffByDefaultAndNeedsActivityFirst() async {
        let off = controller()
        off.start()
        await pass(300, up: 1_000_000)
        await pass(8_000, up: 0)
        #expect(off.state == .running)
        off.stop()
        let c = controller { autoStop(&$0) }
        c.start()
        await pass(8_000, up: 100)
        #expect(c.state == .running && c.autoStopCountdown == nil)
        c.stop()
    }

    @Test func pausesAndChunksDoNotEndASession() async {
        let c = controller { autoStop(&$0); $0.autoStopMinutes = 5 }
        c.start()
        await pass(120, up: 1_000_000)
        for _ in 0..<20 { await pass(240, up: 0); await pass(30, up: 1_000_000) }   // pauses
        for _ in 0..<60 { await pass(40, up: 0); await pass(20, up: 900_000) }      // chunks
        #expect(c.state == .running)
        c.stop()
    }

    @Test func aShortBurstOfAnotherAppDoesNotKeepItRunning() async {
        let c = controller { autoStop(&$0) }
        c.start()
        await pass(120, up: 1_000_000)
        await pass(400, up: 0)
        await pass(10, up: 200_000)
        await passUntilStopped(c, 260, up: 0)
        #expect(c.state == .stopped)
    }

    @Test func sleepAndALostNetworkStartTheQuietTimeAgain() async {
        let c = controller { autoStop(&$0) }
        c.networkPathChanged(PathSummary(status: "online", interfaces: []))
        c.start()
        await pass(120, up: 1_000_000)
        await pass(500, up: 0)
        c.suspend(.systemSleep)
        world.skip(20_000)
        c.resume(.systemSleep)
        await pass(500, up: 0)
        #expect(c.state == .running)
        c.networkPathChanged(PathSummary(status: "offline", interfaces: []))
        await pass(5_000, up: 0)
        #expect(c.state == .running)
        c.networkPathChanged(PathSummary(status: "online", interfaces: []))
        await pass(500, up: 0)
        #expect(c.state == .running)
        await passUntilStopped(c, 200, up: 0)
        #expect(c.state == .stopped)
    }

    @Test func aSilentEndpointIsNotAFinishedTransfer() async {
        let c = controller(prober: FakeProber(outcome: .timedOut)) { autoStop(&$0); $0.probeEnabled = true }
        c.start()
        await pass(120, up: 1_000_000)
        await until { c.statistics.failureCount > 0 }
        await pass(5_000, up: 0)
        #expect(c.state == .running)
        c.stop()
    }

    @Test func bothDirectionsHaveToBeQuiet() {
        var f = Feed(up: true, down: true)
        _ = f.run(300, up: 900, down: 900)
        _ = f.run(1_200, up: 0, down: 900)
        #expect(f.watch.quiet(at: at(f.time)) == nil)
        _ = f.run(600)
        #expect(f.watch.quiet(at: at(f.time)).map { abs($0.uptime - 2_000) <= 10 } == true)
        // One direction that was never busy doesn't hold the session.
        var only = Feed(up: true, down: true)
        _ = only.run(300, up: 900, down: 1)
        _ = only.run(600)
        #expect(only.watch.quiet(at: at(only.time)) != nil)
    }

    @Test func olderFilesAndNewerReasonsStayReadable() throws {
        func decode(_ text: String) throws -> AutomaticEnd { try JSONDecoder().decode(AutomaticEnd.self, from: Data(text.utf8)) }
        #expect(try decode(#"{"kind":"somethingNew"}"#).kind == .other && decode("[]").kind == .other)
        let end = AutomaticEnd.lowActivity([.upload, .download], thresholdKB: 50, minutes: 15)
        #expect(try JSONDecoder().decode(AutomaticEnd.self, from: JSONEncoder().encode(end)) == end)
        #expect(end.explanation == "Upload and download activity of this Mac stayed below 50 KB/s on average for 15 min. It doesn't show whether a transfer finished.")
        var s = AppSettings()
        s.transferWatchUpload = true
        s.autoStopEnabled = true
        s.autoStopMinutes = 1
        #expect(s.validationError == .autoStopMinutesOutOfRange && !s.isAutoStopActive)
    }

    private func pass(_ duration: TimeInterval, up: UInt64) async {
        world.plan(duration, up: up)
        await until { world.isDone }
    }

    @Test func alertsAreNotRepeatedAndGoToTimelineAndHistory() async throws {
        let c = controller()
        c.networkPathChanged(PathSummary(status: "online", interfaces: []))
        c.start()
        await pass(300, up: 1_000_000)
        c.networkPathChanged(PathSummary(status: "offline", interfaces: []))
        await pass(1_000, up: 0)
        c.networkPathChanged(PathSummary(status: "online", interfaces: []))
        await pass(200, up: 1_000_000)
        #expect(notifier.posts == ["Upload activity below 50 KB/s", "Upload activity resumed"])
        #expect(c.state == .running)                                 // it only reports
        c.stop()
        let entry = try #require(c.history.first), watch = try #require(entry.transferWatch)
        #expect(watch.periodCount == 1 && watch.periods[0].noNetwork && watch.periods[0].resumed)
        #expect(abs(watch.periods[0].start.timeIntervalSince(t0) - 300) <= 10)
        #expect(entry.timeline?.events.map(\.kind) == [.uploadStart, .uploadLow, .networkLost, .networkBack, .uploadActive]
            || entry.timeline?.events.map(\.kind) == [.uploadStart, .networkLost, .uploadLow, .networkBack, .uploadActive])
        // The tunnel carries the same bytes as Wi-Fi and is not added.
        #expect(abs(Double(entry.systemBytesUploaded ?? 0) - 500_000_000) < 5_000_000)
        #expect(entry.timeline?.buckets.reduce(0) { $0 + $1.bytesOut } == entry.systemBytesUploaded.map(Int64.init))
    }

    @Test func sleepIsNotInactivity() async {
        let c = controller()
        c.start()
        await pass(120, up: 1_000_000)
        await pass(90, up: 0)
        c.suspend(.systemSleep)
        world.skip(20_000)
        c.resume(.systemSleep)
        await pass(90, up: 0)
        #expect(notifier.posts.isEmpty)
        await pass(60, up: 0)
        #expect(notifier.posts.count == 1)
        c.stop()
    }

    @Test func aLostInterfaceIsLowActivityAndSaysNoMore() async {
        let c = controller()
        c.start()
        await pass(120, up: 1_000_000)
        world.isPresent = false
        await pass(200, up: 0)
        #expect(notifier.posts == ["Upload activity below 50 KB/s"])
        c.stop()
    }

    @Test func trafficAroundTheThresholdDoesNotSpam() async {
        let c = controller()
        c.start()
        for _ in 0..<5 { await pass(80, up: 1_000_000); await pass(140, up: 0) }   // 18 minutes
        #expect(notifier.posts == ["Upload activity below 50 KB/s", "Upload activity resumed"])
        await pass(1_800, up: 1_000_000)
        await pass(140, up: 0)
        #expect(notifier.posts.count == 3)
        c.stop()
        #expect(c.history.first?.transferWatch?.periodCount == 6)    // all of them are recorded
    }

    @Test func aStoppedSessionReadsAsFinished() async throws {
        let c = controller()
        c.start()
        await pass(300, up: 1_000_000)
        await pass(400, up: 0)
        c.stop()
        let log = try #require(c.history.first?.transferWatch), end = try #require(c.history.first?.end)
        let result = TransferWatchDisplay.result(log, .upload, end: end) { _ in "3:01" }
        #expect(result.title == "Upload activity became low about 3:01" && result.detail?.hasPrefix("Low until the end of the session, about") == true)
        #expect(log.activeDirections == [.upload])
    }

    @Test func notificationsOffStillRecords() async {
        let c = controller { $0.notificationsEnabled = false }
        c.start()
        await pass(120, up: 1_000_000)
        await pass(200, up: 0)
        c.stop()
        #expect(notifier.posts.isEmpty && c.history.first?.transferWatch?.periodCount == 1)
    }

    @Test func needsTheNetworkMonitorAndIsAbsentWhenOff() async {
        let c = controller { $0.networkMonitorEnabled = false }
        c.start()
        #expect(!c.isMonitoring && c.transferWatch?.status(.upload) == .waiting)
        c.stop()
        c.settings.transferWatchUpload = false
        c.start()
        #expect(c.transferWatch == nil)
        c.stop()
        #expect(c.history.first?.transferWatch == nil)
    }
}
