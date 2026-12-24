import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

/// Without permission for Mouse Jiggler the pointer stays still, the display turns off and the Mac can
/// lock. The report has to say so, not only mention an unrelated network drop.
@MainActor @Suite struct MouseReportTests {
    private let clock = TestClock(), jiggler = FakeJiggler()

    private func controller() -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var s = AppSettings()
        s.keepAwakeEnabled = true
        s.jigglerEnabled = true
        store.save(s)
        let clock = clock
        return SessionController(prober: FakeProber(), keepAwake: FakeKeepAwake(), jiggler: jiggler, store: store, counters: FakeCounters(),
                                 now: { clock.date }, uptime: { clock.date.timeIntervalSince1970 })
    }

    /// A resume without a pause only marks the time: it stands in for the heartbeat of a real session.
    private func attempts(_ c: SessionController, _ attempt: JiggleAttempt, _ count: Int) {
        for _ in 0..<count { clock.advance(30); jiggler.onAttempt?(attempt); c.resume(.sessionInactive) }
    }

    @Test func aStillPointerAndADarkDisplayAreReported() throws {
        let c = controller()
        c.start()
        attempts(c, .needsPermission, 10)
        c.displayChanged(isOn: false)
        attempts(c, .needsPermission, 60)
        c.displayChanged(isOn: true)
        attempts(c, .needsPermission, 2)
        c.stop()
        let s = try #require(c.latestSession?.summary), r = SessionReport(s, time: { _ in "T" })
        #expect(s.mouse == MouseLog(withoutPermission: 72) && s.displayOffDuration == 1_800)
        #expect(r.headline == "Mouse Jiggler didn't move the pointer." && r.tone == .attention && r.status == "1 event to review")
        #expect(r.detail?.hasPrefix("The Mac stayed awake. Its display turned off at T and was off for 30 min. This copy of the app had no Accessibility permission.") == true)
        #expect(try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func aMoreSeriousFindingDoesNotHideTheStillPointer() {
        let c = controller()
        c.start()
        attempts(c, .needsPermission, 4)
        c.stop()
        var s = c.latestSession!.summary
        s.isIncomplete = true   // a more serious finding
        let r = SessionReport(s, time: { _ in "T" })
        #expect(r.headline == "Ended unexpectedly, and 1 more to review.")
        #expect(r.detail?.contains("Mouse Jiggler didn't move the pointer. This copy of the app had no Accessibility permission.") == true)
    }

    @Test func normalSkipsAreNotAProblem() {
        let c = controller()
        c.start()
        attempts(c, .moved, 5); attempts(c, .userActive, 5); attempts(c, .notMoved, 1)
        c.stop()
        let r = SessionReport(c.latestSession!.summary)
        #expect(r.tone == .good && r.headline == "The Mac stayed awake.")
        c.start()
        attempts(c, .moved, 5); attempts(c, .needsPermission, 1)
        #expect(SessionReport(c.latestSession!.summary, isRunning: true).headline == "Mouse Jiggler didn't work for part of the session.")
        c.stop()
    }

    @Test func aDisplayThatWasOffBeforeTheStartCounts() {
        let c = controller()
        c.displayChanged(isOn: false)
        c.start()
        attempts(c, .moved, 2)
        c.stop()
        #expect(c.latestSession?.summary.displayOffDuration == 60)
        c.settings.jigglerEnabled = false
        c.displayChanged(isOn: true)
        c.start()
        clock.advance(60)
        c.stop()
        #expect(c.latestSession?.summary.displayOffAt == nil && c.latestSession?.summary.mouse == nil)
    }
}
