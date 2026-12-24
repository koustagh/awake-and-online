import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

// MARK: - Helpers

@MainActor final class FakeNotifier: Notifying {
    var authorizationRequests = 0
    var posts: [String] = []
    func requestAuthorization() { authorizationRequests += 1 }
    func post(title: String, body: String) { posts.append(title) }
}

/// Returns queued outcomes in order (the last one repeats).
final class SequenceProber: HTTPProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [ProbeOutcome]
    private var _calls = 0
    init(_ outcomes: [ProbeOutcome]) { self.outcomes = outcomes }
    var calls: Int { lock.withLock { _calls } }
    func probe(_ request: ProbeRequest) async -> ProbeResult {
        let outcome: ProbeOutcome = lock.withLock {
            _calls += 1
            return outcomes.count > 1 ? outcomes.removeFirst() : outcomes[0]
        }
        let status: Int? = switch outcome {
        case .success(let s), .httpError(let s): s
        default: nil
        }
        return ProbeResult(url: request.url, startedAt: Date(), duration: 0.01, outcome: outcome, httpStatus: status)
    }
    func resetConnections() {}
}

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()

/// 2026-12-21 is a Monday.
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
    utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private func tempHistory() -> HistoryStore {
    HistoryStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json"))
}

@MainActor
private struct Harness {
    let controller: SessionController
    let clock: TestClock
    let keepAwake: FakeKeepAwake
    let notifier: FakeNotifier
    let store: SettingsStore
    let history: HistoryStore

    init(prober: any HTTPProbing = FakeProber(), clock: TestClock = TestClock(),
         store: SettingsStore? = nil, history: HistoryStore? = nil,
         configure: (inout AppSettings) -> Void = { _ in }) {
        let store = store ?? SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = store.load()
        configure(&settings)
        store.save(settings)
        self.store = store
        self.clock = clock
        self.history = history ?? tempHistory()
        keepAwake = FakeKeepAwake()
        notifier = FakeNotifier()
        controller = SessionController(prober: prober, keepAwake: keepAwake, jiggler: FakeJiggler(), store: store,
                                       counters: FakeCounters(), history: self.history, notifier: notifier,
                                       now: { clock.date })
        controller.calendar = utc
    }
}

// MARK: - Timed sessions

@MainActor @Suite struct TimedSessionTests {
    @Test func expiresAtWallClockEndAndReleasesResources() {
        let h = Harness { $0.durationPreset = .m15; $0.notificationsEnabled = true }
        #expect(h.controller.start())
        #expect(h.controller.endsAt == h.clock.date + 900)
        h.clock.advance(899)
        h.controller.clockChanged()
        #expect(h.controller.state == .running)
        h.clock.advance(1)
        h.controller.clockChanged()
        #expect(h.controller.state == .stopped && !h.keepAwake.isActive && h.controller.endsAt == nil)
        #expect(h.controller.history.first?.endReason == .timerExpired)
        #expect(h.notifier.posts == ["Keep Awake session completed"])
    }

    @Test func sleepingPastTheEndStopsOnWake() {
        let h = Harness { $0.durationPreset = .custom; $0.customDurationMinutes = 5 }
        h.controller.start()
        h.controller.suspend(.systemSleep)
        h.clock.advance(3600)
        h.controller.resume(.systemSleep)
        #expect(h.controller.state == .stopped)
        #expect(h.controller.history.first?.endReason == .timerExpired)
        #expect(h.notifier.posts.isEmpty)  // notifications are off by default
    }

    @Test func unlimitedHasNoEndAndInvalidCustomDurationDoesNotStart() {
        let h = Harness()
        h.controller.start()
        #expect(h.controller.endsAt == nil)
        h.controller.stop()
        h.controller.settings.durationPreset = .custom
        h.controller.settings.customDurationMinutes = 0
        #expect(!h.controller.start())
        #expect(h.controller.lastError == AppSettings.ValidationError.customDurationOutOfRange.message)
    }
}

// MARK: - Schedule

@Suite struct DailyScheduleTests {
    private var weekdays9to17: DailySchedule {
        var s = DailySchedule()
        s.enabled = true
        return s
    }

    @Test func windowsOnSelectedWeekdaysOnly() {
        let s = weekdays9to17
        #expect(s.activeWindow(at: date(21, 8, 59), calendar: utc) == nil)
        #expect(s.activeWindow(at: date(21, 9), calendar: utc)?.start == date(21, 9))
        #expect(s.activeWindow(at: date(21, 17), calendar: utc) == nil)        // end exclusive
        #expect(s.activeWindow(at: date(26, 10), calendar: utc) == nil)        // Saturday
        #expect(s.nextTransition(after: date(21, 12), calendar: utc) == date(21, 17))
        #expect(s.nextTransition(after: date(25, 17), calendar: utc) == date(28, 9))  // Fri → Mon
    }

    @Test func overnightWindowCrossesMidnight() {
        var s = weekdays9to17
        s.weekdays = [2]           // Monday
        s.startMinute = 22 * 60
        s.stopMinute = 2 * 60
        #expect(s.activeWindow(at: date(21, 23), calendar: utc)?.end == date(22, 2))
        #expect(s.activeWindow(at: date(22, 1, 30), calendar: utc)?.start == date(21, 22))  // Tuesday 01:30
        #expect(s.activeWindow(at: date(22, 2), calendar: utc) == nil)
        #expect(s.activeWindow(at: date(22, 23), calendar: utc) == nil)                     // Tuesday not selected
    }

    @Test func daylightSavingDayUsesWallClockTimes() {
        var s = weekdays9to17
        s.weekdays = [1]            // Sunday 2026-03-29, clocks go forward at 02:00 in Berlin
        s.startMinute = 60
        s.stopMinute = 4 * 60
        let window = s.activeWindow(at: date(29, 3, 30, month: 3), calendar: utc)
        #expect(abs((window?.duration ?? 0) - 7200) < 0.001)
    }

    @Test func disabledOrInvalidNeverActive() {
        var s = DailySchedule()
        #expect(s.activeWindow(at: date(21, 10), calendar: utc) == nil)
        s.enabled = true
        s.stopMinute = s.startMinute
        #expect(!s.isValid && s.nextTransition(after: date(21, 10), calendar: utc) == nil)
    }
}

@MainActor @Suite struct ScheduledSessionTests {
    private func harness(at start: Date, store: SettingsStore? = nil) -> Harness {
        let clock = TestClock()
        clock.date = start
        return Harness(clock: clock, store: store) { $0.schedule.enabled = true }
    }

    @Test func startsAndStopsWithTheWindow() {
        let h = harness(at: date(21, 8))
        h.controller.evaluateSchedule()
        #expect(h.controller.state == .stopped)
        h.clock.date = date(21, 9)
        h.controller.evaluateSchedule()
        #expect(h.controller.state == .running && h.controller.origin == .scheduled && h.controller.endsAt == nil)
        h.clock.date = date(21, 17)
        h.controller.evaluateSchedule()
        #expect(h.controller.state == .stopped && h.controller.history.first?.endReason == .scheduleEnded)
    }

    @Test func manualStopIsNotUndoneInSameWindowEvenAfterRestart() {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        let h = harness(at: date(21, 10), store: store)
        h.controller.evaluateSchedule()            // launch inside the window
        #expect(h.controller.state == .running)
        h.controller.stop()
        h.controller.evaluateSchedule()
        #expect(h.controller.state == .stopped)
        let relaunched = harness(at: date(21, 11), store: store)
        relaunched.controller.evaluateSchedule()
        #expect(relaunched.controller.state == .stopped)
        relaunched.clock.date = date(22, 9)        // next day's window
        relaunched.controller.evaluateSchedule()
        #expect(relaunched.controller.state == .running)
    }

    @Test func manualSessionIsNeverStoppedBySchedule() {
        let h = harness(at: date(21, 8))
        h.controller.start()                        // manual, before the window
        h.clock.date = date(21, 9)
        h.controller.evaluateSchedule()
        #expect(h.controller.origin == .manual)
        h.clock.date = date(21, 17)
        h.controller.evaluateSchedule()
        #expect(h.controller.state == .running)
        h.controller.stop()
        h.clock.date = date(21, 18)
        h.controller.evaluateSchedule()            // stopped manually after the window: stays stopped
        #expect(h.controller.state == .stopped)
    }

    @Test func windowStartWhileAsleepIsHandledOnWake() {
        let h = harness(at: date(21, 8))
        h.controller.suspend(.systemSleep)
        h.clock.date = date(21, 9, 30)
        h.controller.evaluateSchedule()            // e.g. timer fired during dark wake
        #expect(h.controller.state == .stopped)
        h.controller.resume(.systemSleep)
        #expect(h.controller.state == .running && h.controller.origin == .scheduled)
    }

    @Test func clockSetBackOutsideWindowStopsScheduledSession() {
        let h = harness(at: date(21, 10))
        h.controller.evaluateSchedule()
        h.clock.date = date(21, 7)                  // user changed the time
        h.controller.clockChanged()
        #expect(h.controller.state == .stopped)
    }

    @Test func disablingTheScheduleEndsAScheduledSession() {
        let h = harness(at: date(21, 10))
        h.controller.evaluateSchedule()
        h.controller.settings.schedule.enabled = false
        #expect(h.controller.state == .stopped)
    }
}

// MARK: - History and CSV

private func summary(_ n: Int = 0) -> SessionSummary {
    SessionSummary(start: Date(timeIntervalSince1970: Double(n) * 100), end: Date(timeIntervalSince1970: Double(n) * 100 + 60),
                   activeDuration: 60, origin: .manual, endReason: .manual, modules: ["Keep Awake", "Connectivity"],
                   checksSucceeded: 3, checksFailed: 1, checksCancelled: 0, availability: 0.75, averageResponseTime: 0.123,
                   appBytesSent: 10, appBytesReceived: 20, systemBytesDownloaded: nil, systemBytesUploaded: nil,
                   networkChanges: 2)
}

@Suite struct HistoryStoreTests {
    @Test func persistsNewestFirstCapsAndClears() {
        let store = tempHistory()
        #expect(store.load().isEmpty)
        for n in 0..<105 { store.append(summary(n)) }
        let loaded = HistoryStore(fileURL: store.fileURL).load()
        #expect(loaded.count == HistoryStore.maximumEntries)
        #expect(loaded.first?.start == Date(timeIntervalSince1970: 10_400))
        store.clear()
        #expect(store.load().isEmpty)
    }

    @Test func csvExport() {
        var entry = summary()
        entry.modules = ["A,B", "say \"hi\""]
        let csv = HistoryCSV.export([entry])
        let lines = csv.components(separatedBy: "\r\n")
        #expect(lines[0] == HistoryCSV.header)
        #expect(lines[1] == #"1970-01-01T00:00:00Z,1970-01-01T00:01:00Z,60,60,manual,manual,"A,B;say ""hi""",3,1,0,75.0,123,10,20,,,2,,,,,,,,,,,,,,,,,,"#)
        #expect(lines.count == 3 && lines[2].isEmpty)
    }
}

@MainActor @Suite struct HistoryRecordingTests {
    @Test func completedSessionIsSummarized() async {
        let h = Harness { $0.networkMonitorEnabled = true; $0.monitorInterval = 60; $0.keepAwakeEnabled = true }
        h.controller.start()
        await until { h.controller.network.sampleCount == 1 }
        h.controller.stop()
        h.controller.stop()                         // idempotent: one entry
        let entry = h.controller.history.first
        #expect(h.controller.history.count == 1 && entry?.modules == ["Keep Awake", "Network Monitor"])
        #expect(entry?.systemBytesDownloaded == nil)   // one sample only: unavailable, not 0
        #expect(h.history.load().count == 1)
        h.controller.clearHistory()
        #expect(h.controller.history.isEmpty && h.history.load().isEmpty)
    }
}

// MARK: - Notifications and connectivity

@Suite struct ConnectivityAlertTests {
    @Test func onePerOutage() {
        var a = ConnectivityAlerts()
        #expect(a.update(reachable: true) == nil)
        #expect(a.update(reachable: false) == .lost)
        #expect(a.update(reachable: false) == nil)
        #expect(a.update(reachable: false) == nil)
        #expect(a.update(reachable: true) == .restored)
        #expect(a.update(reachable: true) == nil)
    }
}

@MainActor @Suite struct ConnectivityControllerTests {
    @Test func statusAndRecovery() async {
        let prober = SequenceProber([.transportError("offline"), .transportError("offline"), .success(status: 200)])
        let h = Harness(prober: prober) { $0.probeEnabled = true; $0.notificationsEnabled = true }
        h.controller.start()
        await until { h.controller.statistics.completedCount == 1 }
        #expect(h.controller.connectivity == .unreachable)
        #expect(h.notifier.posts == ["Endpoint check failed"])
        // A network change triggers a prompt re-check (debounced) on the new path.
        h.controller.networkRecheckDelay = 0.01
        let wifi = PathSummary(status: "satisfied", interfaces: [.init(name: "en0", type: "wifi")], isExpensive: false,
                               isConstrained: false, supportsIPv4: true, supportsIPv6: true)
        let other = PathSummary(status: "satisfied", interfaces: [.init(name: "utun4", type: "other")], isExpensive: false,
                                isConstrained: false, supportsIPv4: true, supportsIPv6: true)
        h.controller.networkPathChanged(wifi)
        h.controller.networkPathChanged(other)
        h.controller.networkPathChanged(wifi)
        await until { h.controller.statistics.completedCount == 2 }
        await settle(50)
        #expect(prober.calls == 2)                   // burst → one re-check
        #expect(h.controller.statistics.networkChanges == 2)
        h.controller.networkPathChanged(other)
        await until { h.controller.statistics.completedCount == 3 }
        #expect(prober.calls == 3)
        #expect(h.controller.connectivity == .reachable)
        #expect(h.controller.statistics.lastSuccessAt != nil)
        #expect(h.notifier.posts == ["Endpoint check failed", "Endpoint responded again"])
        h.controller.stop()
        #expect(h.controller.connectivity == .off)
    }

    @Test func authorizationRequestedOnlyWhenEnabled() {
        let h = Harness()
        #expect(h.notifier.authorizationRequests == 0)
        h.controller.settings.keepAwakeEnabled.toggle()
        #expect(h.notifier.authorizationRequests == 0)
        h.controller.settings.notificationsEnabled = true
        h.controller.settings.notificationsEnabled = true
        #expect(h.notifier.authorizationRequests == 1)
    }
}

// MARK: - Lifecycle, cleanup, migration, permissions

@MainActor @Suite struct LifecycleTests {
    @Test func rapidStartStopNeverOverlapsAndCleansUp() async {
        let prober = FakeProber(delay: .milliseconds(20))
        let h = Harness(prober: prober) {
            $0.probeEnabled = true; $0.networkMonitorEnabled = true; $0.durationPreset = .h1
        }
        for _ in 0..<50 {
            h.controller.start()
            h.controller.stop()
        }
        await settle(150)
        #expect(prober.maxInFlight <= 1)
        #expect(h.controller.state == .stopped && !h.keepAwake.isActive && !h.controller.isMonitoring)
        #expect(h.controller.endsAt == nil && !h.controller.isProbing && h.controller.keepAwakeHeld == nil)
        #expect(h.controller.history.count == 50)
    }

    @Test func keepAwakeHoldIsReported() {
        let h = Harness()
        h.controller.start()
        #expect(h.controller.keepAwakeHeld == .systemSleep)
        h.controller.suspend(.sessionInactive)
        #expect(h.controller.keepAwakeHeld == nil)
        h.controller.stop()
    }
}

@MainActor @Suite struct PowerAssertionDisplayTests {
    @Test func switchingDisplayModeReplacesAssertion() throws {
        let assertion = PowerAssertion()
        try assertion.activate()
        assertion.setKeepDisplayAwake(true)
        #expect(assertion.isActive && assertion.keepsDisplayAwake)
        assertion.setKeepDisplayAwake(false)
        #expect(assertion.isActive && !assertion.keepsDisplayAwake)
        assertion.deactivate()
        #expect(!assertion.isActive)
    }
}

@Suite struct SettingsMigrationTests {
    @Test func oneUnreadableValueKeepsTheOtherSettings() throws {
        let json = #"{"jigglerEnabled":true,"endpoint":"https://status.example/ping","durationPreset":"fromTheFuture","probeInterval":"x","unknownKey":1,"schedule":{"enabled":true,"startMinute":60}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(s.jigglerEnabled && s.endpoint == "https://status.example/ping")
        #expect(s.durationPreset == .unlimited && s.probeInterval == AppSettings().probeInterval)
        #expect(s.schedule.enabled && s.schedule.startMinute == 60 && s.schedule.stopMinute == 17 * 60)
    }

    @Test func unreadableScheduleStaysOff() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"schedule":{"enabled":true,"weekdays":"all"},"jiggleDistance":5}"#.utf8))
        #expect(!s.schedule.enabled && s.jiggleDistance == 5)
    }

    @Test func v02SettingsKeepCustomEndpointAndGainNewDefaults() throws {
        let v02 = #"{"probeEnabled":true,"endpoint":"https://status.example/ping","networkMonitorEnabled":true,"monitorInterval":5,"transferEndpoint":"https://files.example/1MB"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(v02.utf8))
        #expect(s.endpoint == "https://status.example/ping" && s.monitorInterval == 5)
        #expect(s.durationPreset == .unlimited && !s.schedule.enabled && !s.notificationsEnabled && !s.keepDisplayAwake)
    }

    @Test func emptyEndpointFromOlderVersionStaysEmpty() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"endpoint":""}"#.utf8))
        #expect(s.endpoint.isEmpty)
        #expect(AppSettings().endpoint == EndpointPreset.apple.url)   // new users only
    }

    @Test func roundTrip() throws {
        var s = AppSettings()
        s.schedule.enabled = true
        s.schedule.weekdays = [1, 7]
        s.durationPreset = .custom
        s.customDurationMinutes = 45
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(decoded == s)
    }
}

@MainActor @Suite struct AccessibilityRefreshTests {
    @Test func grantedPermissionIsPickedUpWithoutWaitingACycle() {
        let cursor = FakeCursor()
        cursor.trusted = false
        let jiggler = MouseJiggler(system: cursor.system)
        jiggler.start(distance: 2, interval: 600)
        #expect(jiggler.status == .needsPermission && !jiggler.hasPermission)
        cursor.trusted = true                       // granted in System Settings
        jiggler.refreshPermission()
        #expect(jiggler.status == .running && jiggler.hasPermission)
        cursor.trusted = false                      // revoked
        jiggler.refreshPermission()
        #expect(jiggler.status == .needsPermission)
        jiggler.stop()
        jiggler.refreshPermission()
        #expect(jiggler.status == .off)             // refresh never starts a stopped jiggler
    }
}

// MARK: - 0.4.1 regressions

@MainActor @Suite struct StabilizationTests {
    /// Start only validates enabled modules, so a bad value can surface mid-session.
    /// An interval of 0 would otherwise move the pointer in a tight loop.
    @Test func moduleWithInvalidValuesIsNotStartedDuringSession() {
        let h = Harness { $0.jiggleInterval = 0; $0.monitorInterval = 0 }
        #expect(h.controller.start())
        h.controller.settings.jigglerEnabled = true
        #expect(h.controller.jiggler.status == .off)
        #expect(h.controller.lastError == AppSettings.ValidationError.jiggleIntervalOutOfRange.message)
        h.controller.settings.jigglerEnabled = false
        #expect(h.controller.lastError == nil)
        h.controller.settings.networkMonitorEnabled = true
        #expect(!h.controller.isMonitoring)
        #expect(h.controller.lastError == AppSettings.ValidationError.monitorIntervalOutOfRange.message)
        h.controller.stop()
    }

    @Test func startErrorClearsOnceSettingsChange() {
        let h = Harness { $0.probeEnabled = true; $0.endpoint = "" }
        #expect(!h.controller.start())
        #expect(h.controller.lastError != nil)
        h.controller.settings.endpoint = EndpointPreset.apple.url!
        #expect(h.controller.lastError == nil)
    }

    @Test func unreadableHistoryIsKeptAside() throws {
        let store = tempHistory()
        let folder = store.fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        let h = Harness(history: store)
        h.controller.start()
        h.controller.stop()
        #expect(store.load().count == 1)
        let backup = try Data(contentsOf: folder.appending(path: "history.unreadable.json"))
        #expect(backup == Data("not json".utf8))
    }

    /// Many short sessions leave nothing running, held or scheduled.
    @Test func repeatedFullSessionsReleaseEverything() async {
        let prober = FakeProber(delay: .milliseconds(1))
        let h = Harness(prober: prober) {
            $0.probeEnabled = true; $0.networkMonitorEnabled = true; $0.jigglerEnabled = true; $0.durationPreset = .h1
        }
        h.controller.networkRecheckDelay = 0.01
        for i in 0..<100 {
            h.controller.start()
            if i % 3 == 0 { h.controller.suspend(.systemSleep); h.controller.resume(.systemSleep) }
            if i % 10 == 0 { await until { h.controller.statistics.completedCount == 1 } }
            h.controller.stop()
        }
        await settle(50)
        let calls = prober.calls
        await settle(100)
        #expect(prober.calls == calls && prober.maxInFlight == 1)
        #expect(!h.keepAwake.isActive && h.controller.jiggler.status == .off && !h.controller.isMonitoring)
        #expect(!h.controller.isProbing && h.controller.endsAt == nil)
        #expect(h.controller.history.count == HistoryStore.maximumEntries)
    }
}
