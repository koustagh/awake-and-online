import AppKit
@testable import AwakeAndOnlineCore
import AwakeAndOnlineUI
import NetworkAwareness
import SwiftUI

/// A simulated session through the app's own recorders: one check a minute, traffic in `rate`
/// (bytes per second up and down; nil = Network Monitor off).
func simulated(_ name: String?, start: Date, minutes: Int, fails: Set<Int> = [], errors: Set<Int> = [], asleep: Range<Int>? = nil,
               watch: Bool = false, checked: Bool = true, rate: ((Int) -> (up: Double, down: Double)?)?) -> SessionSummary {
    func at(_ seconds: Double) -> Moment { Moment(date: start + seconds, uptime: seconds) }
    var r = TimelineRecorder(at: at(0), state: .running, hasNetwork: true), log = ConnectivityTimeline(), settings = AppSettings()
    settings.transferWatchUpload = watch
    var transfer = TransferWatch(settings), up = 0.0, down = 0.0, checks = 0, lost = false, answered: Moment?
    if checked { r.checksEnabled(every: 60); log.checksRunning(every: 60, at: at(0)) }
    for step in 0..<(minutes * 6) {
        let t = Double(step) * 10, minute = step / 6
        if let asleep, step == asleep.lowerBound * 6 { r.set(.asleep, at: at(t)); log.checksPaused(.systemSleep, at: at(t)); transfer?.interrupt() }
        if let asleep, step == asleep.upperBound * 6 { r.set(.running, at: at(t)); log.checksRunning(every: 60, at: at(t)) }
        if asleep?.contains(minute) == true { continue }
        if step > 0, let rates = rate?(step) {
            let sample = TrafficSample(bytesIn: UInt64(rates.down * 10), bytesOut: UInt64(rates.up * 10), duration: 10)
            (up, down) = (up + rates.up * 10, down + rates.down * 10)
            r.traffic(sample, every: 10, at: at(t))
            for alert in transfer?.ingest(sample, at: at(t)) ?? [] {
                switch alert {
                case .started(_, let since): r.event(.uploadStart, at: Moment(date: since, uptime: since.timeIntervalSince(start)))
                case .low: if let low = transfer?.summary.periods.last { r.event(.uploadLow, at: at(low.start.timeIntervalSince(start))) }
                case .resumed: r.event(.uploadActive, at: at(t))
                case .stillLow(let low): r.event(.uploadStillLow, detail: ConnectivityDisplay.duration(low.duration), at: at(t))
                }
            }
        }
        if !checked, step % 6 == 0 { r.advance(to: at(t)) }
        guard checked, step % 6 == 0 else { continue }
        let bad = fails.contains(minute), error = errors.contains(minute), took = bad ? 9.9 : 0.018 + Double(minute * 7919 % 23) / 1_000
        checks += 1
        r.check(reachable: !bad, succeeded: !bad && !error, status: bad ? nil : error ? 503 : 204, duration: took, at: at(t + took))
        if bad, !lost { r.event(.endpointLost, at: at(t + took)) }
        if !bad, lost { r.event(.endpointBack, at: at(t + took)) }
        lost = bad
        if bad { transfer?.checkFailed(at: at(t), lastAnswer: answered) } else { answered = at(t + took); transfer?.checkAnswered(at: at(t + took)) }
        log.record(reachable: !bad, hasNetwork: true, failure: bad ? .timedOut : nil, duration: took, at: at(t + took))
    }
    let end = at(Double(minutes) * 60), failed = fails.count + errors.count
    return SessionSummary(start: start, end: end.date, activeDuration: end.uptime - Double(asleep?.count ?? 0) * 60, origin: .manual, endReason: .manual,
                          modules: ["Keep Awake", "Connectivity"] + (rate == nil ? [] : ["Network Monitor"]),
                          checksSucceeded: checks - failed, checksFailed: failed, checksCancelled: 0, availability: Double(checks - failed) / Double(max(1, checks)),
                          averageResponseTime: 0.029, appBytesSent: Int64(checks * 47), appBytesReceived: Int64(checks * 180),
                          systemBytesDownloaded: rate == nil ? nil : UInt64(down), systemBytesUploaded: rate == nil ? nil : UInt64(up), networkChanges: 0,
                          connectivityLog: log.log(at: end), timeline: r.snapshot(at: end).compacted(), transferWatch: transfer?.summary, name: name)
}

private func wave(_ n: Int) -> Double { 1_700_000 + 700_000 * sin(Double(n) / 90) + Double(n * 7919 % 97) * 6_000 }

func redesignHistory() -> [SessionSummary] {
    let today = Calendar.current.startOfDay(for: Date())
    func day(_ back: Int, _ hour: Double) -> Date { today - Double(back) * 86_400 + hour * 3_600 }
    let night = simulated("Overnight upload", start: day(1, 23), minutes: 480, fails: Set(254..<262), watch: true) { n in
        (254 * 6 + 6..<267 * 6).contains(n) ? (900, 2_000) : (wave(n), 60_000 + Double(n * 31 % 50) * 3_000)
    }
    return [
        night,
        simulated("Normal Operation", start: day(1, 14.92), minutes: 49, fails: [0], rate: nil),
        simulated("Backup to NAS", start: day(2, 18), minutes: 134) { (wave($0) * 3, 40_000) },
        simulated("Client footage for the Q4 launch film, second upload attempt", start: day(3, 1), minutes: 420, fails: [30, 200, 201, 202], errors: [300, 301], asleep: 90..<150, watch: true) { n in
            n > 2_000 && n < 2_160 ? (0, 0) : (wave(n) / 2, 300_000)
        },
        sampleHistory().last!,
    ]
}

/// The redesign of 1.0.0, light and dark. REVIEW_HISTORY adds a copy of a real history.
@MainActor
func redesignScreens(_ dir: URL) async {
    let real = ProcessInfo.processInfo.environment["REVIEW_HISTORY"].map { HistoryStore(fileURL: URL(fileURLWithPath: $0)).load() } ?? []
    let past = redesignHistory()
    let idle = makeController(history: past) { $0.apply(.largeUpload); $0.sessionName = "Client footage"; $0.durationPreset = .custom; $0.customDurationMinutes = 90 }
    let until = makeController(history: Array(past.dropFirst(2))) { $0.apply(.overnight); $0.durationPreset = .until; $0.untilMinute = 7 * 60 }
    let invalid = makeController { $0.durationPreset = .custom; $0.customDurationMinutes = 0; $0.jigglerEnabled = true }
    let permission = makeController(permitted: false)
    // An upload that stood still for a while, on a clock that runs fast.
    let busy = await replayedUpload()
    let off = await running(makeController { $0.networkMonitorEnabled = false; $0.jigglerEnabled = false; $0.durationPreset = .unlimited })
    let failing = await running(makeController(prober: .timedOut) { $0.jigglerEnabled = false; $0.sessionName = "Client footage for the Q4 launch film, second attempt" })
    for dark in [true, false] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        func menu(_ c: SessionController, _ name: String, modules: Bool = false, height: CGFloat? = nil) async {
            let view = MenuFrame(content: MenuView(controller: c, showsModules: modules, maximumHeight: height ?? 2_000))
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), titled: false)
        }
        await menu(idle, "01-menu-idle")
        await menu(until, "02-menu-until")
        await menu(invalid, "03-menu-invalid-duration")
        await menu(permission, "04-menu-permission")
        await menu(busy, "05-menu-running")
        await menu(busy, "06-menu-running-modules", modules: true)
        await menu(off, "07-menu-monitor-off")
        await menu(failing, "08-menu-check-failed")
        let c = makeController(history: past), size = CGSize(width: 980, height: 800)
        func history(_ name: String, _ size: CGSize, _ view: HistoryView) async { await render(view, size: size, to: file(name), title: "History") }
        await history("10-report-night", size, HistoryView(controller: c, selection: past[0].id))
        await history("11-report-issue", size, HistoryView(controller: c, selection: past[0].id, issue: 0))
        await history("12-report-one-timeout", size, HistoryView(controller: c, selection: past[1].id))
        await history("13-report-long-name", CGSize(width: 980, height: 1_000), HistoryView(controller: c, selection: past[3].id))
        await history("14-report-small-window", CGSize(width: 680, height: 560), HistoryView(controller: c, selection: past[0].id))
        await history("15-report-older-session", CGSize(width: 980, height: 560), HistoryView(controller: c, selection: past[4].id))
        await history("16-history-table", CGSize(width: 980, height: 460), HistoryView(controller: c, selection: past[0].id, mode: .table))
        await history("17-compare", CGSize(width: 980, height: 940), HistoryView(controller: c, selection: past[0].id, mode: .compare, compareWith: past[3].id))
        await history("18-compare-missing", CGSize(width: 980, height: 900), HistoryView(controller: c, selection: past[1].id, mode: .compare, compareWith: past[4].id))
        await history("19-history-empty", CGSize(width: 980, height: 460), HistoryView(controller: makeController()))
        await history("20-history-search", CGSize(width: 980, height: 560), HistoryView(controller: c, selection: past[2].id, query: "nas"))
        if !real.isEmpty {
            let c = makeController(history: real)
            await history("21-real-session", size, HistoryView(controller: c, selection: real[0].id))
            await history("22-real-session-issue", size, HistoryView(controller: c, selection: real[0].id, issue: 0))
        }
        await render(StatisticsView(controller: busy), size: CGSize(width: 860, height: 800), to: file("30-live-report"), title: "Session Report")
        await render(StatisticsView(controller: busy, pane: .network), size: CGSize(width: 860, height: 740), to: file("31-live-network"), title: "Session Report")
        await render(StatisticsView(controller: makeController()), size: CGSize(width: 860, height: 460), to: file("32-live-empty"), title: "Session Report")
        await render(SettingsView(controller: until, tab: .general), size: CGSize(width: 540, height: 620), to: file("33-settings"), title: "Settings")
    }
    for c in [busy, off, failing] { c.stop() }
}

/// Session rules, battery and recovery (1.1.0), light and dark.
@MainActor
func rulesScreens(_ dir: URL) async {
    let start = Calendar.current.startOfDay(for: Date()) - 3_600
    // The endpoint is silent for eight minutes, and the upload doesn't come back.
    var stuck = simulated("Overnight upload", start: start, minutes: 277, fails: Set(254..<262), watch: true) { n in
        n >= 254 * 6 + 3 ? (900, 2_000) : (wave(n), 60_000 + Double(n * 31 % 50) * 3_000)
    }
    stuck.automaticEnd = .lowActivity([.upload], thresholdKB: 50, minutes: 15)
    var empty = simulated("Render on battery", start: start, minutes: 190, rate: { (Double($0 % 7) * 900, 4_000) })
    empty.automaticEnd = .lowBattery(percent: 20, limit: 20)
    empty.power = PowerLog(startedOnBattery: false, startPercent: 100, endPercent: 20, lowestPercent: 20, disconnections: 1)
    for (minute, kind, detail) in [(31.0, TimelineEvent.Kind.powerDisconnected, "100%"), (189.9, .batteryLow, "20%"), (190, .batteryStopped, nil)] {
        empty.timeline?.add(TimelineEvent(offset: minute * 60, kind: kind, detail: detail))
    }
    func rules(_ s: inout AppSettings) {
        s.apply(.largeUpload)
        s.sessionName = "Client footage"
        s.durationPreset = .until
        s.untilMinute = 7 * 60
        s.endsAfterLowActivity = true
        s.batteryProtectionEnabled = true
    }
    let idle = makeController(history: [stuck]) { rules(&$0) }
    idle.powerChanged(PowerStatus(isOnBattery: false, percent: 100))
    let desktop = makeController(history: []) { rules(&$0) }
    let live = makeController { rules(&$0) }
    live.powerChanged(PowerStatus(isOnBattery: true, percent: 64))
    _ = await running(live)
    let past = makeController(history: [stuck, empty])
    for dark in [true, false] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        for (c, name) in [(idle, "40-menu-rules"), (live, "41-menu-rules-running")] {
            let view = MenuFrame(content: MenuView(controller: c, maximumHeight: 2_000))
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), titled: false)
        }
        await render(SettingsView(controller: idle, tab: .general), size: CGSize(width: 540, height: 900), to: file("42-settings-rules"), title: "Settings")
        await render(SettingsView(controller: desktop, tab: .general), size: CGSize(width: 540, height: 700), to: file("43-settings-no-battery"), title: "Settings")
        let size = CGSize(width: 980, height: 860)
        await render(HistoryView(controller: past, selection: stuck.id), size: size, to: file("44-report-recovery"), title: "History")
        await render(HistoryView(controller: past, selection: stuck.id, issue: 0), size: size, to: file("45-report-recovery-issue"), title: "History")
        await render(HistoryView(controller: past, selection: empty.id), size: size, to: file("46-report-battery"), title: "History")
    }
    live.stop()
}

/// Task sessions (1.2.0), light and dark: before, during and after.
/// What somebody sees in the first minutes, with the settings of a new installation.
@MainActor
func firstScreens(_ dir: URL) async {
    let fresh: (inout AppSettings) -> Void = { $0 = AppSettings() }, monitored: (inout AppSettings) -> Void = { $0 = AppSettings(); $0.apply(.overnight) }
    let quiet = await running(makeController(configure: fresh)), watching = await running(makeController(configure: monitored))
    var kept = simulated(nil, start: Calendar.current.startOfDay(for: Date()) - 3_600, minutes: 480, checked: false, rate: nil)
    (kept.modules, kept.preset, kept.connectivityLog) = (["Keep Awake"], SessionPreset.keepAwake.rawValue, nil)
    let after = makeController(history: [kept])
    let task = makeController(configure: monitored), candidates = FakeProcesses().candidates()
    task.follow(candidates[0])
    let upload = makeController { $0 = AppSettings(); $0.apply(.largeUpload) }
    let night = simulated(nil, start: Calendar.current.startOfDay(for: Date()) - 3_600, minutes: 480, rate: { (wave($0), wave($0) / 4) })
    let full = makeController(history: [night])
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        func menu(_ c: SessionController, _ name: String, modules: Bool = false, tasks: Bool = false) async {
            let view = MenuFrame(content: MenuView(controller: c, showsModules: modules, showsTasks: tasks, maximumHeight: 2_000))
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), titled: false)
        }
        for (started, name) in [(false, "60-welcome"), (true, "61-welcome-running")] {
            let view = WelcomeView(controller: makeController(configure: fresh), hasStarted: started) {}
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), title: "Welcome")
        }
        await menu(makeController(configure: fresh), "62-menu-keep-awake")
        await menu(makeController(configure: monitored), "63-menu-monitored")
        await menu(makeController(configure: monitored), "64-menu-switches", modules: true)
        await menu(makeController(configure: monitored), "65-menu-task-list", tasks: true)
        await menu(task, "66-menu-task")
        await menu(upload, "67-menu-upload")
        await menu(quiet, "68-running-keep-awake")
        await menu(watching, "69-running-monitored")
        let size = CGSize(width: 980, height: 820)
        await render(HistoryView(controller: after, selection: after.history.first?.id), size: size, to: file("70-report-keep-awake"), title: "History")
        await render(HistoryView(controller: full, selection: night.id), size: size, to: file("71-report-monitored"), title: "History")
    }
}

@MainActor
func taskScreens(_ dir: URL) async {
    let start = Calendar.current.startOfDay(for: Date()) - 3_600
    func finished(_ name: String, _ task: String, minutes: Int, status: Int?, left: Int? = nil, fails: Set<Int> = []) -> SessionSummary {
        var s = simulated(name, start: start, minutes: minutes, fails: fails) { (wave($0) / 4, 40_000) }
        var log = TaskLog(name: task, followedAt: start)
        let exit = Double(minutes) * 60 - (left == nil ? 0.4 : 1_260)
        log.exitedAt = start + exit
        log.exitStatus = status
        log.othersLeft = left
        s.timeline?.add(TimelineEvent(offset: 0, kind: .taskFollowed, detail: task))
        s.timeline?.add(TimelineEvent(offset: exit, kind: .taskExited, detail: task))
        if left != nil {
            log.othersEndedAt = s.end - 0.4
            s.timeline?.add(TimelineEvent(offset: Double(minutes) * 60 - 0.4, kind: .taskOthersEnded, detail: task))
        }
        s.task = log
        s.automaticEnd = .taskExited(task)
        return s
    }
    let exited = finished("Client footage", "ffmpeg", minutes: 252, status: nil, fails: [96])
    let failed = finished("make release", "make", minutes: 41, status: 2)
    let launcher = finished("Nightly build", "build.sh", minutes: 96, status: nil, left: 3)
    func configure(_ s: inout AppSettings) {
        s.apply(.overnight)
        s.sessionName = "Client footage"
        s.durationPreset = .until
        s.untilMinute = 7 * 60
        s.endsWhenTaskExits = true
        s.batteryProtectionEnabled = true
    }
    let tasks = FakeProcesses().candidates()
    let idle = makeController(history: [exited], configure: configure), picking = makeController(history: [exited], configure: configure)
    idle.follow(tasks[0])
    let app = makeController { configure(&$0); $0.endsWhenTaskExits = false }
    app.follow(tasks[3])
    let live = makeController(configure: configure)
    live.follow(tasks[0])
    _ = await running(live)
    let over = makeController { configure(&$0); $0.endsWhenTaskExits = false }
    over.follow(tasks[1])
    _ = await running(over)
    (over.processes as? FakeProcesses)?.exit()
    let past = makeController(history: [exited, failed, launcher])
    for dark in [true, false] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        for (c, name) in [(idle, "50-menu-task"), (picking, "51-menu-choose-task"), (app, "52-menu-app"), (live, "53-menu-running"), (over, "54-menu-exited")] {
            let view = MenuFrame(content: MenuView(controller: c, showsTasks: name.hasPrefix("51"), maximumHeight: 2_000))
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), titled: false)
        }
        let size = CGSize(width: 980, height: 820)
        await render(HistoryView(controller: past, selection: exited.id), size: size, to: file("55-report-exited"), title: "History")
        await render(HistoryView(controller: past, selection: failed.id, issue: 0), size: size, to: file("56-report-status"), title: "History")
        await render(HistoryView(controller: past, selection: launcher.id), size: size, to: file("57-report-launcher"), title: "History")
        await render(SettingsView(controller: idle, tab: .general), size: CGSize(width: 540, height: 900), to: file("58-settings"), title: "Settings")
    }
    live.stop()
    over.stop()
}

/// 72 minutes of an upload in a few seconds: the app's own controller on a clock that is moved by hand.
@MainActor
func replayedUpload() async -> SessionController {
    final class Source: InterfaceCounterReading, HTTPProbing, @unchecked Sendable {
        let lock = NSLock()
        var behind: TimeInterval = 72 * 60 + 38, sent: UInt64 = 5_000_000, received: UInt64 = 9_000_000, last = Date.distantPast
        var now: Date { lock.withLock { Date().addingTimeInterval(-behind) } }
        func read() -> [InterfaceCounterSample] {
            lock.withLock {
                sent += behind > 600 && behind < 900 ? 800 : UInt64(wave(Int(behind / 10)) * 10)
                received += 400_000
                return [InterfaceCounterSample(name: "en0", index: 4, flags: [.up, .running, .broadcast], bytesIn: received, bytesOut: sent)]
            }
        }
        func advance() { lock.withLock { behind = max(0, behind - 10) } }
        func probe(_ request: ProbeRequest) async -> ProbeResult {
            let bad = lock.withLock { behind > 840 && behind < 890 }
            return ProbeResult(url: request.url, startedAt: now, duration: 0.024, outcome: bad ? .timedOut : .success(status: 204), httpStatus: bad ? nil : 204)
        }
        func resetConnections() {}
    }
    let source = Source()
    let c = makeController(prober: source, jiggler: FakeJiggler(permitted: true), counters: source, history: redesignHistory(), now: { source.now }) {
        $0.apply(.largeUpload); $0.sessionName = "Client footage"; $0.durationPreset = .custom; $0.customDurationMinutes = 90; $0.monitorInterval = 10
    }
    var steps = 0
    c.monitorPause = { [weak c] interval in
        guard let c, source.lock.withLock({ source.behind }) > 0 else { return (try? await Task.sleep(for: .seconds(interval))) ?? () }
        source.advance()
        steps += 1
        guard steps % 6 == 0 else { return await Task.yield() }
        // One check per simulated minute: switching Connectivity off and on starts one at once.
        let before = c.statistics.completedCount
        c.settings.probeEnabled = false
        c.settings.probeEnabled = true
        for _ in 0..<200 where c.statistics.completedCount == before { try? await Task.sleep(for: .milliseconds(2)) }
    }
    c.start()
    while source.lock.withLock({ source.behind }) > 0 { try? await Task.sleep(for: .milliseconds(50)) }
    try? await Task.sleep(for: .milliseconds(300))
    return c
}

/// The frames of the demo recording: the real menu and History window with simulated sessions,
/// driven by the same jump and clicks a person would use. Also the menus with their switches.
@MainActor
func demoFrames(_ dir: URL) async {
    let past = redesignHistory()
    let idle = makeController(history: past) { $0.apply(.largeUpload); $0.sessionName = "Client footage"; $0.notificationsEnabled = true; $0.monitorInterval = 2 }
    // Controls have their colours only in the key window, and the first activation takes a moment.
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let menu = MenuFrame(content: MenuView(controller: idle, maximumHeight: 2_000))
        let window = makeWindow(menu, size: NSHostingView(rootView: menu).fittingSize, titled: false, title: "")
        for _ in 0..<30 where !window.isKeyWindow { try? await Task.sleep(for: .milliseconds(100)) }
        window.makeFirstResponder(nil)
        await capture(window, to: dir.appending(path: "menu-start-\(dark ? "dark" : "light").png"))
        window.orderOut(nil)
    }
    let window = makeWindow(HistoryView(controller: makeController(history: past), selection: past[0].id), size: CGSize(width: 980, height: 800), titled: true, title: "History")
    window.makeFirstResponder(nil)
    await capture(window, to: dir.appending(path: "10-report.png"))
    ReportNavigation.shared.issueSession = past[0].id
    await capture(window, to: dir.appending(path: "20-issue.png"))
    // Click along the chart: the pinned time and its values follow.
    for step in 0..<14 {
        let point = NSPoint(x: 430 + 36 * Double(step), y: 390)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: step, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0).map { NSApp.postEvent($0, atStart: false) }
            try? await Task.sleep(for: .milliseconds(60))
        }
        await capture(window, to: dir.appending(path: "\(30 + step)-click.png"))
    }
    window.orderOut(nil)
}
