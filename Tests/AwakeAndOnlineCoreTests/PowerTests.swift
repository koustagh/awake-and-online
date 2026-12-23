import Foundation
import IOKit.ps
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func battery(_ percent: Int) -> PowerStatus { PowerStatus(isOnBattery: true, percent: percent) }
private func adapter(_ percent: Int) -> PowerStatus { PowerStatus(isOnBattery: false, percent: percent) }

@MainActor @Suite struct PowerTests {
    private final class Clock { var seconds: TimeInterval = 0 }

    private let clock = Clock()
    private let notifier = FakeNotifier()
    private let keepAwake = FakeKeepAwake()
    private let jiggler = FakeJiggler()

    private func controller(_ configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.jigglerEnabled = true
        settings.batteryProtectionEnabled = true
        settings.notificationsEnabled = true
        configure(&settings)
        store.save(settings)
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json"), clock = clock
        return SessionController(prober: FakeProber(), keepAwake: keepAwake, jiggler: jiggler, store: store, history: HistoryStore(fileURL: url),
                                 notifier: notifier, now: { t0 + clock.seconds }, uptime: { clock.seconds })
    }

    @Test func readsTheBuiltInBatteryOnly() {
        let internalBattery: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true, kIOPSCurrentCapacityKey: 41, kIOPSMaxCapacityKey: 100]
        let ups: [String: Any] = [kIOPSTypeKey: kIOPSUPSType, kIOPSIsPresentKey: true, kIOPSCurrentCapacityKey: 7, kIOPSMaxCapacityKey: 100]
        #expect(PowerObserver.status(providing: kIOPSBatteryPowerValue, sources: [ups, internalBattery]) == battery(41))
        #expect(PowerObserver.status(providing: kIOPSACPowerValue, sources: [internalBattery]) == adapter(41))
        // A desktop Mac, also one on a UPS.
        #expect(PowerObserver.status(providing: kIOPSACPowerValue, sources: []) == PowerStatus(isOnBattery: false, percent: nil))
        #expect(PowerObserver.status(providing: "UPS Power", sources: [ups]) == PowerStatus(isOnBattery: false, percent: nil))
        // A battery without a charge is unknown, not empty.
        #expect(PowerObserver.status(providing: kIOPSBatteryPowerValue, sources: [[kIOPSTypeKey: kIOPSInternalBatteryType]]).percent == nil)
    }

    @Test func endsAtTheLimitAndSaysWhy() throws {
        let c = controller()
        c.powerChanged(battery(60))
        c.start()
        #expect(keepAwake.isActive && (jiggler.status == .running))
        clock.seconds = 100
        c.powerChanged(battery(21))
        #expect(c.state == .running)
        clock.seconds = 140
        c.powerChanged(battery(20))
        #expect(c.state == .stopped && !keepAwake.isActive && !(jiggler.status == .running))
        let s = try #require(c.history.first)
        #expect(s.automaticEnd == .lowBattery(percent: 20, limit: 20) && s.endReason == .manual)
        #expect(s.timeline?.events.map(\.kind) == [.batteryLow, .batteryStopped])
        #expect(s.power == PowerLog(startedOnBattery: true, startPercent: 60, endPercent: 20, lowestPercent: 20))
        #expect(notifier.posts == ["Session: ended at low battery"])
        let report = SessionReport(s)
        #expect(report.headline == "Ended at low battery.")
        #expect(report.issues.map(\.title) == ["Ended at low battery"])
        #expect(try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s)) == s)
        c.powerChanged(adapter(20))
        c.powerChanged(adapter(80))
        #expect(c.state == .stopped)                                 // power is back, the session isn't
    }

    @Test func offByDefaultAndOnlyWithoutAnAdapter() {
        #expect(!AppSettings().batteryProtectionEnabled)
        let off = controller { $0.batteryProtectionEnabled = false }
        off.powerChanged(battery(30))
        off.start()
        off.powerChanged(battery(3))
        #expect(off.state == .running)
        off.stop()
        let c = controller()
        c.powerChanged(adapter(9))
        c.start()
        c.powerChanged(adapter(8))
        #expect(c.state == .running)
        c.powerChanged(battery(8))                                   // unplugged
        #expect(c.state == .stopped)
    }

    @Test func withoutABatteryNothingHappens() {
        let c = controller()
        for status in [nil, PowerStatus(isOnBattery: false, percent: nil), PowerStatus(isOnBattery: true, percent: nil)] {
            c.powerChanged(status)
            #expect(c.start() && c.state == .running)
            c.stop()
            #expect(c.history.first?.power == nil && c.history.first?.automaticEnd == nil)
        }
    }

    @Test func adapterEventsAreRecordedOnce() {
        let c = controller { $0.batteryProtectionEnabled = false }
        c.powerChanged(adapter(80))
        c.start()
        for status in [adapter(81), battery(81), battery(80), battery(20), battery(19), battery(9), adapter(9), adapter(30), battery(30), battery(18)] {
            clock.seconds += 60
            c.powerChanged(status)
        }
        c.stop()
        #expect(c.history.first?.timeline?.events.map(\.kind) == [
            .powerDisconnected, .batteryLow, .batteryLow, .powerConnected, .powerDisconnected, .batteryLow])
        #expect(c.history.first?.power?.disconnections == 2 && c.history.first?.power?.lowestPercent == 9)
        #expect(notifier.posts.isEmpty)
    }

    @Test func aSleepingSessionIsCheckedWhenItGoesOn() {
        let c = controller()
        c.powerChanged(battery(50))
        c.start()
        c.suspend(.systemSleep)
        clock.seconds = 20_000
        c.powerChanged(battery(12))
        #expect(c.state == .suspended)
        c.resume(.systemSleep)
        #expect(c.state == .stopped && !keepAwake.isActive && c.history.first?.automaticEnd?.percent == 12)
    }

    @Test func neitherAPersonNorTheScheduleStartsBelowTheLimit() {
        let c = controller {
            $0.schedule.enabled = true
            $0.schedule.weekdays = [1, 2, 3, 4, 5, 6, 7]
            $0.schedule.startMinute = 0
            $0.schedule.stopMinute = 1_439
        }
        c.powerChanged(battery(10))
        #expect(!c.start() && c.lastError?.contains("10%") == true)
        c.evaluateSchedule()
        #expect(c.state == .stopped && notifier.posts == ["Scheduled session didn't start"])
        c.powerChanged(adapter(10))
        #expect(c.state == .stopped && c.start())
        c.stop()
        #expect(c.history.count == 1)
    }

    @Test func theLimitIsValidatedOnlyWhenUsed() {
        var s = AppSettings()
        s.batteryLimit = 0
        #expect(s.validationError == nil)
        s.batteryProtectionEnabled = true
        #expect(s.validationError == .batteryLimitOutOfRange)
    }

    @Test func theRulesReadAsOneSentence() {
        var s = AppSettings()
        #expect(SessionRules.summary(s) == nil && !s.endsAfterLowActivity)
        s.endsAfterLowActivity = true
        #expect(s.networkMonitorEnabled && s.watchedActivity == .both && s.validationError == nil)
        #expect(SessionRules.summary(s) == "after 15 min of low activity")
        s.watchedActivity = .upload
        s.batteryProtectionEnabled = true
        #expect(SessionRules.summary(s) == "after 15 min of low upload activity, or at 20% battery")
        #expect(SessionRules.progress(s, countdown: nil, power: adapter(50)) == nil)
        #expect(SessionRules.progress(s, countdown: 430, power: battery(64)) == "Activity is low, about 8 min left  ·  Battery at 64%")
        // Without anything to watch the rule isn't active, and says nothing.
        s.apply(.overnight)
        #expect(!s.endsAfterLowActivity && SessionRules.summary(s) == "at 20% battery")
        s.apply(.largeDownload)
        #expect(s.watchedActivity == .download && s.endsAfterLowActivity)
    }
}
