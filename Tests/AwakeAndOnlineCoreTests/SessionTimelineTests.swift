import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: TimeInterval) -> Moment { Moment(date: t0 + seconds, uptime: 500 + seconds) }

private extension TimelineRecorder {
    static func started(network: Bool? = true) -> Self { .init(at: at(0), state: .running, hasNetwork: network) }
    /// A heartbeat a minute, as the app does.
    mutating func run(from a: TimeInterval, to b: TimeInterval) {
        for t in stride(from: a + 60, to: b, by: 60) { advance(to: at(t)) }
        advance(to: at(b))
    }
}

private func total(_ t: SessionTimeline) -> TimelineBucket { t.buckets.reduce(TimelineBucket(), +) }

@Suite struct SessionTimelineTests {
    @Test func statesAddUpAndSleepIsAsleep() {
        var r = TimelineRecorder.started()
        r.run(from: 0, to: 300)
        r.set(.asleep, at: at(300))
        r.set(.running, at: at(3_900))
        r.run(from: 3_900, to: 4_200)
        let t = r.snapshot(at: at(4_200)), sum = total(t)
        #expect(sum.running == 600 && sum.asleep == 3_600 && t.length == 4_200)
        #expect(t.events.map(\.kind) == [.sleep, .wake] && t.events.map(\.offset) == [300, 3_900])
        #expect(t.cells.first?.mac == .awake && t.cells[t.buckets.count / 2].mac == .asleep)
        #expect(t.summary == "awake 10 min, asleep 1 h")
    }

    @Test func aSilenceIsUnknownNotAwakeAndNotZeroTraffic() {
        var r = TimelineRecorder.started()
        r.run(from: 0, to: 60)
        r.traffic(TrafficSample(bytesIn: 9_000, bytesOut: 0, duration: 1_000), every: 2, at: at(1_060))  // samples are missing
        let t = r.snapshot(at: at(1_060)), cells = t.cells
        #expect(total(t).running == 60 && total(t).measured == 0 && total(t).bytesIn == 0)
        #expect(cells.last?.mac == .unknown && cells.last?.down == nil && cells.last?.endpoint == .notMonitored)
        #expect(t.summary.hasSuffix("not known 16 min"))
    }

    @Test func trafficIsSpreadWithoutLosingAByte() {
        var r = TimelineRecorder.started()
        r.traffic(TrafficSample(bytesIn: 1_001, bytesOut: 7, duration: 30), every: 30, at: at(35))
        let t = r.snapshot(at: at(35))
        #expect(t.buckets.map(\.bytesIn).reduce(0, +) == 1_001 && t.buckets.map(\.bytesOut).reduce(0, +) == 7)
        #expect(t.buckets.map(\.measured) == [5, 10, 10, 5])
        #expect(t.cells[1].down.map { abs($0 - 33) < 1 } == true)
        r.traffic(TrafficSample(bytesIn: 0, bytesOut: 0, duration: 10), every: 10, at: at(45))
        #expect(r.snapshot(at: at(45)).cells.last?.down == 0)      // measured silence is zero
    }

    @Test func checkResultsStayApart() {
        var r = TimelineRecorder.started()
        r.checksEnabled(every: 60)
        r.check(reachable: true, succeeded: true, at: at(5))
        r.check(reachable: true, succeeded: false, at: at(65))
        r.check(reachable: false, succeeded: false, at: at(125))
        r.set(hasNetwork: false, at: at(180))
        r.check(reachable: false, succeeded: false, at: at(185))
        r.set(hasNetwork: true, at: at(200))
        let cells = r.snapshot(at: at(400)).cells
        #expect([0, 3, 6, 9, 12, 18].map { cells[$0].endpoint } == [.reachable, .reachable, .httpError, .httpError, .noResponse, .noNetwork])
        #expect(cells[38].endpoint == .notMonitored)               // the next check never came
    }

    @Test func aResultIsNotCarriedAcrossSleep() {
        var r = TimelineRecorder.started()
        r.checksEnabled(every: 600)
        r.check(reachable: true, succeeded: true, at: at(5))
        r.set(.asleep, at: at(20))
        r.set(.running, at: at(60))
        let cells = r.snapshot(at: at(100)).cells
        #expect(cells[1].endpoint == .reachable && cells[3].endpoint == .notMonitored && cells[8].endpoint == .notMonitored)
    }

    @Test func longSessionsLoseResolutionButNoTotals() throws {
        var r = TimelineRecorder.started()
        r.checksEnabled(every: 60)
        for minute in 1...(48 * 60) {
            let m = at(Double(minute) * 60)
            r.traffic(TrafficSample(bytesIn: 60_000, bytesOut: 600, duration: 60), every: 60, at: m)
            r.check(reachable: true, succeeded: true, at: m)
        }
        let t = r.snapshot(at: at(48 * 3_600)), stored = t.compacted()
        #expect(t.buckets.count <= 360 && t.bucketLength == 640 && stored.buckets.count <= 360)
        for x in [t, stored] {
            #expect(total(x).running == 172_800 && total(x).succeeded == 2_880 && total(x).bytesIn == 172_800_000)
            #expect(x.length == 172_800 && x.cells.allSatisfy { $0.mac == .awake && $0.endpoint == .reachable })
        }
    }

    @Test func shortSessionsHaveDetail() {
        var r = TimelineRecorder.started()
        r.advance(to: at(25))
        let t = r.snapshot(at: at(25))
        #expect(t.bucketLength == 10 && t.buckets.count == 3 && t.covered(2) == 5 && t.index(at: 1) == 2 && t.index(at: 0) == 0)
        #expect(TimelineRecorder.started().snapshot(at: at(0)).cells.isEmpty)
    }

    @Test func eventsAreBoundedAndNetworkChangesGoFirst() {
        var r = TimelineRecorder.started()
        r.event(.moduleOff, detail: "Keep Awake", at: at(1))
        for n in 0..<200 { r.event(.networkChanged, detail: "Wi-Fi", at: at(Double(n) + 2)) }
        r.event(.endpointLost, at: at(300))
        let t = r.snapshot(at: at(300))
        #expect(t.events.count == 60 && t.droppedEvents == 142)
        #expect(t.events.first?.kind == .moduleOff && t.events.last?.kind == .endpointLost)
    }

    @Test func clockChangesAreNotedAndTheAxisGoesOn() {
        var r = TimelineRecorder.started()
        r.advance(to: at(60))
        r.clockChecked(at: at(61))
        r.clockChecked(at: Moment(date: t0 - 3_500, uptime: 600))
        r.advance(to: Moment(date: t0 - 3_480, uptime: 620))
        let t = r.snapshot(at: Moment(date: t0 - 3_480, uptime: 620))
        #expect(t.length == 120 && total(t).running == 120 && t.events.map(\.kind) == [.clockChanged])
    }

    @Test func storageRoundTripsAndStaysSmall() throws {
        var r = TimelineRecorder.started()
        r.checksEnabled(every: 10)
        var time: TimeInterval = 0
        for n in 1...6_000 {                                        // busy, with everything in every bucket
            time += 10
            r.set(hasNetwork: n % 7 != 0, at: at(time))
            r.traffic(TrafficSample(bytesIn: 987_654_321, bytesOut: 87_654_321, duration: 10), every: 10, at: at(time))
            r.check(reachable: n % 3 != 0, succeeded: n % 5 != 0, at: at(time))
            if n % 50 == 0 { r.set(.asleep, at: at(time)); time += 30; r.set(.inactive, at: at(time)); time += 5; r.set(.running, at: at(time)) }
        }
        let t = r.snapshot(at: at(time)).compacted()
        let data = try JSONEncoder().encode(t), back = try JSONDecoder().decode(SessionTimeline.self, from: data)
        #expect(data.count < 20_000, "\(data.count) bytes")
        #expect(back.buckets.count == t.buckets.count && back.events.count == t.events.count && back.droppedEvents == t.droppedEvents)
        #expect(total(back).bytesIn == total(t).bytesIn && total(back).unanswered == total(t).unanswered)
        #expect(back.cells.map(\.mac) == t.cells.map(\.mac) && back.cells.map(\.endpoint) == t.cells.map(\.endpoint))
    }

    @Test func damagedOrNewerTimelinesNeverBreakTheHistory() throws {
        for text in [#"{}"#, #"[]"#, #"7"#, #"{"start":1,"bucketLength":0,"length":5,"columns":{}}"#,
                     #"{"start":1,"bucketLength":10,"length":1e12,"columns":{}}"#] {
            #expect(try JSONDecoder().decode([SessionTimeline].self, from: Data("[\(text)]".utf8)).first?.buckets.isEmpty == true)
        }
        let newer = #"{"start":1,"bucketLength":10,"length":20,"columns":{"running":[10,-4],"later":[1,2]},"events":[{"t":3,"k":"lowPower"}]}"#
        let t = try JSONDecoder().decode(SessionTimeline.self, from: Data(newer.utf8))
        #expect(t.buckets.map(\.running) == [10, 0] && t.events.first?.kind == .other)
    }

    @Test func axisStepsAreRound() {
        func step(_ length: TimeInterval) -> TimeInterval { var t = SessionTimeline(start: t0); t.length = length; return t.axisStep(for: length) }
        #expect([90, 3_600, 30_000, 200_000, 2_000_000].map(step) == [60, 900, 7_200, 43_200, 432_000])
    }
}

// MARK: - Counter samples

@Suite struct TrafficSampleTests {
    private func en(_ i: UInt64, _ o: UInt64) -> InterfaceCounterSample {
        InterfaceCounterSample(name: "en0", index: 4, flags: [.up, .running, .broadcast], bytesIn: i, bytesOut: o)
    }

    @Test func aClockChangeDoesNotDistortRates() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0)], at: t0, uptime: 10)
        n.ingest([en(2_000, 200)], at: t0 + 3_600, uptime: 12)     // clock set forward
        #expect(n.lastSample == TrafficSample(bytesIn: 2_000, bytesOut: 200, duration: 2) && n.currentInRate == 1_000)
        n.ingest([en(4_000, 400)], at: t0, uptime: 14)              // and back: nothing is lost
        #expect(n.bytesIn == 4_000 && n.measuredTime == 4)
    }

    @Test func aFailedReadIsMissingNotZero() {
        var n = NetworkMonitorStatistics()
        n.ingest([en(0, 0)], at: t0, uptime: 0)
        n.ingest([en(100, 0)], at: t0, uptime: 2)
        n.ingest([], at: t0, uptime: 4)
        #expect(n.lastSample == nil && n.currentInRate == nil && n.measuredTime == 2)
        n.ingest([en(5_000, 0)], at: t0, uptime: 6)                 // only a new baseline
        #expect(n.lastSample == nil && n.bytesIn == 100)
        #expect(n.interfaces["en0"]?.isPresent == true)
    }
}

// MARK: - Controller

@MainActor @Suite struct SessionTimelineControllerTests {
    private let clock = TestClock()
    private let wifi = PathSummary(status: "online", interfaces: [.init(name: "en0", type: "Wi-Fi")])
    private let wired = PathSummary(status: "online", interfaces: [.init(name: "en7", type: "wired")])
    private let offline = PathSummary(status: "offline", interfaces: [])

    private func controller(prober: any HTTPProbing = FakeProber(), configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.endpoint = "https://example.test/health"
        configure(&settings)
        store.save(settings)
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        let clock = clock, start = clock.date
        return SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store,
                                 counters: FakeCounters(), history: HistoryStore(fileURL: url),
                                 now: { clock.date }, uptime: { clock.date.timeIntervalSince(start) })
    }

    @Test func oneAxisHoldsTheWholeSession() async throws {
        let c = controller { $0.probeEnabled = true }
        c.networkPathChanged(wifi)
        c.start()
        await until { c.statistics.completedCount == 1 }
        clock.advance(100)
        c.networkPathChanged(offline)
        clock.advance(20)
        c.networkPathChanged(wifi)
        c.networkPathChanged(wired)
        c.settings.keepAwakeEnabled = false
        c.suspend(.systemSleep)
        for _ in 0..<40 { c.networkPathChanged(offline); c.networkPathChanged(wired) }  // dark wakes
        clock.advance(3_600)
        c.resume(.systemSleep)
        c.stop()
        let t = try #require(c.history.first?.timeline)
        #expect(t.events.map(\.kind) == [.networkLost, .networkBack, .networkChanged, .moduleOff, .sleep, .wake])
        #expect(t.events[2].title == "Network changed to wired")
        #expect(total(t).offline == 20 && total(t).asleep == 3_600 && total(t).succeeded == 1)
        #expect(c.statistics.networkChanges == 83)                  // that figure counts all of them, as before
        clock.advance(999)
        #expect(c.timeline?.length == 3_720)                        // final after Stop
        #expect(c.history.first?.timeline?.checkInterval == 60)
    }

    @Test func outagesAndASecondSessionStartClean() async {
        let c = controller(prober: SequenceProber([.timedOut])) { $0.probeEnabled = true }
        #expect(c.timeline == nil)
        c.start()
        await until { c.statistics.failureCount == 1 }
        #expect(c.timeline?.events.map(\.kind) == [.endpointLost])
        c.stop()
        c.settings.probeEnabled = false
        c.start()
        #expect(c.timeline?.events.isEmpty == true && c.timeline?.hasChecks == false && c.timeline?.hasTraffic == false)
        c.stop()
    }

    @Test func switchingStraightBackOnIsNoEvent() {
        let c = controller()
        c.start()
        c.settings.networkMonitorEnabled = true
        c.settings.networkMonitorEnabled = false
        c.settings.networkMonitorEnabled = true
        #expect(c.timeline?.events.map(\.title) == ["Network Monitor switched on"])
        c.stop()
    }

    /// 100 of the largest sessions: what the app reads at launch and writes at every Stop.
    @Test func aFullHistoryStaysSmall() throws {
        var r = TimelineRecorder.started()
        r.checksEnabled(every: 60)
        for n in 1...2_880 {
            r.traffic(TrafficSample(bytesIn: 9_876_543, bytesOut: 876_543, duration: 10), every: 10, at: at(Double(n) * 10))
            if n % 6 == 0 { r.check(reachable: true, succeeded: true, at: at(Double(n) * 10)) }
        }
        let size = try JSONEncoder().encode(Array(repeating: r.snapshot(at: at(28_800)).compacted(), count: 100)).count
        #expect(size < 1_000_000, "\(size) bytes for 100 nights")
    }
}
