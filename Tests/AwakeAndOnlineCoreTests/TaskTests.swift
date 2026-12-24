import Darwin
import Foundation
import Testing
@testable import AwakeAndOnlineCore
@testable import NetworkAwareness

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor final class FakeProcesses: ProcessObserving {
    var alive: Set<ProcessIdentity> = []
    var groups: [Int32: [ProcessIdentity]] = [:]
    var watched: [ProcessIdentity: @MainActor () -> Void] = [:]
    func candidates() -> [SessionTask] { [] }
    func isRunning(_ process: ProcessIdentity) -> Bool { alive.contains(process) }
    func group(of pid: Int32) -> [ProcessIdentity] { (groups[pid] ?? []).filter(alive.contains) }
    func watch(_ process: ProcessIdentity, onExit: @escaping @MainActor () -> Void) { watched[process] = onExit }
    func stopWatching() { watched = [:] }
    func exit(_ process: ProcessIdentity) {
        alive.remove(process)
        watched.removeValue(forKey: process)?()
    }
}

@MainActor @Suite struct TaskTests {
    private final class Clock { var seconds: TimeInterval = 0 }
    private let clock = Clock()
    private let processes = FakeProcesses()
    private let notifier = FakeNotifier()
    private let keepAwake = FakeKeepAwake()

    private func process(_ pid: Int32) -> ProcessIdentity {
        let p = ProcessIdentity(pid: pid, startSeconds: 1_799_999_000, startMicroseconds: pid)
        processes.alive.insert(p)
        return p
    }

    private func task(_ pid: Int32 = 100, name: String = "ffmpeg", leadsGroup: Bool = true, supervised: Bool = false) -> SessionTask {
        SessionTask(process: process(pid), name: name, kind: .command, leadsGroup: leadsGroup, isSupervised: supervised)
    }

    private func controller(url: URL? = nil, _ configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.endsWhenTaskExits = true
        settings.notificationsEnabled = true
        configure(&settings)
        store.save(settings)
        let url = url ?? FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json"), clock = clock
        let c = SessionController(prober: FakeProber(), keepAwake: keepAwake, jiggler: FakeJiggler(), store: store, history: HistoryStore(fileURL: url),
                                  checkpoints: CheckpointStore(fileURL: url.deletingLastPathComponent().appending(path: "session.json")), notifier: notifier,
                                  processes: processes, now: { t0 + clock.seconds }, uptime: { clock.seconds })
        c.exitStatusGrace = 0.02
        return c
    }

    @Test func exitEndsTheSessionAndSaysOnlyThat() throws {
        let c = controller(), ffmpeg = task()
        #expect(processes.watched.isEmpty)
        #expect(c.follow(ffmpeg))
        #expect(processes.watched.isEmpty)                           // choosing isn't observing
        #expect(c.start())
        #expect(keepAwake.isActive && processes.watched.keys.contains(ffmpeg.process))
        clock.seconds = 100
        processes.exit(ffmpeg.process)
        #expect(c.state == .stopped && !keepAwake.isActive && c.task == nil && processes.watched.isEmpty)
        let s = try #require(c.history.first)
        #expect(s.automaticEnd == .taskExited("ffmpeg") && s.endReason == .manual && s.endTitle == "Ended when ffmpeg exited")
        #expect(s.timeline?.events.map(\.kind) == [.taskFollowed, .taskExited])
        #expect(s.task?.exitedAt == t0 + 100 && s.task?.exitStatus == nil)
        let report = SessionReport(s)
        #expect(report.headline == "ffmpeg exited." && report.issues.isEmpty && report.status == "No issues detected")
        #expect(report.detail?.contains("not whether its work succeeded") == true)
        #expect(!report.text.lowercased().contains("completed") && !report.text.lowercased().contains("finished"))
        #expect(notifier.posts == ["Session: ended when ffmpeg exited"])
        #expect(try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s)) == s)
    }

    @Test func offByDefaultAndTheExitIsOnlyRecorded() throws {
        #expect(AppSettings().endsWhenTaskExits)                    // it does nothing without a task
        let c = controller { $0.endsWhenTaskExits = false }, ffmpeg = task()
        c.follow(ffmpeg)
        c.start()
        clock.seconds = 60
        processes.exit(ffmpeg.process)
        #expect(c.state == .running && keepAwake.isActive && notifier.posts == ["ffmpeg exited"])
        c.settings.endsWhenTaskExits = true                          // switched on afterwards
        #expect(c.state == .stopped && c.history.first?.automaticEnd == .taskExited("ffmpeg"))
    }

    @Test func aReusedNumberIsAnotherProcess() {
        let c = controller(), old = task(100)
        c.follow(old)
        processes.alive = [ProcessIdentity(pid: 100, startSeconds: 1_799_999_500, startMicroseconds: 0)]
        #expect(!c.start() && c.state == .stopped && c.task == nil)
        #expect(c.lastError?.contains("already exited") == true)
        #expect(c.start() && c.taskLog == nil)                       // now without a task
        #expect(!c.follow(old))
    }

    @Test func waitsForWhatALauncherLeftBehind() throws {
        let c = controller(), launcher = task(100, name: "build.sh"), worker = process(101), late = process(102)
        processes.groups[100] = [launcher.process, worker]
        c.follow(launcher)
        c.start()
        clock.seconds = 5
        processes.exit(launcher.process)
        #expect(c.state == .running && c.taskLog?.othersLeft == 1)
        #expect(TaskDisplay.status(try #require(c.taskLog), isRunning: true, time: { _ in "9:00" }) == "Exited at 9:00, but 1 process it started was still running")
        processes.groups[100] = [worker, late]                       // started meanwhile
        clock.seconds = 50
        processes.exit(worker)
        #expect(c.state == .running)
        clock.seconds = 90
        processes.exit(late)
        #expect(c.state == .stopped)
        let s = try #require(c.history.first)
        #expect(s.task?.exitedAt == t0 + 5 && s.task?.othersEndedAt == t0 + 90)
        #expect(s.timeline?.events.map(\.kind) == [.taskFollowed, .taskExited, .taskOthersEnded])
    }

    @Test func aPausedSessionEndsWhenItGoesOn() {
        let c = controller(), ffmpeg = task()
        c.follow(ffmpeg)
        c.start()
        c.suspend(.systemSleep)
        processes.exit(ffmpeg.process)
        #expect(c.state == .suspended)
        c.resume(.systemSleep)
        #expect(c.state == .stopped && c.history.first?.automaticEnd?.kind == .taskExited && !keepAwake.isActive)
    }

    @Test func batteryAndTimeComeFirstAfterAPause() {
        for (battery, kind) in [(true, AutomaticEnd.Kind?.some(.lowBattery)), (false, nil)] {
            clock.seconds = 0
            let c = controller { $0.batteryProtectionEnabled = true; $0.durationPreset = .m15 }, ffmpeg = task()
            c.follow(ffmpeg)
            c.start()
            c.suspend(.systemSleep)
            clock.seconds = 3_600
            processes.exit(ffmpeg.process)
            if battery { c.powerChanged(PowerStatus(isOnBattery: true, percent: 9)) }
            c.resume(.systemSleep)
            #expect(c.state == .stopped && c.history.first?.automaticEnd?.kind == kind)
            #expect(c.history.first?.endReason == (battery ? .manual : .timerExpired))
            #expect(c.history.first?.task?.exitedAt != nil)
        }
    }

    @Test func otherRulesStillEndASessionWithATask() throws {
        let c = controller { $0.batteryProtectionEnabled = true }, ffmpeg = task()
        c.follow(ffmpeg)
        c.start()
        c.powerChanged(PowerStatus(isOnBattery: true, percent: 15))
        #expect(c.state == .stopped && processes.alive.contains(ffmpeg.process))  // the process is left alone
        let s = try #require(c.history.first)
        #expect(s.automaticEnd?.kind == .lowBattery && s.task?.exitedAt == nil)
        #expect(SessionReport(s).findings.contains { $0.title == "ffmpeg wasn't seen to exit" })
    }

    @Test func aTaskCanChangeDuringASession() {
        let c = controller(), first = task(100, name: "rsync"), second = task(200, name: "make")
        c.start()
        #expect(c.taskLog == nil)
        c.follow(first)
        c.follow(second)
        processes.exit(first.process)
        #expect(c.state == .running && c.taskLog?.name == "make")
        c.follow(nil)
        #expect(processes.watched.isEmpty && c.state == .running && c.taskLog?.unfollowedAt != nil)
        #expect(c.timeline?.events.map(\.kind) == [.taskFollowed, .taskUnfollowed, .taskFollowed, .taskUnfollowed])
    }

    @Test func anotherHeadlineStillNamesTheTask() {
        let c = controller(), ffmpeg = task()
        c.follow(ffmpeg)
        c.start()
        clock.seconds = 600                                          // nothing recorded for ten minutes: that comes first
        processes.exit(ffmpeg.process)
        let report = c.history.first.map { SessionReport($0) }
        #expect(report?.headline.hasPrefix("Monitoring gap") == true && report?.detail?.contains("The session ended when ffmpeg exited.") == true)
    }

    @Test func afterACrashNothingIsFollowedAgain() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)/history.json")
        let directory = url.deletingLastPathComponent(), ffmpeg = task()
        var c: SessionController? = controller(url: url)
        c?.follow(ffmpeg)
        c?.start()
        let copy = try Data(contentsOf: directory.appending(path: "session.json"))
        c?.stop()
        c = nil
        try FileManager.default.removeItem(at: url)
        try copy.write(to: directory.appending(path: "session.json"))
        let next = controller(url: url), s = try #require(next.history.first)
        #expect(next.state == .stopped && next.task == nil && processes.watched.isEmpty)
        #expect(s.isIncomplete == true && s.task?.name == "ffmpeg" && s.task?.exitedAt == nil)
        #expect(SessionReport(s).findings.contains { $0.detail == "The app closed first, so it isn't known what became of it." })
    }

    // MARK: Supervised commands

    private func request(_ task: SessionTask, name: String? = nil) -> ControlRequest {
        var r = ControlRequest(.start, name: name)
        (r.command, r.process) = (task.name, task.process)
        return r
    }

    @Test func aCommandDecidesTheEndAndKeepsItsStatus() throws {
        let c = controller { $0.endsWhenTaskExits = false; $0.durationPreset = .m15; $0.endsAfterLowActivity = true }
        let make = task(name: "make"), reply = c.handle(request(make))
        #expect(reply.isDone && c.sessionName == "make" && c.endsAt == nil)
        #expect(SessionRules.summary(c.settings, task: c.task) == nil)
        clock.seconds = 100
        processes.exit(make.process)                                 // the kernel is faster than the tool
        #expect(c.state == .running)
        var finished = ControlRequest(.finished)
        (finished.session, finished.exitStatus) = (reply.session, 2)
        #expect(c.handle(finished).isDone && c.state == .stopped)
        let s = try #require(c.history.first), report = SessionReport(s)
        #expect(s.task?.exitStatus == 2 && report.headline == "make exited with status 2.")
        #expect(report.issues.map(\.title) == ["make: exit status 2"] && report.status == "1 event to review")
        #expect(HistoryCSV.export([s]).contains("make,2027-") && HistoryCSV.export([s]).hasSuffix(",2,\r\n"))
        #expect(!c.handle(finished).isDone)                          // nothing is added to a session that is over
    }

    @Test func withoutTheToolTheStatusStaysUnknown() async {
        let c = controller(), make = task(name: "make")
        _ = c.handle(request(make))
        processes.exit(make.process)
        await until { c.state == .stopped }
        #expect(c.history.first?.task?.exitedAt != nil && c.history.first?.task?.exitStatus == nil && c.history.first?.task?.endedBadly == false)
    }

    @Test func requestsNeverReplaceASession() {
        let c = controller()
        #expect(c.handle(ControlRequest(.status)) == ControlReply(isDone: true, message: "No session is running."))
        #expect(c.handle(ControlRequest(.start, name: "overnight work")).isDone)
        let id = c.currentSession, make = task(name: "make")
        for r in [ControlRequest(.start, name: "other"), request(make)] {
            let reply = c.handle(r)
            #expect(!reply.isDone && reply.message.contains("overnight work") && c.currentSession == id && c.task == nil)
        }
        #expect(c.settings.sessionName == "")                        // the name is for this session only
        #expect(c.handle(ControlRequest(.status)).message.hasPrefix("Running: overnight work\n"))
        #expect(c.handle(ControlRequest(.stop)).message == "Session stopped: overnight work.")
        #expect(c.handle(ControlRequest(.stop)).isDone && c.history.count == 1)
    }

    @Test func aRequestTravelsThroughThePort() async throws {
        let name = "online.awakeand.test.\(UUID().uuidString)"
        #expect(ControlPort.ask(ControlRequest(.status), name: name) == nil)
        let port = try #require(ControlPort(name: name) { ControlReply(isDone: true, message: $0.name ?? "") })
        let reply = await Task.detached { ControlPort.ask(ControlRequest(.start, name: "żółw"), name: name) }.value
        #expect(reply == ControlReply(isDone: true, message: "żółw"))
        port.close()
        #expect(await Task.detached { ControlPort.ask(ControlRequest(.status), name: name) }.value == nil)
    }

    // MARK: Older data, menu bar

    @Test func olderSettingsAndHistoryStillLoad() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keepAwakeEnabled":true,"batteryLimit":30}"#.utf8))
        #expect(settings.batteryLimit == 30 && settings.endsWhenTaskExits && !settings.menuBarShowsTime)
        let damaged = try JSONDecoder().decode(TaskLog.self, from: Data(#"{"name":7,"exitStatus":"x"}"#.utf8))
        #expect(damaged.name == "Task" && damaged.exitStatus == nil)
    }

    @Test func rulesInOneLine() {
        var s = AppSettings()
        s.endsWhenTaskExits = false
        #expect(SessionRules.summary(s, task: task()) == nil)
        s.endsWhenTaskExits = true
        #expect(SessionRules.summary(s) == nil)
        #expect(SessionRules.summary(s, task: task()) == "when ffmpeg exits")
        s.endsAfterLowActivity = true
        s.batteryProtectionEnabled = true
        #expect(SessionRules.summary(s, task: task()) == "when ffmpeg exits, after 15 min of low activity, or at 20% battery")
    }

    @Test func timeLeftInTheMenuBar() {
        let c = controller { $0.durationPreset = .h1 }
        c.start()
        #expect(c.minutesLeft == nil)
        c.settings.menuBarShowsTime = true
        #expect(c.minutesLeft == 60 && SessionDisplay.menuBarTime(65) == "1:05")
        c.extend(by: 15)
        #expect(c.minutesLeft == 75)
        c.stop()
        #expect(c.minutesLeft == nil)
    }
}

/// Real, harmless processes that these tests start themselves.
@MainActor @Suite struct RealProcessTests {
    private func launch(_ arguments: [String]) throws -> pid_t {
        var list = arguments.map { strdup($0) } + [nil]
        defer { list.forEach { free($0) } }
        return try SupervisedCommand.launch(&list)
    }

    private func spawn(_ script: String) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        try p.run()
        return p
    }

    @Test func theKernelReportsAnExitOnce() async throws {
        let processes = SystemProcesses(), p = try spawn("exec sleep 30"), id = try #require(SystemProcesses.identity(of: p.processIdentifier))
        #expect(processes.isRunning(id) && abs(id.startedAt.timeIntervalSinceNow) < 5)
        var other = id
        other.startMicroseconds += 1
        #expect(!processes.isRunning(other))
        var exits = 0, wrong = 0
        processes.watch(id) { exits += 1 }
        processes.watch(other) { wrong += 1 }                        // the number belongs to another process
        await until { wrong == 1 }
        #expect(exits == 0)
        p.terminate()                                                // a process of this test
        await until { exits == 1 }
        #expect(!processes.isRunning(id))
        processes.watch(id) { exits += 1 }                           // it is long gone
        await until { exits == 2 }
    }

    @Test func aSessionEndsWithARealProcess() async throws {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "test.\(UUID().uuidString)")!)
        var settings = AppSettings()
        settings.endsWhenTaskExits = true
        store.save(settings)
        let c = SessionController(prober: FakeProber(), keepAwake: FakeKeepAwake(), jiggler: FakeJiggler(), store: store)
        let p = try spawn("sleep 0.4"), id = try #require(SystemProcesses.identity(of: p.processIdentifier))
        c.follow(SessionTask(process: id, name: "sh", kind: .command))
        c.start()
        #expect(c.state == .running)
        await until { c.state == .stopped }
        #expect(c.latestSession?.summary.automaticEnd == .taskExited("sh"))
    }

    @Test func aSuspendedCommandHasntRunYet() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "aao-\(UUID().uuidString)").path
        let discarded = try launch(["/usr/bin/touch", file])
        #expect(SystemProcesses.identity(of: discarded) != nil)
        await settle(150)
        SupervisedCommand.discard(discarded)
        #expect(!FileManager.default.fileExists(atPath: file) && SystemProcesses.identity(of: discarded) == nil)
        #expect(throws: SupervisedCommand.Failure.self) { try launch(["/nowhere/missing"]) }
    }

    @Test func readsTheNameOfAProcess() throws {
        let pid = try launch(["/bin/sleep", "5"])
        defer { SupervisedCommand.discard(pid) }
        #expect(SystemProcesses.table(KERN_PROC_PID, pid).map(\.name) == ["sleep"])
        #expect(SystemProcesses.table(KERN_PROC_PID, 1).map(\.name) == ["launchd"])
    }

    @Test func listsCommandsButNotWaitingShells() {
        func entry(_ pid: Int32, _ name: String, parent: Int32, terminal: Bool = true, uid: uid_t = 501, start: Int = 0) -> SystemProcesses.Entry {
            .init(identity: ProcessIdentity(pid: pid, startSeconds: start, startMicroseconds: 0), name: name, parent: parent, group: pid, uid: uid, hasTerminal: terminal, isZombie: false)
        }
        let table = [entry(10, "Terminal", parent: 1, terminal: false), entry(11, "login", parent: 10, uid: 0), entry(12, "zsh", parent: 11),
                     entry(20, "ffmpeg", parent: 12, start: 5), entry(21, "bash", parent: 12, start: 9), entry(22, "sleep", parent: 21, terminal: false, start: 10),
                     entry(30, "mds", parent: 1, terminal: false), entry(40, "top", parent: 12, uid: 0)]
        let list = SystemProcesses.commands(Dictionary(uniqueKeysWithValues: table.map { ($0.identity.pid, $0) }), apps: [10: "Terminal"], uid: 501, own: 99)
        #expect(list.map(\.name) == ["bash", "ffmpeg", "sleep"] && list.allSatisfy { $0.context == "Terminal" })
        let all = SystemProcesses().candidates()
        #expect(all.allSatisfy { $0.process.pid != getpid() && !$0.name.isEmpty && !$0.name.contains("\0") })
    }
}
