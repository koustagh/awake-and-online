import Foundation
import Testing
@testable import AwakeAndOnlineCore

@Suite struct SessionPresetTests {
    @Test func noPresetSwitchesTheMouseJigglerOn() {
        #expect(SessionPreset.allCases.allSatisfy { $0.modules?.jiggler != true })
        #expect(Set(SessionPreset.allCases.compactMap(\.modules?.summary)).count == 4)  // none hides another
    }

    @Test func aPresetChangesOnlyTheSwitches() {
        var s = AppSettings()
        s.jigglerEnabled = true
        s.durationPreset = .custom
        s.customDurationMinutes = 77
        s.schedule.enabled = true
        s.schedule.startMinute = 111
        s.endpoint = "https://example.test/x"
        s.monitorInterval = 7
        s.transferWatchThresholdKB = 300
        s.notificationsEnabled = true
        let before = s
        for preset in SessionPreset.allCases where preset != .custom {
            s.apply(preset)
            #expect(s.preset == preset && s.modules == preset.modules)
            var others = s
            others.modules = before.modules
            others.customModules = nil
            #expect(others == before)
        }
        s.apply(.custom)                                            // after several presets
        #expect(s.modules == before.modules && s.preset == .custom)
    }

    @Test func flippingASwitchLeadsToCustomAndIsRemembered() throws {
        var s = AppSettings()
        #expect(s.preset == .custom && s.presetCaption == nil)       // new users keep their defaults
        s.apply(.overnight)
        s.networkMonitorEnabled = false
        #expect(s.preset == .custom)
        s.apply(.largeUpload)
        s = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))  // a restart
        s.apply(.custom)
        #expect(s.modules == ModuleSelection(keepAwake: true, connectivity: true))
        s.apply(.custom)
        #expect(s.modules == ModuleSelection(keepAwake: true, connectivity: true))
    }

    @Test func customWithoutAMemoryChangesNothing() {
        var s = AppSettings()
        s.modules = SessionPreset.overnight.modules!                 // set by hand
        s.apply(.custom)
        #expect(s.preset == .overnight)
    }

    @Test func theCaptionSaysWhatIsSwitchedOn() {
        var s = AppSettings()
        s.apply(.largeUpload)
        #expect(s.presetCaption == "Switches on Keep Awake, Connectivity, Network Monitor, upload watch. Notifications are off, so low activity is only recorded.")
        s.notificationsEnabled = true
        s.schedule.enabled = true
        s.apply(.networkDiagnostics)
        #expect(s.presetCaption == "Switches on Connectivity, Network Monitor. Scheduled sessions use it too.")
    }

    @MainActor @Test func choosingAPresetStartsNothing() async {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        let prober = FakeProber(), keepAwake = FakeKeepAwake()
        let c = SessionController(prober: prober, keepAwake: keepAwake, jiggler: FakeJiggler(), store: store, counters: FakeCounters())
        var s = c.settings
        s.apply(.overnight)
        c.settings = s
        await settle(30)
        #expect(c.state == .stopped && prober.calls == 0 && !keepAwake.isActive && !c.isMonitoring)
        #expect(store.load().preset == .overnight)
    }
}
