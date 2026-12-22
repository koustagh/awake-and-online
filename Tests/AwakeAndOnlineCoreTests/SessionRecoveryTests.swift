import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

/// Launches the controller like the app does, on one set of files. `crash()` drops
/// everything without Stop, which is what the files see after a crash.
@MainActor private final class Launch {
    let folder: URL
    let defaults: UserDefaults
    let clock = TestClock()
    let keepAwake = FakeKeepAwake(), jiggler = FakeJiggler(), prober = FakeProber()
    private(set) var controller: SessionController!
    private var checkpoints: CheckpointStore?
    var history: HistoryStore { HistoryStore(fileURL: folder.appending(path: "history.json")) }
    var checkpointURL: URL { folder.appending(path: "session.json") }
    var hasCheckpoint: Bool { FileManager.default.fileExists(atPath: checkpointURL.path) }

    init(configure: (inout AppSettings) -> Void = { _ in }) {
        folder = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        var settings = AppSettings()
        settings.endpoint = "https://example.test/health"
        configure(&settings)
        SettingsStore(defaults: defaults).save(settings)
    }

    @discardableResult
    func launch() -> SessionController {
        controller = make()
        return controller
    }

    func make() -> SessionController {
        let checkpoints = CheckpointStore(fileURL: checkpointURL)
        if self.checkpoints == nil { self.checkpoints = checkpoints }
        let clock = clock, start = Date(timeIntervalSince1970: 1_000_000)
        return SessionController(prober: prober, keepAwake: keepAwake, jiggler: jiggler, store: SettingsStore(defaults: defaults),
                                 counters: FakeCounters(), history: history, checkpoints: checkpoints,
                                 now: { clock.date }, uptime: { clock.date.timeIntervalSince(start) })
    }

    func crash() {
        checkpoints?.release()  // a pending request can keep the controller alive for a while
        checkpoints = nil
        controller = nil
        keepAwake.deactivate()
        jiggler.stop()
    }
}

@MainActor @Suite struct SessionRecoveryTests {
    @Test func aCrashLeavesAnIncompleteSessionThatEndsAtTheLastCheckpoint() async throws {
        let app = Launch { $0.probeEnabled = true }
        app.launch().checkpointInterval = 0.01
        app.controller.start()
        await until { app.controller.statistics.completedCount == 1 }
        app.clock.advance(600)
        let expected = app.clock.date
        await until { (try? Data(contentsOf: app.checkpointURL)).flatMap { try? JSONDecoder().decode(SessionCheckpoint.self, from: $0) }?.savedAt == expected }
        app.crash()
        app.clock.advance(7_200)                                    // nobody watched these two hours
        let entry = try #require(app.launch().history.first)
        #expect(app.controller.history.count == 1 && entry.isIncomplete == true && entry.endTitle == "Ended unexpectedly")
        #expect(entry.duration == 600 && entry.end == expected && entry.checksSucceeded == 1)
        #expect(entry.connectivityLog?.interruptionCount == 0)      // and they are not downtime
        #expect((entry.connectivityLog?.unmonitoredDuration ?? 0) <= 600)
        #expect(!app.hasCheckpoint && app.history.load().count == 1)
        app.crash()
        #expect(app.launch().history.count == 1)                    // recovered once
    }

    @Test func recoveryStartsNothing() async {
        let app = Launch { $0.jigglerEnabled = true; $0.probeEnabled = true }
        app.launch().start()
        await until { app.prober.calls == 1 }
        app.crash()
        let c = app.launch()
        c.evaluateSchedule()
        await settle(50)
        #expect(c.state == .stopped && !app.keepAwake.isActive && app.jiggler.status == .off && app.prober.calls == 1)
    }

    @Test func aScheduleWindowIsNotStartedAgainAfterACrash() {
        let app = Launch {
            $0.schedule.enabled = true
            $0.schedule.weekdays = Set(1...7)
            $0.schedule.startMinute = 0
            $0.schedule.stopMinute = 1_439
        }
        app.launch().evaluateSchedule()
        #expect(app.controller.state == .running)
        app.crash()
        app.launch().evaluateSchedule()
        #expect(app.controller.state == .stopped && app.controller.history.first?.isIncomplete == true)
        #expect(app.controller.history.first?.origin == .scheduled)
    }

    @Test func aNormalEndLeavesNoCheckpoint() {
        let app = Launch()
        for reason in [SessionEndReason.manual, .quit, .timerExpired] {
            app.launch().start()
            #expect(app.hasCheckpoint)
            app.controller.stop(reason: reason)
            #expect(!app.hasCheckpoint)
            app.crash()
        }
        #expect(app.launch().history.map(\.endReason) == [.timerExpired, .quit, .manual])
        #expect(app.controller.history.allSatisfy { $0.isIncomplete == nil })
    }

    @Test func aCrashDuringSleepEndsAtTheStartOfTheSleep() throws {
        let app = Launch()
        app.launch().start()
        app.clock.advance(300)
        app.controller.suspend(.systemSleep)
        app.clock.advance(30_000)
        app.crash()
        let entry = try #require(app.launch().history.first)
        #expect(entry.duration == 300 && entry.activeDuration == 300)
    }

    @Test func damagedAndNewerFilesAreSetAsideAndNothingIsInvented() throws {
        let aside = "session.unreadable.json"
        for content in ["", "{\"version\":1,\"savedAt\":", "[]", "{\"version\":99,\"savedAt\":1}"] {
            let app = Launch()
            try FileManager.default.createDirectory(at: app.folder, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: app.checkpointURL)
            #expect(app.launch().history.isEmpty && !app.hasCheckpoint)
            #expect(try Data(contentsOf: app.folder.appending(path: aside)) == Data(content.utf8))
            #expect(app.controller.start() && app.hasCheckpoint)
            app.controller.stop()
        }
    }

    /// The app can end between saving the history and removing the checkpoint.
    @Test func aSessionIsNeverStoredTwice() throws {
        let app = Launch()
        app.launch().start()
        let checkpoint = try Data(contentsOf: app.checkpointURL)
        app.controller.stop()
        app.crash()
        try checkpoint.write(to: app.checkpointURL)
        #expect(app.launch().history.count == 1 && app.controller.history.first?.isIncomplete == nil && !app.hasCheckpoint)
    }

    @Test func aSecondCopyLeavesTheRunningSessionAlone() {
        let app = Launch()
        app.launch().start()
        let other = app.make()
        #expect(other.history.isEmpty && app.hasCheckpoint)
        other.start()
        other.stop()
        #expect(app.hasCheckpoint)                                  // still the first copy's
        app.controller.stop()
        #expect(!app.hasCheckpoint)
    }

    @Test func aHistoryThatCannotBeWrittenKeepsTheCheckpoint() throws {
        let app = Launch()
        app.launch().start()
        // A folder in place of the file: writing fails, as on a full disk.
        try FileManager.default.createDirectory(at: app.folder.appending(path: "history.json/x"), withIntermediateDirectories: true)
        app.controller.stop()
        #expect(app.hasCheckpoint)
        app.crash()
        try FileManager.default.removeItem(at: app.folder.appending(path: "history.json"))
        #expect(app.launch().history.count == 1 && !app.hasCheckpoint)
    }

    @Test func earlierVersionsCanReadARecoveredSession() throws {
        struct Old: Decodable { var endReason: SessionEndReason; var end: Date }
        let app = Launch()
        app.launch().start()
        app.crash()
        app.launch()
        let raw = try String(contentsOf: app.history.fileURL, encoding: .utf8)
        #expect(raw.contains(#""endReason":"quit""#))               // a value 0.4.2 knows
        #expect(HistoryCSV.export(app.controller.history).contains(",manual,incomplete,"))
    }
}
