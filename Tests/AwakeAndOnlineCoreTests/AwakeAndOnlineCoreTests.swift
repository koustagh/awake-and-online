import CoreGraphics
import Foundation
import Testing
@testable import AwakeAndOnlineCore
import NetworkAwareness

// MARK: - Fakes

final class FakeProber: HTTPProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0, _inFlight = 0, _maxInFlight = 0, _cancelled = 0, _resets = 0
    let delay: Duration
    let ignoresCancellation: Bool
    let outcome: ProbeOutcome
    let bytesReceived: Int64
    private var _bodyLimits: [Int] = []

    init(delay: Duration = .milliseconds(10), ignoresCancellation: Bool = false,
         outcome: ProbeOutcome = .success(status: 200), bytesReceived: Int64 = 200) {
        self.bytesReceived = bytesReceived
        self.delay = delay
        self.ignoresCancellation = ignoresCancellation
        self.outcome = outcome
    }

    var calls: Int { lock.withLock { _calls } }
    var maxInFlight: Int { lock.withLock { _maxInFlight } }
    var cancelled: Int { lock.withLock { _cancelled } }
    var resets: Int { lock.withLock { _resets } }
    var bodyLimits: [Int] { lock.withLock { _bodyLimits } }

    func probe(_ request: ProbeRequest) async -> ProbeResult {
        lock.withLock {
            _calls += 1; _inFlight += 1; _maxInFlight = max(_maxInFlight, _inFlight)
            _bodyLimits.append(request.bodyLimit)
        }
        defer { lock.withLock { _inFlight -= 1 } }
        var outcome = self.outcome
        if ignoresCancellation {
            let seconds = Double(delay.components.attoseconds) / 1e18 + Double(delay.components.seconds)
            await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() } }
        } else if (try? await Task.sleep(for: delay)) == nil {
            lock.withLock { _cancelled += 1 }
            outcome = .cancelled
        }
        let status: Int? = if case .success(let s) = outcome { s } else { nil }
        return ProbeResult(url: request.url, startedAt: Date(), duration: 0.01, outcome: outcome,
                           httpStatus: status, bytesSent: 100, bytesReceived: min(bytesReceived, Int64(request.bodyLimit)))
    }

    func resetConnections() { lock.withLock { _resets += 1 } }
}

@MainActor final class FakeKeepAwake: KeepAwakeControlling {
    var isActive = false
    var activations = 0
    func activate() throws {
        guard !isActive else { return }
        isActive = true
        activations += 1
    }
    func deactivate() { isActive = false }
}

@MainActor final class FakeJiggler: JiggleControlling {
    var status: JigglerStatus = .off
    var starts = 0
    var onAttempt: (@MainActor (JiggleAttempt) -> Void)?
    func start(distance: Double, interval: TimeInterval) {
        guard status == .off else { return }
        status = .running
        starts += 1
    }
    func stop() { status = .off }
}

@MainActor final class TestClock {
    var date = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { date += seconds }
}

@MainActor
private func makeController(prober: FakeProber = FakeProber(), clock: TestClock? = nil,
                            configure: (inout AppSettings) -> Void = { _ in })
    -> (SessionController, FakeProber, FakeKeepAwake, FakeJiggler) {
    let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
    var settings = AppSettings()
    configure(&settings)
    store.save(settings)
    let keepAwake = FakeKeepAwake(), jiggler = FakeJiggler()
    let controller = SessionController(prober: prober, keepAwake: keepAwake, jiggler: jiggler, store: store,
                                       now: { clock?.date ?? Date() })
    return (controller, prober, keepAwake, jiggler)
}

private func withProbe(_ s: inout AppSettings) {
    s.probeEnabled = true
    s.endpoint = "https://example.test/health"
}

// MARK: - Settings

@Suite struct SettingsTests {
    @Test func defaultsMatchSpec() {
        let s = AppSettings()
        // v0.3: new users get the Apple preset; requests stay opt-in (probe off).
        #expect(s.endpoint == EndpointPreset.apple.url && !s.probeEnabled)
        #expect(s.probeInterval == 60 && s.timeout == 10 && s.bodyLimitKB == 256 && s.method == .get)
        #expect(s.jiggleDistance == 2 && s.jiggleInterval == 30)
    }

    @Test func endpointValidation() throws {
        var s = AppSettings()
        s.endpoint = ""
        #expect(s.probeValidationError == .endpointMissing)
        s.endpoint = "not a url"
        #expect(s.probeValidationError == .endpointInvalid)
        s.endpoint = "http://example.com"
        #expect(s.probeValidationError == .endpointNotHTTPS)
        s.endpoint = " https://example.com/health "
        #expect(s.probeValidationError == nil)
        #expect(try s.probeRequest().bodyLimit == 256 * 1024)
    }

    @Test func numericRanges() {
        var s = AppSettings()
        s.endpoint = "https://example.com"
        s.probeInterval = 5
        #expect(s.probeValidationError == .probeIntervalOutOfRange)
        s.probeInterval = 20; s.timeout = 30
        #expect(s.probeValidationError == .timeoutExceedsInterval)
        s.timeout = 0
        #expect(s.probeValidationError == .timeoutOutOfRange)
        s.timeout = 10; s.bodyLimitKB = 0
        #expect(s.probeValidationError == .bodyLimitOutOfRange)
        s.jiggleDistance = 0
        #expect(s.jigglerValidationError == .jiggleDistanceOutOfRange)
        s.jiggleDistance = 2; s.jiggleInterval = 1
        #expect(s.jigglerValidationError == .jiggleIntervalOutOfRange)
    }

    @Test func onlyEnabledFeaturesAreValidated() {
        var s = AppSettings()
        s.jiggleInterval = 0
        #expect(s.validationError == nil)
        s.jigglerEnabled = true
        #expect(s.validationError == .jiggleIntervalOutOfRange)
    }

    @Test func persistence() {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        #expect(store.load() == AppSettings())
        var s = AppSettings()
        s.endpoint = "https://example.com"
        s.method = .head
        store.save(s)
        #expect(store.load() == s)
    }
}

// MARK: - Session

@MainActor @Suite struct SessionControllerTests {
    @Test func startAndStopAreIdempotent() {
        let (c, _, keepAwake, jiggler) = makeController { $0.jigglerEnabled = true }
        #expect(c.start())
        #expect(c.start())
        #expect(c.state == .running && keepAwake.activations == 1 && jiggler.starts == 1)
        c.stop()
        c.stop()
        #expect(c.state == .stopped && !keepAwake.isActive && jiggler.status == .off && c.startedAt == nil)
    }

    @Test func doesNotStartOnInvalidConfiguration() {
        let (c, prober, keepAwake, _) = makeController { $0.probeEnabled = true; $0.endpoint = "" }
        #expect(!c.start())
        #expect(c.state == .stopped && c.lastError != nil && !keepAwake.isActive && prober.calls == 0)
    }

    @Test func newControllerNeverResumesSession() {
        let (c, prober, keepAwake, _) = makeController(configure: withProbe)
        #expect(c.state == .stopped && !keepAwake.isActive && prober.calls == 0)
    }

    @Test func probesAndRecordsStatistics() async {
        let (c, prober, _, _) = makeController(configure: withProbe)
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(prober.calls == 1)  // 60 s interval: exactly one request so far
        #expect(c.statistics.successCount == 1 && c.statistics.lastStatus == 200)
        #expect(c.statistics.bytesSent == 100 && c.statistics.bytesReceived == 200)
        c.stop()
    }

    @Test func failuresAreCounted() async {
        let (c, _, _, _) = makeController(prober: FakeProber(outcome: .httpError(status: 500)), configure: withProbe)
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(c.statistics.failureCount == 1 && c.statistics.successCount == 0)
        c.stop()
    }

    @Test func stopCancelsInFlightRequest() async {
        let (c, prober, _, _) = makeController(prober: FakeProber(delay: .seconds(60)), configure: withProbe)
        c.start()
        await until { prober.calls == 1 }
        #expect(c.isProbing)
        c.stop()
        await until { prober.cancelled == 1 }
        #expect(!c.isProbing)
        #expect(c.statistics.successCount == 0 && c.statistics.failureCount == 0)
    }

    @Test func repeatedActivationNeverOverlapsRequests() async {
        let (c, prober, keepAwake, _) = makeController(prober: FakeProber(delay: .milliseconds(200)), configure: withProbe)
        for _ in 0..<5 {
            c.start()
            await settle(20)
            c.stop()
        }
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(prober.maxInFlight == 1)
        #expect(keepAwake.activations == 6 && keepAwake.isActive)
        #expect(c.statistics.successCount == 1)
        c.stop()
    }

    @Test func lateCallbackFromPreviousSessionIsIgnored() async {
        let prober = FakeProber(delay: .milliseconds(200), ignoresCancellation: true)
        let (c, _, _, _) = makeController(prober: prober, configure: withProbe)
        c.start()
        await until { prober.calls == 1 }
        c.stop()
        c.start()  // new session; the first request is still running and returns late
        await until { c.statistics.completedCount == 1 }
        #expect(prober.calls == 2)
        #expect(c.statistics.successCount == 1)  // only the second session's result
        c.stop()
        await settle(100)
        #expect(c.statistics.successCount == 1)
    }

    @Test func statisticsResetOnRestart() async {
        let (c, _, _, _) = makeController(configure: withProbe)
        c.start()
        await until { c.statistics.completedCount == 1 }
        #expect(c.statistics.successCount == 1)
        c.stop()
        #expect(c.statistics.successCount == 1)  // still shown after Stop
        c.settings.probeEnabled = false
        c.start()
        #expect(c.statistics.completedCount == 0 && c.statistics.totalBytes == 0 && c.statistics.lastOutcome == nil)
        c.stop()
    }

    @Test func featureTogglesApplyImmediately() {
        let (c, _, keepAwake, jiggler) = makeController()
        c.start()
        #expect(keepAwake.isActive && jiggler.status == .off)
        c.settings.keepAwakeEnabled = false
        c.settings.jigglerEnabled = true
        #expect(!keepAwake.isActive && jiggler.status == .running)
        c.stop()
        c.settings.keepAwakeEnabled = true  // toggling while stopped starts nothing
        #expect(!keepAwake.isActive)
    }

    @Test func enablingProbeWithoutEndpointWhileRunningReportsError() {
        let (c, prober, _, _) = makeController { $0.endpoint = "" }
        c.start()
        c.settings.probeEnabled = true
        #expect(c.lastError != nil && prober.calls == 0)
        c.stop()
    }

    @Test func suspendAndResume() async {
        let (c, prober, keepAwake, jiggler) = makeController { $0.jigglerEnabled = true; withProbe(&$0) }
        c.networkRecheckDelay = 0.01
        c.start()
        c.suspend(.systemSleep)
        c.suspend(.sessionInactive)
        #expect(c.state == .suspended && !keepAwake.isActive && jiggler.status == .off)
        c.resume(.systemSleep)
        #expect(c.state == .suspended)  // still inactive
        c.resume(.sessionInactive)
        #expect(c.state == .running && keepAwake.isActive && jiggler.status == .running)
        await until { c.statistics.completedCount == 1 }
        #expect(prober.maxInFlight == 1)
        c.stop()
    }
}

// MARK: - Keep Awake

@MainActor @Suite struct PowerAssertionTests {
    @Test func activateAndReleaseAreIdempotent() throws {
        let assertion = PowerAssertion()
        try assertion.activate()
        try assertion.activate()
        #expect(assertion.isActive)
        assertion.deactivate()
        assertion.deactivate()
        #expect(!assertion.isActive)
    }
}

// MARK: - Mouse Jiggler

final class FakeCursor: @unchecked Sendable {
    private let lock = NSLock()
    var trusted = true
    var idle: Double = 60
    var buttonDown = false
    /// Events are accepted but don't move the pointer.
    var stuck = false
    var position = CGPoint(x: 100, y: 100)
    var posts: [CGPoint] = []
    let displays = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]

    var system: CursorSystem {
        CursorSystem(
            isTrusted: { self.lock.withLock { self.trusted } },
            secondsSinceMouseInput: { self.lock.withLock { self.idle } },
            isButtonDown: { self.lock.withLock { self.buttonDown } },
            location: { self.lock.withLock { self.position } },
            displayBounds: { self.displays },
            post: { p in self.lock.withLock { self.posts.append(p); if !self.stuck { self.position = p } } }
        )
    }
}

@MainActor @Suite struct MouseJigglerTests {
    @Test func movesAndReturnsWithoutDrift() async {
        let cursor = FakeCursor()
        let attempt = await MouseJiggler(system: cursor.system).jiggleOnce(distance: 2)
        #expect(attempt == .moved)
        #expect(cursor.posts == [CGPoint(x: 102, y: 100), CGPoint(x: 100, y: 100)])
        #expect(cursor.position == CGPoint(x: 100, y: 100))
    }

    @Test func missingAccessibilityPermission() async {
        let cursor = FakeCursor()
        cursor.trusted = false
        let jiggler = MouseJiggler(system: cursor.system)
        #expect(await jiggler.jiggleOnce(distance: 2) == .needsPermission)
        jiggler.start(distance: 2, interval: 30)
        #expect(jiggler.status == .needsPermission)
        jiggler.stop()
        #expect(cursor.posts.isEmpty && jiggler.status == .off)
    }

    @Test func skipsWhileUserIsActive() async {
        let cursor = FakeCursor()
        cursor.idle = 0.5
        #expect(await MouseJiggler(system: cursor.system).jiggleOnce(distance: 2) == .userActive)
        cursor.idle = 60
        cursor.buttonDown = true
        #expect(await MouseJiggler(system: cursor.system).jiggleOnce(distance: 2) == .userActive)
        #expect(cursor.posts.isEmpty)
    }

    /// 0.4.1 counted a cycle even if macOS ignored the event.
    @Test func ignoredEventIsNotACycle() async {
        let cursor = FakeCursor()
        cursor.stuck = true
        #expect(await MouseJiggler(system: cursor.system).jiggleOnce(distance: 2) == .notMoved)
    }

    /// 0.4.1 hid why nothing moved: a permission that belongs to another build
    /// left the cycles at 0 for hours. Every attempt is now reported, and
    /// movement starts by itself once the permission is there.
    @Test func reportsEveryAttemptAndRecovers() async {
        let cursor = FakeCursor()
        cursor.trusted = false
        let jiggler = MouseJiggler(system: cursor.system)
        var attempts: [JiggleAttempt] = []
        jiggler.onAttempt = { attempts.append($0) }
        jiggler.start(distance: 2, interval: 0.05)
        await until { attempts.count >= 2 }
        #expect(attempts.allSatisfy { $0 == .needsPermission } && cursor.posts.isEmpty)

        cursor.trusted = true
        await until { attempts.contains(.moved) }
        #expect(jiggler.status == .running && jiggler.hasPermission)

        cursor.idle = 0.5
        await until { attempts.last == .userActive }
        #expect(jiggler.status == .userActive)
        jiggler.stop()
    }

    @Test func stopsImmediately() async {
        let cursor = FakeCursor()
        let jiggler = MouseJiggler(system: cursor.system)
        jiggler.start(distance: 2, interval: 0.05)
        await until { cursor.posts.count >= 2 }
        jiggler.stop()
        await settle(100)  // an in-flight cycle may still complete its return move (no drift)
        let count = cursor.posts.count
        #expect(count >= 2)
        await settle(200)
        #expect(cursor.posts.count == count)
        #expect(cursor.posts.count % 2 == 0 && cursor.position == CGPoint(x: 100, y: 100))
    }

    @Test func geometryRespectsDisplayBoundaries() {
        let displays = FakeCursor().displays
        // Right edge of the first display: move left instead of onto display 2.
        #expect(JiggleGeometry.target(from: CGPoint(x: 1439, y: 10), distance: 2, displays: displays) == CGPoint(x: 1437, y: 10))
        // Second display.
        #expect(JiggleGeometry.target(from: CGPoint(x: 2000, y: 500), distance: 2, displays: displays) == CGPoint(x: 2002, y: 500))
        // Off-screen origin and display narrower than the movement.
        #expect(JiggleGeometry.target(from: CGPoint(x: -50, y: 0), distance: 2, displays: displays) == nil)
        #expect(JiggleGeometry.target(from: CGPoint(x: 0, y: 0), distance: 5, displays: [CGRect(x: 0, y: 0, width: 3, height: 3)]) == nil)
    }
}
