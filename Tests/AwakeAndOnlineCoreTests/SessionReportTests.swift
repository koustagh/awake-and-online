import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Moment { Moment(date: t0 + minutes * 60, uptime: minutes * 60) }
/// Minutes since the start, so that no expectation depends on the locale.
private func clock(_ date: Date) -> String { "m\(Int((date.timeIntervalSince(t0) / 60).rounded()))" }

/// Builds a summary through the app's own recorders.
private struct Night {
    var recorder = TimelineRecorder(at: at(0), state: .running, hasNetwork: true)
    var log = ConnectivityTimeline()
    var ok = 0, failed = 0, minute = 0.0
    var modules = ["Keep Awake", "Connectivity", "Network Monitor"]

    init() {
        recorder.checksEnabled(every: 60)
        log.checksRunning(every: 60, at: at(0))
    }

    mutating func checks(_ minutes: Int, reachable: Bool = true, success: Bool = true, network: Bool = true, failure: ProbeFailure? = nil) {
        recorder.set(hasNetwork: network, at: at(minute))
        for n in 0..<minutes {
            minute += 1
            log.record(reachable: reachable, hasNetwork: network, failure: failure, duration: 1, at: at(minute))
            recorder.check(reachable: reachable, succeeded: success && reachable, at: at(minute))
            if n == 0, !reachable { recorder.event(.endpointLost, at: at(minute)) }
            if success && reachable { ok += 1 } else { failed += 1 }
        }
        if !reachable { minute += 0 }
    }

    mutating func back() { recorder.event(.endpointBack, at: at(minute + 1)) }

    mutating func sleep(_ minutes: Double) {
        recorder.set(.asleep, at: at(minute))
        log.checksPaused(.systemSleep, at: at(minute))
        minute += minutes
        recorder.set(.running, at: at(minute))
        log.checksRunning(every: 60, at: at(minute))
    }

    func summary(_ change: (inout SessionSummary) -> Void = { _ in }) -> SessionSummary {
        var s = SessionSummary(start: t0, end: at(minute).date, activeDuration: minute * 60, origin: .manual, endReason: .manual, modules: modules,
                               checksSucceeded: ok, checksFailed: failed, checksCancelled: 0,
                               availability: ok + failed > 0 ? Double(ok) / Double(ok + failed) : nil, appBytesSent: 0, appBytesReceived: 0,
                               systemBytesDownloaded: 1_000_000, systemBytesUploaded: 2_000_000, networkChanges: 0,
                               connectivityLog: log.log(at: at(minute)), timeline: recorder.snapshot(at: at(minute)))
        change(&s)
        return s
    }
}

private func report(_ s: SessionSummary, running: Bool = false) -> SessionReport { SessionReport(s, isRunning: running, time: clock) }

@Suite struct SessionReportTests {
    @Test func aQuietNightSaysSoAndSaysWhatItCannotSee() {
        var n = Night()
        n.checks(480)
        let r = report(n.summary { $0.name = "Overnight backup" })
        #expect(r.title == "Overnight backup" && r.headline == "Nothing unusual was observed." && r.status == "No issues detected" && r.tone == .good)
        #expect(r.findings.map(\.kind) == [.nothingUnusual] && r.findings[0].detail == "All 480 checks were answered.")
        #expect(r.entries.map(\.title) == ["Session started", "Session ended"])
        #expect(r.limits.contains { $0.contains("doesn't mean that the internet was down") } && r.limits.contains { $0.contains("doesn't show whether a particular upload") })
        #expect(report(n.summary(), running: true).headline == "Nothing unusual so far.")
    }

    @Test func aSessionThatOnlyKeptAwakeClaimsNothingElse() {
        var n = Night()
        n.modules = ["Keep Awake"]
        n.checks(480)
        let s = n.summary { $0.checksSucceeded = 0; $0.systemBytesDownloaded = nil; $0.systemBytesUploaded = nil; $0.connectivityLog = nil }, r = report(s)
        #expect(r.headline == "The Mac stayed awake." && r.detail == "Connection and traffic weren't recorded." && r.status == "Stayed awake")
        #expect(r.facts.map(\.kind) == [.mac, .connection, .traffic, .end])
        #expect(r.facts.filter(\.isMissing).map(\.value) == ["Not recorded", "Not recorded"])
        #expect(!r.text.contains("0 B") && !r.text.contains("Nothing unusual"))
        #expect(report(s, running: true).headline == "Nothing unusual so far.")
        n.sleep(60)
        #expect(report(n.summary { $0.connectivityLog = nil }).facts[0].value == "Asleep for 1 h")
    }

    @Test func theFactsAnswerTheSameQuestionsAndKeepTheirLimits() {
        var n = Night()
        n.checks(100)
        n.checks(8, reachable: false)
        n.checks(100)
        let s = n.summary {
            $0.power = PowerLog(startedOnBattery: false, startPercent: 90, endPercent: 70, lowestPercent: 60, disconnections: 1)
            var task = TaskLog(name: "make", followedAt: t0)
            task.exitedAt = t0 + 60
            $0.task = task
        }
        let facts = report(s).facts
        #expect(facts.map(\.kind) == [.mac, .connection, .traffic, .power, .task, .end])
        #expect(facts[1].value == "8 of 208 checks got no answer" && facts[1].tone == .attention)
        #expect(facts[3].value == "Adapter disconnected once" && facts[3].detail == "Battery 90% to 70%, lowest 60%")
        #expect(facts[4].value.hasPrefix("make: exited at m1") && facts[4].detail == "Exit status not known")
        #expect(facts.last?.value == "Stopped" && report(s, running: true).facts.last?.kind == .task)
        // A gap is neither sleep nor being awake.
        n.minute += 45
        n.checks(5)
        #expect(report(n.summary()).facts[0].value == "No sleep seen" && report(n.summary()).facts[0].detail?.hasPrefix("Nothing recorded for") == true)
    }

    @Test func anUnreachableEndpointIsNotCalledAnInternetOutage() {
        var n = Night()
        n.checks(100)
        n.checks(8, reachable: false, failure: .nameLookup)
        n.back()
        n.checks(100)
        let r = report(n.summary())
        #expect(r.headline == "The endpoint responded again at m109." && r.findings[0].title == "8 checks in a row got no response" && r.tone == .problem && r.findings.map(\.kind) == [.unreachable])
        let detail = r.findings[0].detail ?? ""
        #expect(detail.contains("About 8 min") && detail.contains("macOS reported a network, but the endpoint didn't respond") && detail.contains("(DNS)"))
        #expect(!r.text.lowercased().contains("internet was down.") || r.text.contains("doesn't mean that the internet was down"))
        let entry = r.entries[1]
        #expect(entry.title == "First unanswered check" && entry.time == "m101" && entry.detail == "8 unanswered checks")
        #expect(r.entries.map(\.title) == ["Session started", "First unanswered check", "Endpoint responded again", "Session ended"])
    }

    @Test func causesStayApart() {
        var n = Night()
        n.checks(30)
        n.recorder.event(.networkLost, at: at(30))
        n.checks(10, reachable: false, network: false, failure: .notConnected)
        n.checks(30)
        n.checks(5, success: false)
        n.checks(5)
        n.sleep(60)
        n.checks(10)
        let r = report(n.summary())
        #expect(r.findings.map(\.kind) == [.noNetwork, .unreachable, .httpErrors, .slept])
        #expect(r.headline == "No network connection for 10 min, and 3 more to review.")
        #expect(r.findings[1].detail?.contains("macOS reported no network connection") == true && r.findings[1].detail?.contains("internet connection for the check") == false)
        #expect(r.findings[2].title == "5 checks answered with an error" && r.findings[3].title == "Mac asleep for 1 h")
        #expect(r.entries.contains { $0.title == "Mac went to sleep" && $0.detail == "For 1 h" && !$0.time.hasPrefix("≈") })
        #expect(r.entries.contains { $0.title == "Endpoint answered with an error" && $0.time.hasPrefix("≈") })
    }

    @Test func aSilenceIsAGapNotAnOutageAndNotGood() {
        var n = Night()
        n.checks(20)
        n.minute += 45                                                // nobody wrote anything
        n.checks(20)
        let r = report(n.summary())
        #expect(r.findings.map(\.kind) == [.notRecorded] && r.tone == .attention)
        #expect(r.findings[0].title.hasPrefix("Monitoring gap of 4") && r.findings[0].detail?.contains("neither") == true)
        #expect(r.entries.contains { $0.title == "Monitoring gap, cause unknown" })
    }

    @Test func aCrashIsSaidFirstAndTheEndIsUnknown() {
        var n = Night()
        n.checks(5)
        n.checks(3, reachable: false)
        let r = report(n.summary { $0.isIncomplete = true; $0.endReason = .quit })
        #expect(r.headline == "Ended unexpectedly, and 1 more to review." && r.entries.last?.title == "Last saved state")
        #expect(r.entries[1].detail == "3 unanswered checks, no end observed")
    }

    @Test func olderSessionsNeverReadAsUneventful() {
        var n = Night()
        n.checks(60)
        n.checks(2, reachable: false)
        let old = report(n.summary { $0.timeline = nil; $0.connectivityLog = nil })     // 0.4.2
        #expect(old.headline == "Only totals were recorded." && old.tone == .neutral && old.entries.isEmpty)
        #expect(old.findings[0].detail == "2 of 62 checks failed. When and why wasn't recorded.")
        #expect(old.limits.contains { $0.contains("older version") } && old.limits.contains("When checks failed wasn't recorded."))
        var quiet = Night()
        quiet.checks(60)
        #expect(report(quiet.summary { $0.timeline = nil }).headline == "Every check got a response.")   // 0.4.3
        let bare = report(n.summary { $0.modules = ["Keep Awake"]; $0.systemBytesDownloaded = nil; $0.systemBytesUploaded = nil })
        #expect(bare.transfer == nil && bare.limits.contains("Network Monitor was off, so traffic wasn't measured."))
        #expect(bare.limits.contains { $0.hasPrefix("Connectivity was off") })
    }

    @Test func lowActivityIsNeverAFinishedUpload() {
        var n = Night()
        n.checks(120)
        n.recorder.event(.uploadLow, at: at(60))
        var watch = TransferWatchLog(thresholdKB: 50, inactivityMinutes: 5, directions: [.upload])
        watch.activeDirections = [.upload]
        watch.periods = [LowActivityPeriod(direction: .upload, start: at(60).date, end: at(120).date, duration: 3_600)]
        watch.periodCount = 1
        let r = report(n.summary { $0.transferWatch = watch })
        #expect(r.headline == "Upload activity became low about m60.")
        #expect(r.findings[0].detail == "Low until the end of the session, about 1 h. Below 50 KB/s for at least 5 min.")
        #expect(r.entries.contains { $0.title == "Upload activity fell" && $0.time == "≈ m60" && $0.detail?.contains("or longer") == true })
        watch.periods = []
        watch.activeDirections = []
        #expect(report(n.summary { $0.transferWatch = watch }).findings.contains { $0.kind == .noActivity })
        watch.activeDirections = nil                                  // 0.5.0 didn't store it
        #expect(!report(n.summary { $0.transferWatch = watch }).findings.contains { $0.kind == .noActivity })
        for word in ["finished successfully", "complete", "failed"] { #expect(!r.findings.map { $0.title + ($0.detail ?? "") }.joined().contains(word)) }
    }

    @Test func manyEventsKeepTheImportantOnes() {
        var n = Night()
        n.checks(10)
        for k in 0..<58 { n.recorder.event(.networkChanged, detail: "Wi-Fi", at: at(10 + Double(k) / 10)) }
        n.checks(5)
        n.checks(3, reachable: false)
        n.back()
        n.checks(3)
        let r = report(n.summary())
        #expect(r.entries.count == SessionReport.maximumEntries && r.hiddenEntries == 22)
        #expect(r.entries.contains { $0.title == "First unanswered check" })
        #expect(r.entries.map(\.id) == Array(0..<r.entries.count))
    }

    @Test func everyLimitOfTheTextHolds() {
        var n = Night()
        n.checks(3)
        let text = report(n.summary { $0.name = "Upload to Dropbox" }).text
        #expect(text.hasPrefix("Upload to Dropbox\n") && text.contains("\nNothing unusual was observed.\n") && text.contains("Traffic: 2.0 MB up, 1.0 MB down (all apps together)"))
        #expect(!text.contains("http") && text.contains("About these measurements"))
    }
}

@Suite struct SessionNameTests {
    @Test func namesAreOneShortLine() {
        #expect(SessionName.clean("  Overnight\nbackup ") == "Overnight backup" && SessionName.clean(" \n ") == nil)
        #expect(SessionName.clean(String(repeating: "x", count: 500))?.count == 60)
    }

    @Test func eachPresetRemembersItsName() {
        var s = AppSettings()
        s.apply(.overnight)
        s.sessionName = "Nightly backup"
        s.apply(.largeUpload)
        #expect(s.sessionName.isEmpty)
        s.sessionName = "Upload to Dropbox"
        s.apply(.overnight)
        #expect(s.sessionName == "Nightly backup")
        s.jigglerEnabled = true                                       // becomes Custom; what was typed stays
        #expect(s.preset == .custom && s.sessionName == "Nightly backup")
        s.apply(.largeUpload)
        #expect(s.sessionName == "Upload to Dropbox")
    }

    @Test func titlesFallBackToThePreset() {
        var s = Night().summary()
        #expect(s.title == "Session")
        s.preset = "largeUpload"
        #expect(s.title == "Large upload")
        s.preset = "from a newer version"
        #expect(s.title == "Session")
        s.name = "=HYPERLINK(1)"
        #expect(HistoryCSV.export([s]).contains("'=HYPERLINK(1)") && HistoryCSV.header.hasSuffix(",name,task,task_exited,task_exit_status,task_signal"))
    }

    @MainActor @Test func namesReachHistoryAndCanBeChanged() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        let c = SessionController(prober: FakeProber(), keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store,
                                  counters: FakeCounters(), history: HistoryStore(fileURL: url))
        #expect(c.latestSession == nil)
        c.start()
        #expect(c.latestSession?.isRunning == true && c.sessionName == nil)     // no name is needed
        c.rename(try #require(c.latestSession?.summary.id), to: " AI coding session ")
        c.stop()
        #expect(c.history.first?.name == "AI coding session" && c.latestSession?.isRunning == false)
        c.settings.sessionName = "Large download"
        c.start(); c.stop()
        #expect(c.history.map(\.name) == ["Large download", "AI coding session"])
        c.rename(c.history[1].id, to: "")
        c.rename(c.history[0].id, to: "Photos")
        #expect(HistoryStore(fileURL: url).load().map(\.name) == ["Photos", nil] && c.latestSession?.summary.name == "Photos")
        c.clearHistory()
        #expect(c.latestSession == nil)
    }

    /// 0.5.0 must still read a history written by this version, and the other way round.
    @Test func newFieldsAreOptional() throws {
        var s = Night().summary()
        s.name = "A"
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        for key in ["name", "preset"] { object[key] = nil }
        let old = try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.name == nil && old.title == "Session" && old.timeline == s.timeline)
    }
}

@Suite struct TimelineZoomTests {
    private var night: SessionTimeline {
        var r = TimelineRecorder(at: at(0), state: .running, hasNetwork: true)
        r.event(.sleep, at: at(240))
        return r.snapshot(at: at(480))
    }

    @Test func zoomStaysInsideAndNeverGoesBelowTheData() {
        let t = night
        #expect(t.fullRange == 0...28_800 && t.shortestRange == 480)
        #expect(t.zoomed(t.fullRange, by: 0.5) == 7_200...21_600)
        #expect(t.zoomed(t.fullRange, by: 0.5, around: 0) == 0...14_400)
        #expect(t.zoomed(7_200...21_600, by: 4) == t.fullRange)
        #expect(t.clamped(100, 101).upperBound - t.clamped(100, 101).lowerBound == 480)
        #expect(t.clamped(28_800, 28_790) == 28_320...28_800)         // dragged backwards, at the end
    }

    @Test func positionsFollowTheVisiblePart() {
        let t = night
        #expect(t.index(at: 0, in: 14_400...28_800) == Int(14_400 / t.bucketLength) && t.index(at: 1, in: 14_400...28_800) == t.buckets.count - 1)
        #expect(t.events(in: Int(14_400 / t.bucketLength)).map(\.kind) == [.sleep] && t.events(in: 3).isEmpty)
    }
}

@Suite struct ProbeFailureTests {
    @Test func systemErrorsKeepTheirMeaning() {
        #expect(ProbeFailure(.cannotFindHost) == .nameLookup && ProbeFailure(.notConnectedToInternet) == .notConnected)
        #expect(ProbeFailure(.serverCertificateUntrusted) == .secureConnection && ProbeFailure(.badURL) == .other)
        let url = URL(string: "https://example.test")!
        func result(_ o: ProbeOutcome, _ status: Int? = nil) -> ProbeResult { ProbeResult(url: url, startedAt: t0, duration: 1, outcome: o, httpStatus: status) }
        #expect(result(.timedOut).failure == .timedOut && result(.cancelled).failure == nil && result(.httpError(status: 503), 503).failure == nil)
    }
}
