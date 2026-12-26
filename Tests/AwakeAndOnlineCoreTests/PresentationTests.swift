import Foundation
import Testing
@testable import AwakeAndOnlineCore
import NetworkAwareness

@Suite struct PresentationTests {
    @Test func hiddenMenuTimerMatchesSystemFormat() {
        #expect(SessionDisplay.timer(7) == "0:07" && SessionDisplay.timer(-2147) == "35:47")
        #expect(SessionDisplay.timer(5052) == "1:24:12")
    }

    @Test func clockIsFixedWidthAndNeverNegative() {
        #expect(SessionDisplay.clock(0) == "00:00:00")
        #expect(SessionDisplay.clock(5_048) == "01:24:08")
        #expect(SessionDisplay.clock(59.9) == "00:00:59")
        #expect(SessionDisplay.clock(-5) == "00:00:00")
        #expect(SessionDisplay.clock(100 * 3600 + 1) == "100:00:01")
    }

    @Test func sessionTitleDescribesTheSessionNotTheUser() {
        #expect(SessionDisplay.title(state: .stopped, origin: .manual) == "Ready to start")
        #expect(SessionDisplay.title(state: .running, origin: .manual) == "Session running")
        #expect(SessionDisplay.title(state: .running, origin: .scheduled) == "Scheduled session running")
        #expect(SessionDisplay.title(state: .suspended, origin: .manual) == "Session paused")
    }

    @Test func pauseDetailListsReasonsInStableOrder() {
        #expect(SessionDisplay.pauseDetail([]) == nil)
        #expect(SessionDisplay.pauseDetail([.systemSleep]) == "Paused during system sleep")
        #expect(SessionDisplay.pauseDetail([.systemSleep, .sessionInactive])
            == "Paused during system sleep, Paused while another user is active")
    }

    @Test func statusMatchesTheReportWording() {
        #expect(SessionDisplay.status(state: .stopped, started: false) == "Not started")
        #expect(SessionDisplay.status(state: .stopped, started: true) == "Stopped")
        #expect(SessionDisplay.status(state: .running, started: true) == "Running")
        #expect(SessionDisplay.status(state: .suspended, started: true) == "Paused")
    }

    @Test func connectivityHeadlineNeverClaimsMoreThanReachability() {
        #expect(ConnectivityStatus.reachable.headline == "Last check was answered")
        #expect(ConnectivityStatus.unreachable.headline == "Last check got no response")
        #expect(ConnectivityStatus.checking.headline == "Checking the connection…")
        for status in [ConnectivityStatus.off, .waiting, .checking, .reachable, .unreachable] {
            #expect(!status.headline.localizedCaseInsensitiveContains("VPN"))
        }
        #expect(SessionDisplay.connectivityHeadline(.off, enabled: true) == "Checks start with the session")
        #expect(SessionDisplay.connectivityHeadline(.off, enabled: false) == "Connection not checked")
        #expect(SessionDisplay.connectivityHeadline(.reachable, enabled: true) == "Last check was answered")
    }

    @Test func compactDurationAndSeconds() {
        #expect(StatFormat.compactDuration(8_040) == "2h 14m")
        #expect(StatFormat.compactDuration(2_700) == "45m")
        #expect(StatFormat.compactDuration(30) == "30s")
        #expect(StatFormat.compactDuration(3_600) == "1h")
        #expect(StatFormat.seconds(60) == "60 s")
        #expect(StatFormat.seconds(2.5) == "2.5 s")
    }

    @Test func sessionTransferIsUnavailableUntilMeasured() {
        var n = NetworkMonitorStatistics()
        #expect(n.sessionTransfer == nil)
        let flags = InterfaceFlags([.up, .running])
        n.ingest([InterfaceCounterSample(name: "en0", index: 4, flags: flags, bytesIn: 1_000, bytesOut: 100)],
                 at: Date(timeIntervalSince1970: 0))
        #expect(n.sessionTransfer == nil)  // the first sample is only a baseline
        n.ingest([InterfaceCounterSample(name: "en0", index: 4, flags: flags, bytesIn: 13_400, bytesOut: 1_900)],
                 at: Date(timeIntervalSince1970: 2))
        #expect(n.sessionTransfer == TransferPair(down: 12_400, up: 1_800))
        #expect(n.sessionTransfer?.total == 14_200)
    }

    @Test func historySortKeysPutUnmeasuredLast() throws {
        let json = """
        [{"id":"\(UUID().uuidString)","start":0,"end":60,"activeDuration":60,"origin":"manual","endReason":"manual",
          "modules":[],"checksSucceeded":0,"checksFailed":0,"checksCancelled":0,"appBytesSent":0,"appBytesReceived":0,
          "networkChanges":0},
         {"id":"\(UUID().uuidString)","start":0,"end":60,"activeDuration":60,"origin":"manual","endReason":"manual",
          "modules":[],"checksSucceeded":1,"checksFailed":0,"checksCancelled":0,"availability":0,"appBytesSent":0,
          "appBytesReceived":0,"systemBytesDownloaded":0,"systemBytesUploaded":5,"networkChanges":0}]
        """
        let entries = try JSONDecoder().decode([SessionSummary].self, from: Data(json.utf8))
        #expect(entries[0].macTransfer == nil)
        #expect(entries[0].availabilitySortKey < entries[1].availabilitySortKey)
        #expect(entries[0].macTransferSortKey < entries[1].macTransferSortKey)
        #expect(entries[1].macTransfer == TransferPair(down: 0, up: 5))
    }

    @Test func moduleDetails() {
        var s = AppSettings()
        s.jigglerEnabled = false
        #expect(ModuleDetail.jiggler(s, status: .off, hasPermission: true) == "Off")
        s.jigglerEnabled = true
        #expect(ModuleDetail.jiggler(s, status: .off, hasPermission: false) == "Needs Accessibility permission")
        #expect(ModuleDetail.jiggler(s, status: .userActive, hasPermission: true) == "Skipping while the mouse is in use")
        #expect(ModuleDetail.jiggler(s, status: .running, hasPermission: true) == "Every 30 s · 2 pt")

        s.keepAwakeEnabled = false
        #expect(ModuleDetail.keepAwake(s, held: nil) == "Off")
        s.keepAwakeEnabled = true
        #expect(ModuleDetail.keepAwake(s, held: nil) == "Prevent idle sleep")
        s.keepDisplayAwake = true
        #expect(ModuleDetail.keepAwake(s, held: nil) == "Prevent system and display sleep")
        #expect(ModuleDetail.keepAwake(s, held: .systemSleep) == "Preventing idle sleep")
        #expect(ModuleDetail.keepAwake(s, held: .systemAndDisplaySleep) == "Preventing idle and display sleep")

        s.probeEnabled = false
        #expect(ModuleDetail.connectivity(s) == "Off")
        s.probeEnabled = true
        #expect(ModuleDetail.connectivity(s) == "www.apple.com · every 60 s")
        s.endpoint = ""
        #expect(ModuleDetail.connectivity(s) == "No endpoint set")

        #expect(ModuleDetail.networkMonitor(s) == "Off")
        s.networkMonitorEnabled = true
        #expect(ModuleDetail.networkMonitor(s) == "All Mac traffic · every 2 s")
    }

    @Test func welcomeFlagPersistsSeparatelyFromSettings() {
        let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        let store = SettingsStore(defaults: defaults)
        #expect(store.welcomeShown == false)
        store.welcomeShown = true
        #expect(SettingsStore(defaults: defaults).welcomeShown)
        store.save(AppSettings())
        #expect(store.welcomeShown)
    }
}
