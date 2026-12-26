import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import AwakeAndOnlineUI
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ seconds: Double) -> Moment { Moment(date: t0 + seconds, uptime: seconds) }

/// A session with a check every minute, through the app's own recorders. `fails` are check numbers.
private func session(checks: Int, fails: Set<Int>, traffic: Bool = true, low: Range<Int>? = nil, interval: Double = 60) -> SessionSummary {
    var r = TimelineRecorder(at: at(0), state: .running, hasNetwork: true), log = ConnectivityTimeline()
    r.checksEnabled(every: interval)
    log.checksRunning(every: interval, at: at(0))
    for n in 0..<checks {
        let start = Double(n) * interval, bad = fails.contains(n), took = bad ? 10 : 0.02
        if traffic, n > 0 { r.traffic(TrafficSample(bytesIn: 6_000, bytesOut: low?.contains(n) == true ? 60 : 60_000_000, duration: interval), every: interval, at: at(start)) }
        r.check(reachable: !bad, succeeded: !bad, status: bad ? nil : 204, duration: took, at: at(start + took))
        log.record(reachable: !bad, hasNetwork: true, failure: bad ? .timedOut : nil, duration: took, at: at(start + took))
    }
    let end = at(Double(checks) * interval - 17)
    var s = SessionSummary(start: t0, end: end.date, activeDuration: end.uptime, origin: .manual, endReason: .manual,
                           modules: ["Keep Awake", "Connectivity"] + (traffic ? ["Network Monitor"] : []),
                           checksSucceeded: checks - fails.count, checksFailed: fails.count, checksCancelled: 0,
                           availability: Double(checks - fails.count) / Double(checks), appBytesSent: 0, appBytesReceived: 0,
                           networkChanges: 0, connectivityLog: log.log(at: end), timeline: r.snapshot(at: end))
    if let low {
        var watch = TransferWatchLog(thresholdKB: 50, inactivityMinutes: 5, directions: [.upload])
        watch.periods = [LowActivityPeriod(direction: .upload, start: at(Double(low.lowerBound) * interval).date, end: at(Double(low.upperBound) * interval).date,
                                           duration: Double(low.count) * interval, resumed: true)]
        watch.periodCount = 1
        s.transferWatch = watch
    }
    return s
}

@Suite struct ReportWordingTests {
    /// 49 checks, the first one timed out: a single timeout must never read like an outage.
    @Test func oneTimeoutIsNotAnOutage() {
        let s = session(checks: 49, fails: [0], traffic: false), r = SessionReport(s)
        #expect(r.headline == "One check timed out. The next 48 checks succeeded.")
        #expect(r.status == "1 timeout" && r.tone == .attention && r.issues.count == 1 && r.issues[0].recovery != nil)
        for text in [r.text, r.summaryText, r.headline + (r.detail ?? "")] {
            for word in ["outage", "unreachable", "About 1 min", "About 60 s"] { #expect(!text.contains(word)) }
        }
        #expect(r.text.contains("Connection: 1 of 49 checks got no answer") && r.summaryText.count < r.text.count)
        #expect(SessionReport(session(checks: 9, fails: [4])).headline == "One check timed out. The other 8 checks succeeded.")
        #expect(SessionReport(session(checks: 1, fails: [0])).headline == "One check timed out.")
    }

    @Test func aRowOfFailuresAndLowTrafficIsOneIssueWithTwoObservations() {
        let s = session(checks: 100, fails: Set(40..<48), low: 41..<53), r = SessionReport(s)
        #expect(r.headline.hasPrefix("The endpoint responded again at ") && r.headline.contains("Upload activity resumed around "))
        #expect(r.detail?.contains("The Mac stayed awake. Eight checks went unanswered between ") == true)
        #expect(r.status == "2 events to review" && r.issues.count == 1 && r.issues[0].observations.map(\.kind) == [.unanswered, .lowActivity])
        let t = s.timeline!, range = r.issues[0].range(in: t)
        #expect(range.lowerBound < 2_400 && range.upperBound > 53 * 60 && range.upperBound - range.lowerBound < t.length / 2)
        #expect(r.entries.contains { $0.title == "First unanswered check" && $0.detail == "8 unanswered checks" })
        #expect(r.entries.contains { $0.title == "Endpoint responded again" && $0.detail == "HTTP 204" })
    }

    @Test func lengthsHaveOneRoundingRule() {
        for (seconds, short, long) in [(2_923.09, "48m", "48 min"), (28_800, "8h", "8 h"), (5_400, "1h 30m", "1 h 30 min"), (479.9, "8m", "8 min"), (90, "90s", "90 s")] {
            #expect(StatFormat.compactDuration(seconds) == short && ConnectivityDisplay.duration(seconds) == long)
        }
        #expect(StatFormat.countdown(1_042) == "17m 22s" && StatFormat.scale(2_400_000).label == "3.0 MB/s".replacingOccurrences(of: ".0", with: ""))
    }
}

@Suite struct SessionEndTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }

    @Test func untilATimeHandlesMidnightAndDaylightSaving() {
        func next(_ h: Int, _ m: Int, _ from: Date) -> Date? { SessionEnd.next(minute: h * 60 + m, after: from, calendar: calendar) }
        #expect(next(17, 30, date(2026, 12, 22, 16, 0)) == date(2026, 12, 22, 17, 30))
        #expect(next(0, 15, date(2026, 12, 22, 23, 50)) == date(2026, 12, 23, 0, 15))
        #expect(next(16, 0, date(2026, 12, 22, 16, 0)) == date(2026, 12, 23, 16, 0))
        // 28 March 2027: 02:30 doesn't exist; the next time that does is 03:00.
        #expect(next(2, 30, date(2027, 3, 28, 1, 0)) == date(2027, 3, 28, 3, 0))
        // 25 October 2026: 02:30 comes twice, one hour apart.
        let first = next(2, 30, date(2026, 10, 25, 1, 0))!
        #expect(next(2, 30, first)?.timeIntervalSince(first) == 3_600)
        #expect(SessionEnd.next(minute: 1_440, after: t0, calendar: calendar) == nil)
        #expect(SessionEnd.text(date(2026, 12, 23, 0, 15), from: date(2026, 12, 22, 23, 50), calendar: calendar) { _ in "00:15" } == "00:15 tomorrow")
    }

    @Test func settingsKeepTheTimeAndRejectNothing() throws {
        var s = AppSettings()
        (s.durationPreset, s.untilMinute) = (.until, 1_435)
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)) == s)
        (s.durationPreset, s.customDurationMinutes) = (.custom, 0)
        #expect(s.validationError == .customDurationOutOfRange)
    }
}

@MainActor @Suite struct ExtensionTests {
    final class Clock { var date = t0 }

    private func controller(_ clock: Clock, _ change: (inout AppSettings) -> Void) -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var s = AppSettings()
        change(&s)
        store.save(s)
        return SessionController(prober: FakeProber(), keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store, counters: FakeCounters(),
                                 now: { clock.date }, uptime: { clock.date.timeIntervalSince(t0) })
    }

    @Test func extendingMovesTheDeadlineOnly() {
        let clock = Clock(), c = controller(clock) { $0.durationPreset = .m30 }
        c.start()
        let started = c.startedAt
        clock.date += 1_700
        #expect(c.extend(by: 15) && c.endsAt == t0 + 2_700 && c.startedAt == started)
        clock.date = t0 + 1_900                                       // past the old end
        c.clockChanged()
        #expect(c.state == .running)
        c.suspend(.systemSleep)                                       // extended while paused, then slept past the end
        #expect(c.extend(by: 30) && c.endsAt == t0 + 4_500)
        clock.date = t0 + 4_600
        c.resume(.systemSleep)
        #expect(c.state == .stopped && c.timeline?.events.filter { $0.kind == .extended }.count == 2)
        #expect(!c.extend(by: 15))
    }

    @Test func onlySessionsWithTheirOwnEndCanBeExtended() {
        let clock = Clock(), unlimited = controller(clock) { $0.durationPreset = .unlimited }
        unlimited.start()
        #expect(!unlimited.extend(by: 15) && unlimited.endsAt == nil)
        unlimited.stop()
        let scheduled = controller(clock) { $0.durationPreset = .h1 }
        scheduled.start(origin: .scheduled)
        #expect(!scheduled.extend(by: 15) && scheduled.endsAt == nil)
        scheduled.stop()
        let long = controller(clock) { $0.durationPreset = .custom; $0.customDurationMinutes = 1_440 }
        long.start()
        #expect(!long.canExtend(by: 15))
        long.stop()
    }
}

@Suite struct EvidenceTests {
    @Test func checksSurviveStorageAndOldFilesStillWork() throws {
        let s = session(checks: 30, fails: [3]), t = try #require(s.timeline)
        let copy = try JSONDecoder().decode(SessionTimeline.self, from: JSONEncoder().encode(t))
        #expect(copy.checks.count == 30 && copy.checks[3].status == nil && copy.checks[3].duration == 10 && copy.checks[4].status == 204)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any])
        object["checks"] = nil
        let old = try JSONDecoder().decode(SessionTimeline.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.checks.isEmpty && old.length == t.length.rounded())
        #expect(old.evidence(at: 185, cells: old.cells)?.uncertainty.contains("weren't stored") == true)
        object["checks"] = ["t": [1], "s": [], "ms": "?"]             // damaged: ignored
        #expect(try JSONDecoder().decode(SessionTimeline.self, from: JSONSerialization.data(withJSONObject: object)).checks.isEmpty)
    }

    @Test func aMomentShowsWhatWasRecordedAndNoMore() throws {
        let t = try #require(session(checks: 30, fails: [3]).timeline), cells = t.cells
        let failed = try #require(t.evidence(at: 185, cells: cells))
        #expect(failed.check.map(TimelineEvidence.text) == "No response after 10 s" && failed.endpointState == .noResponse && failed.up == 1_000_000)
        // After the only failure and before the next check nothing is known.
        #expect(t.evidence(at: 220, cells: cells)?.endpointState == .betweenChecks)
        #expect(t.evidence(at: 245, cells: cells)?.check?.status == 204)
        let quiet = try #require(session(checks: 30, fails: [], traffic: false).timeline)
        #expect(quiet.evidence(at: 100, cells: quiet.cells)?.up == nil && !quiet.hasTraffic)
    }

    @Test func singleChecksStayBounded() {
        var t = SessionTimeline(start: t0)
        for n in 0..<5_000 { t.add(TimelineCheck(offset: Double(n) * 10, status: n == 100 || n == 4_000 ? nil : 204, duration: 0.02)) }
        #expect(t.checks.count <= SessionTimeline.maximumChecks && t.checks.count + t.droppedChecks == 5_000)
        #expect(t.checks.filter { $0.status == nil }.map(\.offset) == [1_000, 40_000])
        for n in 0..<5_000 { t.add(TimelineCheck(offset: 50_000 + Double(n) * 10, status: nil, duration: 10)) }
        #expect(t.checks.count <= SessionTimeline.maximumChecks)
    }
}

@Suite struct HistoryViewTests {
    @Test func listIsSearchedAndGrouped() {
        func made(_ name: String?, _ daysAgo: Double) -> SessionSummary {
            var s = session(checks: 2, fails: [])
            (s.id, s.name, s.start) = (UUID(), name, t0 - daysAgo * 86_400)
            return s
        }
        let all = [made("Zażółć upload", 0), made("Backup", 1), made(nil, 3), made("Old upload", 90)]
        #expect(HistoryList.matching("zazolc", in: all).count <= 1 && HistoryList.matching("UPLOAD", in: all).count == 2 && HistoryList.matching(" ", in: all).count == 4)
        let sections = HistoryList.sections(all, now: t0)
        #expect(sections.prefix(3).map(\.title) == ["Today", "Yesterday", "Previous 7 days"] && sections.count == 4)
    }

    @Test func comparisonSaysWhatIsMissing() {
        let a = session(checks: 100, fails: Set(40..<48), low: 41..<53), b = session(checks: 20, fails: [0], traffic: false, interval: 30)
        let c = SessionComparison(a, b), rows = Dictionary(uniqueKeysWithValues: c.rows.map { ($0.title, $0) })
        #expect(rows["Longest observed interruption"]?.first == "About 8 min" && rows["Longest observed interruption"]?.second == "Single check, length unknown")
        #expect(rows["Unanswered checks"]?.first == "8" && rows["Low-transfer periods"]?.first == "1, 12m" && rows["Low-transfer periods"]?.second == nil)
        #expect(c.caveats.contains { $0.contains("every 60 s in A and every 30 s in B") } && c.caveats.contains("Traffic wasn't measured in either session."))
        #expect(c.span == a.timeline?.length)
    }
}

@MainActor @Suite struct TimelineNavigationTests {
    @Test func issuesZoomPinAndGiveTheFullSessionBack() throws {
        let s = session(checks: 480, fails: [30, 254, 255, 256]), t = try #require(s.timeline), issues = SessionIssue.find(in: s)
        let m = TimelineModel()
        #expect(issues.count == 2 && m.range(t) == t.fullRange)
        m.show(1, of: issues, in: t)
        #expect(m.pinned == issues[1].start && m.range(t).contains(issues[1].end) && m.range(t) != t.fullRange)
        m.show(7, of: issues, in: t)                                  // doesn't exist: nothing moves
        #expect(m.issue == 1)
        m.select(issues[0].start, issues: issues, in: t)              // an event of the other issue
        #expect(m.issue == 0 && m.range(t).contains(issues[0].start))
        m.escape()
        #expect(m.pinned == nil && m.zoom != nil)
        m.escape()
        #expect(m.zoom == nil && m.issue == nil && m.range(t) == t.fullRange)
    }

    @Test func zoomAndStepsStayInsideTheSession() throws {
        let t = try #require(session(checks: 60, fails: []).timeline), m = TimelineModel()
        m.step(-1, in: t)
        #expect(m.pinned.map { $0 <= t.length && $0 > t.length - 2 * t.bucketLength } == true)
        for _ in 0..<500 { m.step(1, in: t) }
        #expect(m.pinned! <= t.length)
        for _ in 0..<30 { m.scale(0.5, in: t) }
        #expect(m.range(t).upperBound > m.range(t).lowerBound && m.range(t).upperBound <= t.length)
        for _ in 0..<30 { m.scale(2, in: t) }
        #expect(m.zoom == nil)
    }
}
