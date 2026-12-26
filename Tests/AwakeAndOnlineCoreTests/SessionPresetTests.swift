import Foundation
import Testing
@testable import AwakeAndOnlineCore

@Suite struct SessionPresetTests {
    @Test func noPresetSwitchesTheMouseJigglerOn() {
        #expect(SessionPreset.allCases.allSatisfy { $0.modules?.jiggler != true })
        #expect(Set(SessionPreset.allCases.compactMap(\.modules?.summary)).count == 5)  // none hides another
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
        #expect(s.preset == .keepAwake)                             // nothing is contacted without a choice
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

    @Test func theMenuSaysWhoIsContactedAndWhatTheReportWillMiss() {
        var s = AppSettings()
        #expect(s.runningCaption == nil)
        s.jigglerEnabled = true                                     // folded away, but never a surprise
        #expect(s.runningCaption == "Mouse Jiggler is on." && s.scopeCaption.contains("Mouse Jiggler is on."))
        s.jigglerEnabled = false
        #expect(s.recorded(hasBattery: true) == "Sleep, power" && s.recorded(hasBattery: false) == "Sleep" && s.scopeCaption == "Stays awake while the lid is open. Connection and traffic aren't recorded.")
        s.apply(.overnight)
        #expect(s.recorded(hasBattery: true) == "Sleep, power, connection, traffic" && s.scopeCaption == "Stays awake while the lid is open. Asks www.apple.com for a small page every 60 s.")
        s.networkMonitorEnabled = false
        #expect(s.scopeCaption.hasSuffix("Traffic isn't recorded."))
        s.apply(.networkDiagnostics)
        #expect(s.scopeCaption.hasPrefix("The Mac may go to sleep."))
        s.endpoint = ""
        #expect(s.scopeCaption.contains("No address to check is set."))
    }

    /// Settings of 1.0.0 and 1.1.0 know nothing of the new kinds. Every switch stays as it was.
    @Test func anUpdateSwitchesNothingOn() throws {
        for (json, preset) in [(#"{"keepAwakeEnabled":true,"probeEnabled":false,"networkMonitorEnabled":false}"#, SessionPreset.keepAwake),
                               (#"{"keepAwakeEnabled":true,"jigglerEnabled":true}"#, .custom),
                               (#"{"keepAwakeEnabled":true,"probeEnabled":true,"networkMonitorEnabled":true,"sessionName":"Backup","endpoint":"https://example.test/"}"#, .overnight)] {
            let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(s.preset == preset && s.probeEnabled == json.contains(#""probeEnabled":true"#) && s.networkMonitorEnabled == json.contains(#""networkMonitorEnabled":true"#))
            #expect(!s.notificationsEnabled && !s.batteryProtectionEnabled && !s.isAutoStopActive && s.durationPreset == .unlimited)
        }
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
