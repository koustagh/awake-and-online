import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: TimeInterval) -> Moment { Moment(date: t0 + seconds, uptime: seconds) }
private var display: ConnectivityDisplay { ConnectivityDisplay { date, _ in "\(Int(date.timeIntervalSince(t0)))" } }

private extension ConnectivityTimeline {
    static func started(every interval: TimeInterval = 60) -> Self {
        var t = Self()
        t.checksRunning(every: interval, at: at(0))
        return t
    }
    /// One check a minute: + answered, - not answered, starting at `first`.
    mutating func checks(_ pattern: String, from first: TimeInterval, network: Bool? = true) {
        for (n, c) in pattern.enumerated() {
            record(reachable: c == "+", hasNetwork: network, duration: 0, at: at(first + Double(n) * 60))
        }
    }
}

@Suite struct ConnectivityTimelineTests {
    @Test func groupsFailuresAndKeepsTheBoundingResponses() throws {
        var t = ConnectivityTimeline.started()
        t.checks("++--------++", from: 0)
        let log = try #require(t.log(at: at(700)))
        let i = try #require(log.longestInterruption)
        #expect(log.interruptionCount == 1 && log.gapCount == 0 && log.unansweredChecks == 8)
        #expect(i.lastResponseBefore == t0 + 60 && i.firstFailure == t0 + 120)
        #expect(i.lastFailure == t0 + 540 && i.nextResponse == t0 + 600)
        #expect(i.failedChecks == 8 && i.estimatedDuration == 480)
        #expect(display.title(i) == "About 8 min, 120–600")
        #expect(display.detail(i) == "8 failed checks in a row · last response 60 · next response 600")
    }

    @Test func aSingleFailedCheckHasNoLengthAndNeverOutranksARun() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+-+", from: 0)                                   // single: 60 s to the next response
        t.record(reachable: false, hasNetwork: nil, duration: 0, at: at(180))
        t.record(reachable: false, hasNetwork: nil, duration: 0, at: at(182))  // prompt re-check
        t.record(reachable: true, hasNetwork: nil, duration: 0, at: at(184))
        let log = try #require(t.log(at: at(190)))
        #expect(log.interruptions.map(\.failedChecks) == [1, 2] && log.longestInterruption?.failedChecks == 2)
        #expect(display.title(log.interruptions[0]) == "1 check got no response, 60")
        #expect(display.detail(log.interruptions[0]) == "Last response 0 · next response 120")
    }

    @Test func openEndedInterruptionsSayWhatWasNotSeen() throws {
        var t = ConnectivityTimeline.started()
        t.checks("---", from: 0)
        let live = try #require(t.log(at: at(130))?.longestInterruption)
        #expect(t.ongoingSince == t0 && live.nextResponse == nil && live.lastResponseBefore == nil)
        #expect(display.title(live, ongoing: true) == "About 2 min so far, since 0")
        #expect(display.detail(live, ongoing: true) == "3 failed checks in a row · start not observed · no response yet")
        t.finish(at: at(130))
        #expect(t.ongoingSince == nil)
        #expect(display.title(live) == "About 2 min or longer, from 0")
        #expect(display.detail(live).hasSuffix("start not observed · end not observed"))
    }

    @Test func aGapSplitsAnOutageAndIsNeverAFailure() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+--", from: 0)
        t.checksPaused(.systemSleep, at: at(130))
        #expect(t.ongoingSince == nil)                             // nothing is known while paused
        t.checksRunning(every: 60, at: at(3_730))
        t.checks("-+", from: 3_740)
        let log = try #require(t.log(at: at(3_810)))
        #expect(log.unansweredChecks == 3 && log.interruptionCount == 2)
        #expect(log.interruptions[0].nextResponse == nil && log.interruptions[0].estimatedDuration == 60)
        #expect(log.interruptions[1].lastResponseBefore == nil)
        #expect(log.gaps == [MonitoringGap(start: t0 + 130, end: t0 + 3_730, cause: .systemSleep, duration: 3_600)])
    }

    @Test func eachPauseKeepsItsOwnCause() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+", from: 0)
        t.checksPaused(.sessionInactive, at: at(10))
        t.checksPaused(.systemSleep, at: at(100))
        t.checksPaused(.systemSleep, at: at(120))                  // repeated: no new gap
        t.checksPaused(.sessionInactive, at: at(400))
        t.checksRunning(every: 60, at: at(500))
        t.checksPaused(.checksOff, at: at(510))
        let log = try #require(t.log(at: at(610)))
        #expect(log.gaps.map(\.cause) == [.sessionInactive, .systemSleep, .sessionInactive, .checksOff])
        #expect(log.unmonitored(.systemSleep) == 300 && log.unmonitored(.sessionInactive) == 190)
        #expect(log.unmonitoredDuration == 590)
    }

    @Test func silenceWithoutEvidenceIsUnknown() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+", from: 0)
        t.record(reachable: true, hasNetwork: true, duration: 0, at: at(120))  // one slot late: still allowed
        t.record(reachable: true, hasNetwork: true, duration: 0, at: at(600))
        let log = try #require(t.log(at: at(600 + 300)))           // and nothing after that until the end
        #expect(log.gaps.map(\.cause) == [.unknown, .unknown] && log.gaps.map(\.duration) == [480, 300])
        #expect(log.interruptionCount == 0)
    }

    @Test func aFrozenCheckIsNoEvidenceOfAnOutage() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+", from: 0)
        t.record(reachable: false, hasNetwork: true, duration: 7_200, at: at(7_260))
        t.checks("+", from: 7_320)
        let log = try #require(t.log(at: at(7_330)))
        #expect(log.interruptionCount == 0 && log.gaps.map(\.cause) == [.unknown] && log.unansweredChecks == 1)
    }

    @Test func quickOffAndOnMissesNothing() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+-", from: 0)
        t.checksPaused(.checksOff, at: at(70))
        t.checksRunning(every: 60, at: at(70.5))
        t.checks("-+", from: 71)
        let log = try #require(t.log(at: at(140)))
        #expect(log.gapCount == 0 && log.interruptions.map(\.failedChecks) == [2])
    }

    @Test func clockChangesDoNotChangeLengths() throws {
        var t = ConnectivityTimeline.started()
        t.record(reachable: false, hasNetwork: true, duration: 0, at: Moment(date: t0 + 60, uptime: 60))
        t.record(reachable: false, hasNetwork: true, duration: 0, at: Moment(date: t0 - 3_480, uptime: 120))
        t.record(reachable: true, hasNetwork: true, duration: 0, at: Moment(date: t0 - 3_420, uptime: 180))
        let log = try #require(t.log(at: Moment(date: t0 - 3_410, uptime: 190)))
        #expect(log.gapCount == 0 && log.longestInterruption?.estimatedDuration == 120)
    }

    @Test func networkEvidenceIsSeparateFromReachability() throws {
        func text(_ states: [Bool?]) throws -> String {
            var t = ConnectivityTimeline.started()
            for (n, s) in states.enumerated() { t.record(reachable: false, hasNetwork: s, duration: 0, at: at(Double(n) * 60)) }
            return ConnectivityDisplay.network(try #require(t.log(at: at(Double(states.count) * 60))?.longestInterruption))
        }
        #expect(try text([false, false]) == "macOS reported no network connection")
        #expect(try text([true, true]) == "macOS reported a network, but the endpoint didn't respond")
        #expect(try text([true, false, nil]) == "macOS reported no network connection at 1 of 3 failed checks")
        #expect(try text([nil]) == "Network state not known" && text([true, nil]) == "Network state not known")
    }

    @Test func nothingObservedIsNotTheSameAsNothingRecorded() {
        #expect(ConnectivityTimeline().log(at: at(10)) == nil)
        #expect(display.longest(nil, completedChecks: 5) == nil)
        #expect(display.longest(ConnectivityLog(checkInterval: 60), completedChecks: 0) == nil)
        #expect(display.longest(ConnectivityLog(checkInterval: 60), completedChecks: 5) == "None observed")
    }

    @Test func durationsAreRounded() {
        #expect([0, 40, 119, 479, 3_599, 9_300].map(ConnectivityDisplay.duration)
            == ["0 s", "40 s", "119 s", "7 min", "59 min", "2 h 35 min"])
    }

    /// The worst case (a day of alternating results every 10 s, with sleeps) stays small, in memory and on disk.
    @Test func storageIsBounded() throws {
        var t = ConnectivityTimeline.started(every: 10)
        var time: TimeInterval = 0
        for n in 0..<8_640 {
            time += n == 5_000 ? 15 : 10
            t.record(reachable: n % 3 == 0, hasNetwork: true, duration: 0, at: at(time))
            if n % 100 == 0 {
                t.checksPaused(.systemSleep, at: at(time + 1))
                time += 2 + Double(n)
                t.checksRunning(every: 10, at: at(time))
            }
        }
        let log = try #require(t.log(at: at(time)))
        #expect(log.interruptions.count == 20 && log.gaps.count == 20)
        #expect(log.interruptionCount > 2_000 && log.gapCount == 87)
        #expect(log.gaps.last?.duration == 8_601)                  // the longest are kept, in order of time
        #expect(log.interruptions.map(\.firstFailure) == log.interruptions.map(\.firstFailure).sorted())
        #expect(log.unmonitoredDuration > log.gaps.reduce(0) { $0 + $1.duration })  // totals cover all of them
        let size = try JSONEncoder().encode(Array(repeating: log, count: HistoryStore.maximumEntries)).count
        #expect(size < 1_500_000, "\(size) bytes for a full history")
    }
}

@Suite struct ConnectivityLogStorageTests {
    /// As 0.4.2 wrote it.
    private let old = #"{"id":"6F0B0C5E-0B6C-4B7D-9C53-0A8F0C1D2E3F","start":100,"end":160,"activeDuration":60,"origin":"manual","endReason":"quit","modules":["Connectivity"],"checksSucceeded":3,"checksFailed":1,"checksCancelled":0,"availability":0.75,"appBytesSent":1,"appBytesReceived":2,"networkChanges":0"#

    private struct OldSummary: Decodable { var id: UUID; var checksFailed: Int; var endReason: SessionEndReason }

    @Test func olderHistoryStaysReadableAndIsKept() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("[\(old)}]".utf8).write(to: url)
        let store = HistoryStore(fileURL: url)
        var entry = try #require(store.load().first)
        #expect(entry.checksFailed == 1 && entry.connectivityLog == nil)
        entry.id = UUID()
        entry.connectivityLog = ConnectivityLog(checkInterval: 60)
        store.append(entry)
        let both = store.load()
        #expect(both.count == 2 && both[0].connectivityLog != nil && both[1].connectivityLog == nil)
        #expect(try JSONDecoder().decode([OldSummary].self, from: Data(contentsOf: url)).count == 2)  // 0.4.2 can go on reading it
    }

    @Test func aCauseFromANewerVersionReadsAsUnknown() throws {
        let log = #","connectivityLog":{"checkInterval":60,"unansweredChecks":0,"interruptions":[],"interruptionCount":0,"gaps":[{"start":1,"end":2,"cause":"lowPower","duration":1}],"gapCount":1,"unmonitoredByCause":{"lowPower":1}}}"#
        let entry = try JSONDecoder().decode(SessionSummary.self, from: Data((old + log).utf8))
        #expect(entry.connectivityLog?.gaps.first?.cause == .unknown && entry.connectivityLog?.unmonitoredDuration == 1)
    }

    @Test func csvHasOneFieldPerColumn() throws {
        var t = ConnectivityTimeline.started()
        t.checks("+--+-", from: 0, network: false)
        t.checksPaused(.systemSleep, at: at(250))
        var entry = try JSONDecoder().decode(SessionSummary.self, from: Data((old + "}").utf8))
        func rows() -> [[String]] { HistoryCSV.export([entry]).components(separatedBy: "\r\n").map { $0.components(separatedBy: ",") } }
        #expect(rows()[1].count == rows()[0].count && rows()[1].suffix(13).allSatisfy(\.isEmpty))  // empty, not 0
        entry.connectivityLog = t.log(at: at(850))
        let row = Dictionary(uniqueKeysWithValues: zip(rows()[0], rows()[1]))
        #expect(rows()[1].count == rows()[0].count)
        #expect(row["interruptions"] == "2" && row["longest_interruption_est_s"] == "120")
        #expect(row["longest_interruption_failed_checks"] == "2" && row["longest_interruption_no_network_checks"] == "2")
        #expect(row["longest_interruption_first_failure"] == "2027-01-15T08:01:00Z")
        #expect(row["longest_interruption_next_response"] == "2027-01-15T08:03:00Z")
        #expect(row["asleep_s"] == "600" && row["unknown_gap_s"] == "0" && row["checks_failed_no_response"] == "3")
    }

    @Test func reportListsInterruptionsAndGapsWithoutAddresses() throws {
        var s = SessionStatistics()
        s.successCount = 2
        s.failureCount = 4                                          // one of them an HTTP error
        s.timeline = .started()
        s.timeline.checks("+--+-", from: 0)
        s.timeline.checksPaused(.systemSleep, at: at(250))
        let context = StatisticsReport.Context(sessionStatus: "Paused", endpoint: "https://secret.example/x",
                                               connectivityLog: s.timeline.log(at: at(850)))
        let text = StatisticsReport.make(context, stats: s, network: .init(), test: .init(), now: t0 + 850, appVersion: "0.4.3",
                                         osVersion: "15", includeNetworkDetails: false)
        for line in ["Failed with an HTTP response: 1", "Failed without a response: 3", "Interruptions observed: 2",
                     "Longest unreachable period: About 2 min, 2027-01-15T08:01:00Z–2027-01-15T08:03:00Z",
                     "- Mac asleep: 2027-01-15T08:04:10Z–2027-01-15T08:14:10Z, 10 min"] {
            #expect(text.contains("\n\(line)\n"), "missing \(line)")
        }
        #expect(!text.contains("secret.example"))
    }
}

// MARK: - Controller

/// Answers as told; 0.01 s per check.
private final class SwitchProber: HTTPProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var _outcome: ProbeOutcome = .success(status: 204), _calls = 0, _resets = 0
    var outcome: ProbeOutcome { get { lock.withLock { _outcome } } set { lock.withLock { _outcome = newValue } } }
    var calls: Int { lock.withLock { _calls } }
    var resets: Int { lock.withLock { _resets } }
    func probe(_ request: ProbeRequest) async -> ProbeResult {
        let outcome = lock.withLock { _calls += 1; return _outcome }
        let status: Int? = switch outcome {
        case .success(let s), .httpError(let s): s
        default: nil
        }
        return ProbeResult(url: request.url, startedAt: Date(), duration: 0.01, outcome: outcome, httpStatus: status)
    }
    func resetConnections() { lock.withLock { _resets += 1 } }
}

@MainActor @Suite struct ConnectivityLogControllerTests {
    private let prober = SwitchProber()
    private let clock = TestClock()
    private let online = PathSummary(status: "online", interfaces: [.init(name: "en0", type: "Wi-Fi")])
    private let offline = PathSummary(status: "offline", interfaces: [])

    private func controller() -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.probeEnabled = true
        settings.endpoint = "https://example.test/health"
        store.save(settings)
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        let clock = clock, start = clock.date
        let c = SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store,
                                  counters: FakeCounters(), history: HistoryStore(fileURL: url),
                                  now: { clock.date }, uptime: { clock.date.timeIntervalSince(start) })
        c.networkRecheckDelay = 0.01
        return c
    }

    @Test func sleepIsRecordedAsSleepAndSaved() async throws {
        let c = controller()
        c.start()
        await until { c.statistics.completedCount == 1 }
        c.suspend(.systemSleep)
        clock.advance(3_600)
        c.resume(.systemSleep)
        await until { c.statistics.completedCount == 2 }
        #expect(prober.resets == 1)                                 // no connection from before the sleep
        c.stop()
        let log = try #require(c.history.first?.connectivityLog)
        #expect(log.gaps.map(\.cause) == [.systemSleep] && log.gaps.first?.duration == 3_600)
        #expect(log.interruptionCount == 0 && c.history.first?.checksFailed == 0)
        clock.advance(9_999)
        #expect(c.connectivityLog == log)                           // final after Stop
    }

    @Test func switchingConnectivityOffIsNamedAndNeverOnIsNil() async throws {
        let c = controller()
        c.start()
        await until { c.statistics.completedCount == 1 }
        c.settings.probeEnabled = false
        clock.advance(300)
        c.stop()
        #expect(c.history.first?.connectivityLog?.gaps.map(\.cause) == [.checksOff])
        c.start()
        c.suspend(.systemSleep)
        clock.advance(300)
        c.stop()
        #expect(c.history.first?.connectivityLog == nil)
    }

    @Test func httpErrorLowersAvailabilityButIsNoInterruption() async throws {
        prober.outcome = .httpError(status: 503)
        let c = controller()
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(c.statistics.availability == 0 && c.connectivity == .reachable)
        #expect(c.connectivityLog?.interruptionCount == 0 && c.connectivityLog?.unansweredChecks == 0)
        c.stop()
    }

    @Test func missingNetworkIsRecordedWithTheFailure() async throws {
        prober.outcome = .transportError("offline")
        let c = controller()
        c.networkPathChanged(online)
        c.networkPathChanged(offline)
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(c.connectivityLog?.longestInterruption?.failedWithoutNetwork == 1)
        c.networkPathChanged(online)
        await until { c.statistics.completedCount == 2 }
        #expect(c.connectivityLog?.longestInterruption?.failedWithNetwork == 1)
        c.stop()
    }

    /// Seen on a real Mac: Wi-Fi drops about 2 s after waking and returns 5–7 s later.
    @Test func networkDropRightAfterWakingIsNotChecked() async {
        let c = controller()
        c.networkPathChanged(online)
        c.start()
        await until { c.statistics.completedCount == 1 }
        c.suspend(.systemSleep)
        clock.advance(3_600)
        c.resume(.systemSleep)
        c.networkPathChanged(offline)
        prober.outcome = .transportError("offline")
        await settle(80)
        #expect(prober.calls == 1)                                  // waits instead of failing
        prober.outcome = .success(status: 204)
        c.networkPathChanged(online)
        await until { c.statistics.completedCount == 2 }
        #expect(c.statistics.failureCount == 0)
        c.stop()
    }

    @Test func aNetworkThatStaysAwayAfterWakingIsStillReported() async {
        prober.outcome = .transportError("offline")
        let c = controller()
        c.wakeGrace = 0.05
        c.networkPathChanged(online)
        c.networkPathChanged(offline)
        c.suspend(.systemSleep)
        c.resume(.systemSleep)
        c.start()
        await until { c.statistics.failureCount == 1 }
        #expect(c.connectivityLog?.longestInterruption?.failedWithoutNetwork == 1)
        c.stop()
    }
}
