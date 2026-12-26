// Development tool (not shipped). Deterministically renders:
//   swift run DesignSnapshots assets  <dir>  app icon (.iconset → .icns via iconutil), brand mark SVG/PNG, menu bar templates
//   swift run DesignSnapshots dmg     <dir>  installer window background (1x and 2x)
//   swift run DesignSnapshots screens <dir>  design review screenshots, light and dark
//   … marketing <dir>  a replayed 84-minute session in US English, without taking the focus
// Screens use fake services and simulated data: no network, no power
// assertion, no pointer movement, isolated defaults and a temporary history.
import AppKit
import AwakeAndOnlineCore
import AwakeAndOnlineUI
import NetworkAwareness
import SwiftUI

// MARK: - Fakes

final class FakeProber: HTTPProbing, @unchecked Sendable {
    let outcome: ProbeOutcome
    init(_ outcome: ProbeOutcome) { self.outcome = outcome }

    func probe(_ request: ProbeRequest) async -> ProbeResult {
        try? await Task.sleep(for: .milliseconds(71))
        let status: Int? = if case .success(let s) = outcome { s } else { nil }
        let observation = ConnectionObservation(localAddress: IPAddress(string: "192.0.2.24"), localPort: 52144,
                                                remoteAddress: IPAddress(string: "127.0.0.1"), remotePort: 443,
                                                networkProtocol: "h2")
        return ProbeResult(url: request.url, startedAt: Date(), duration: status == nil ? 10 : 0.071, outcome: outcome,
                           httpStatus: status, bytesSent: status == nil ? 0 : 412, bytesReceived: status == nil ? 0 : 1_318,
                           observation: status == nil ? nil : observation)
    }

    func resetConnections() {}
}

@MainActor final class FakeKeepAwake: KeepAwakeControlling {
    var isActive = false
    func activate() throws { isActive = true }
    func deactivate() { isActive = false }
}

@MainActor final class FakeJiggler: JiggleControlling {
    let permitted: Bool
    var simulated = 168  // cycles for the screenshot
    var status: JigglerStatus
    var onAttempt: (@MainActor (JiggleAttempt) -> Void)?
    init(permitted: Bool) {
        self.permitted = permitted
        status = permitted ? .off : .needsPermission
    }
    func start(distance: Double, interval: TimeInterval) {
        status = permitted ? .running : .needsPermission
        if permitted { for _ in 0..<simulated { onAttempt?(.moved) } }
    }
    func stop() { status = permitted ? .off : .needsPermission }
}

/// Counters that grow by a steady, plausible amount per read.
final class FakeCounters: InterfaceCounterReading, @unchecked Sendable {
    private let lock = NSLock()
    private var reads: UInt64 = 0
    func read() -> [InterfaceCounterSample] {
        lock.withLock {
            reads += 1
            let up = InterfaceFlags([.up, .running, .broadcast])
            return [
                InterfaceCounterSample(name: "en0", index: 4, flags: up, bytesIn: 40_000_000 + reads * 4_130_000,
                                       bytesOut: 9_000_000 + reads * 600_000),
                InterfaceCounterSample(name: "utun3", index: 21, flags: [.up, .running, .pointToPoint],
                                       bytesIn: 1_000_000 + reads * 2_900_000, bytesOut: 300_000 + reads * 410_000),
                InterfaceCounterSample(name: "lo0", index: 1, flags: [.up, .running, .loopback],
                                       bytesIn: reads * 1000, bytesOut: reads * 1000),
            ]
        }
    }
}

/// A made-up list; nothing on this Mac is looked at.
@MainActor final class FakeProcesses: ProcessObserving {
    private var watched: (@MainActor () -> Void)?

    static func task(_ name: String, _ pid: Int32, minutes: Double, in app: String?, kind: SessionTask.Kind = .command) -> SessionTask {
        SessionTask(process: ProcessIdentity(pid: pid, startSeconds: Int(Date().timeIntervalSince1970 - 5_048 - minutes * 60), startMicroseconds: 0), name: name, kind: kind, context: app)
    }

    func candidates() -> [SessionTask] {
        [Self.task("ffmpeg", 4_102, minutes: 2, in: "Terminal"), Self.task("rsync", 3_980, minutes: 64, in: "Terminal"), Self.task("node", 3_301, minutes: 190, in: "iTerm2")]
            + ["DaVinci Resolve", "Finder", "Mail", "Safari", "Xcode"].enumerated().map { Self.task($1, Int32(500 + $0), minutes: 600, in: nil, kind: .app) }
    }
    func isRunning(_ process: ProcessIdentity) -> Bool { true }
    func group(of pid: Int32) -> [ProcessIdentity] { [] }
    func watch(_ process: ProcessIdentity, onExit: @escaping @MainActor () -> Void) { watched = onExit }
    func stopWatching() { watched = nil }
    func exit() { watched?() }
}

// MARK: - Scenarios

@MainActor
func makeController(prober: ProbeOutcome = .success(status: 204), permitted: Bool = true,
                    history: [SessionSummary] = [], offset: TimeInterval = 5_048,
                    configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
    makeController(prober: FakeProber(prober), jiggler: FakeJiggler(permitted: permitted), counters: FakeCounters(),
                   history: history, now: { Date().addingTimeInterval(-offset) }, configure: configure)
}

@MainActor
func makeController(prober: any HTTPProbing, jiggler: FakeJiggler, counters: any InterfaceCounterReading,
                    history: [SessionSummary] = [], now: @escaping @Sendable () -> Date,
                    configure: (inout AppSettings) -> Void = { _ in }) -> SessionController {
    let defaults = UserDefaults(suiteName: "design-snapshots.\(UUID().uuidString)")!
    let store = SettingsStore(defaults: defaults)
    var settings = AppSettings()
    settings.keepAwakeEnabled = true
    settings.probeEnabled = true
    settings.networkMonitorEnabled = true
    settings.jigglerEnabled = true
    settings.monitorInterval = 1
    settings.durationPreset = .h2
    configure(&settings)
    store.save(settings)
    let historyURL = FileManager.default.temporaryDirectory.appending(path: "design-snapshots-\(UUID().uuidString).json")
    let historyStore = HistoryStore(fileURL: historyURL)
    for entry in history.reversed() { historyStore.append(entry) }
    return SessionController(prober: prober, keepAwake: FakeKeepAwake(), jiggler: jiggler,
                             store: store, counters: counters, transferProber: prober,
                             history: historyStore, notifier: nil, processes: FakeProcesses(), now: now, uptime: { now().timeIntervalSinceReferenceDate })
}

@MainActor
func running(_ c: SessionController) async -> SessionController {
    c.start()
    try? await Task.sleep(for: .milliseconds(3_400))  // first check plus a few counter samples
    return c
}

/// Simulated history entries (decoded, as the app stores them).
func sampleHistory() -> [SessionSummary] {
    let day: TimeInterval = 86_400
    let base = Date(timeIntervalSinceReferenceDate: 819_500_000)
    let rows: [(TimeInterval, TimeInterval, String, Double?, UInt64?, Int, Int)] = [
        (0, 8_040, "manual", 1.0, 124_000_000, 134, 0),
        (-day, 2_700, "timerExpired", 0.986, 37_200_000, 44, 1),
        (-day * 2, 28_800, "scheduleEnded", 0.997, 612_000_000, 478, 2),
        (-day * 3, 900, "manual", nil, nil, 0, 0),
        (-day * 4, 14_400, "quit", 0.92, 251_000_000, 220, 19),
    ]
    return summaries(rows.map { (base.timeIntervalSinceReferenceDate + $0.0, $0.1, $0.2, $0.3, $0.4, $0.5, $0.6) })
}

func summaries(_ rows: [(TimeInterval, TimeInterval, String, Double?, UInt64?, Int, Int)]) -> [SessionSummary] {
    let json = rows.map { start, length, reason, availability, transfer, ok, failed in
        """
        {"id":"\(UUID().uuidString)","start":\(start),
         "end":\(start + length),"activeDuration":\(length),
         "origin":"\(reason == "scheduleEnded" ? "scheduled" : "manual")","endReason":"\(reason)",
         "modules":["Keep Awake","Connectivity","Network Monitor"],"checksSucceeded":\(ok),"checksFailed":\(failed),
         "checksCancelled":0,\(availability.map { "\"availability\":\($0)," } ?? "")
         \(ok > 0 ? "\"averageResponseTime\":0.071," : "")"appBytesSent":\(ok * 412),"appBytesReceived":\(ok * 1318),
         \(transfer.map { "\"systemBytesDownloaded\":\($0 * 87 / 100),\"systemBytesUploaded\":\($0 * 13 / 100)," } ?? "")
         "networkChanges":\(failed > 0 ? 1 : 0)}
        """
    }.joined(separator: ",")
    return (try? JSONDecoder().decode([SessionSummary].self, from: Data("[\(json)]".utf8))) ?? []
}

// MARK: - Marketing

/// Replays a whole session in seconds, so that times, checks and traffic agree with each other.
/// Every number is simulated; the views and the code that counts are the app's own.
@MainActor final class Replay {
    nonisolated static let length: TimeInterval = 84 * 60 + 8

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var behind: TimeInterval
        init(behind: TimeInterval = Replay.length) { self.behind = behind }
        /// Runs behind the real time and catches up, because the views compare with the real time.
        var now: Date { Date().addingTimeInterval(-lock.withLock { behind }) }
        var elapsed: TimeInterval { Replay.length - lock.withLock { behind } }
        func advance(_ seconds: TimeInterval) { lock.withLock { behind = max(0, behind - seconds) } }
    }

    final class Prober: HTTPProbing, @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private let lost: Set<Int>
        init(lost: Set<Int>) { self.lost = lost }
        func probe(_ request: ProbeRequest) async -> ProbeResult {
            let n = lock.withLock { count += 1; return count }
            let failed = lost.contains(n)
            let time = 0.041 + Double(n * 7919 % 53) / 1000
            let observation = ConnectionObservation(localAddress: IPAddress(string: "192.0.2.24"), localPort: 52144,
                                                    remoteAddress: IPAddress(string: "203.0.113.10"), remotePort: 443,
                                                    networkProtocol: "h2")
            return ProbeResult(url: request.url, startedAt: Date(), duration: failed ? 10 : time,
                               outcome: failed ? .timedOut : .success(status: 200), httpStatus: failed ? nil : 200,
                               bytesSent: failed ? 0 : 412, bytesReceived: failed ? 0 : 1_318, observation: failed ? nil : observation)
        }
        func resetConnections() {}
    }

    struct Counters: InterfaceCounterReading {
        let clock: Clock
        func read() -> [InterfaceCounterSample] {
            let t = clock.elapsed + Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 100_000)
            return [InterfaceCounterSample(name: "en0", index: 4, flags: [.up, .running, .broadcast],
                                           bytesIn: UInt64(t * 68_400), bytesOut: UInt64(t * 9_100))]
        }
    }

    /// 84 checks, one a minute. `lost` are the checks without an answer.
    static func session(lost: Set<Int>) async -> SessionController {
        let clock = Clock(), jiggler = FakeJiggler(permitted: true)
        jiggler.simulated = 0
        let c = makeController(prober: Prober(lost: lost), jiggler: jiggler, counters: Counters(clock: clock), now: { clock.now })
        c.start()
        for minute in 1...84 {
            clock.advance(60)
            for half in 0..<2 { jiggler.onAttempt?((minute * 2 + half) % 9 == 0 ? .userActive : .moved) }
            let before = c.statistics.completedCount
            c.settings.probeEnabled = false
            c.settings.probeEnabled = true
            for _ in 0..<200 where c.statistics.completedCount == before { try? await Task.sleep(for: .milliseconds(5)) }
        }
        clock.advance(8)
        try? await Task.sleep(for: .seconds(4.5))
        return c
    }

    /// Seven hours with an outage, a pause for sleep, a lost network and a silence without a known reason.
    static func overnight() async -> SessionController {
        let clock = Clock(behind: 7 * 3_600)
        let jiggler = FakeJiggler(permitted: true)
        jiggler.simulated = 0
        func path(_ status: String) -> PathSummary {
            PathSummary(status: status, interfaces: [])
        }
        let c = makeController(prober: Prober(lost: Set(60..<68).union([110]).union(200..<204)), jiggler: jiggler,
                               counters: Counters(clock: clock), now: { clock.now }) { $0.durationPreset = .unlimited }
        c.networkPathChanged(path("online"))
        c.start()
        func check() async {
            let before = c.statistics.completedCount
            c.settings.probeEnabled = false
            c.settings.probeEnabled = true
            for _ in 0..<400 where c.statistics.completedCount == before { try? await Task.sleep(for: .milliseconds(5)) }
        }
        for minute in 1..<420 {
            if minute == 150 { c.suspend(.systemSleep) }
            clock.advance(60)
            if minute == 240 {
                c.resume(.systemSleep)
                clock.advance(20)  // past the wait after waking
            }
            if (150..<240).contains(minute) || (300..<306).contains(minute) { continue }
            let checks = c.statistics.completedCount + 1
            if checks == 200 || checks == 204 { c.networkPathChanged(path(checks == 200 ? "offline" : "online")) }
            await check()
        }
        return c
    }

    static func history() -> [SessionSummary] {
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSinceReferenceDate, hour: TimeInterval = 3_600
        return summaries([
            (today - 24 * hour + 9.1 * hour, 7_260, "manual", 121.0 / 121, 486_000_000, 121, 0),
            (today - 72 * hour + 13.62 * hour, 2_700, "timerExpired", 44.0 / 45, 97_200_000, 44, 1),
            (today - 96 * hour + 9 * hour, 28_800, "scheduleEnded", 477.0 / 480, 1_912_000_000, 477, 3),
            (today - 96 * hour + 20.3 * hour, 5_400, "timerExpired", 90.0 / 90, 3_240_000_000, 90, 0),
            (today - 120 * hour + 9 * hour, 28_800, "scheduleEnded", 480.0 / 480, 2_051_000_000, 480, 0),
            (today - 144 * hour + 10.4 * hour, 900, "manual", nil, nil, 0, 0),
            (today - 144 * hour + 14.05 * hour, 10_980, "manual", 170.0 / 183, 742_000_000, 170, 13),
        ])
    }

    static func screens(_ dir: URL) async {
        let live = await session(lost: [37]), offline = await session(lost: [84])
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
            for (name, controller) in [("menu", live), ("menu-connection-lost", offline), ("menu-stopped", makeController())] {
                let menu = MenuFrame(content: MenuView(controller: controller))
                await render(menu, size: NSHostingView(rootView: menu).fittingSize, to: file(name), titled: false)
            }
            let size = CGSize(width: 740, height: 560)
            for pane in [StatisticsView.Pane.overview, .connectivity, .network] {
                await render(StatisticsView(controller: live, pane: pane), size: size, to: file("statistics-\(pane.rawValue)"))
            }
            let past = makeController(history: history())
            await render(HistoryView(controller: past, selection: past.history.first?.id), size: CGSize(width: 920, height: 480),
                         to: file("history"), title: "History")
        }
        live.stop()
        offline.stop()
    }
}

// MARK: - Rendering

/// Marketing screenshots must not disturb whoever uses the Mac: windows stay hidden behind the desktop picture.
/// Final pictures need REVIEW_FOCUS=1: macOS colours switches only in the app that has the focus.
let marketing = ProcessInfo.processInfo.environment["REVIEW_MODE"] == "marketing"
/// Draws the views into a bitmap instead of capturing the window: works with a locked screen, without window chrome.
let offscreen = ProcessInfo.processInfo.environment["REVIEW_OFFSCREEN"] == "1"
let quiet = offscreen || marketing && ProcessInfo.processInfo.environment["REVIEW_FOCUS"] != "1" || ProcessInfo.processInfo.environment["REVIEW_QUIET"] == "1"

/// Asks scripts/design-snapshots.sh to capture a window: writes its number to
/// `<name>.request` and waits until the script has removed the file. The
/// window server's own rendering is captured, so materials, switches and
/// toolbars look exactly as on screen.
@MainActor
func capture(_ window: NSWindow, to url: URL) async {
    if offscreen, let view = window.contentView {
        try? await Task.sleep(for: .milliseconds(700))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        window.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        return
    }
    // Inactive windows draw grey controls, so take focus back if it was lost.
    for _ in 0..<10 where !quiet && !(NSApp.isActive && window.isKeyWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(100))
    }
    try? await Task.sleep(for: .milliseconds(400))
    if !quiet, !(NSApp.isActive && window.isKeyWindow) { ReviewModel.shared.inactive.append(url.lastPathComponent) }
    let request = url.deletingPathExtension().appendingPathExtension("request")
    try? "\(window.windowNumber)".write(to: request, atomically: true, encoding: .utf8)
    for _ in 0..<100 where FileManager.default.fileExists(atPath: request.path) {
        try? await Task.sleep(for: .milliseconds(100))
    }
}

@MainActor
func makeWindow(_ view: some View, size: CGSize, titled: Bool, title: String) -> NSWindow {
    let controller = NSHostingController(rootView: view)
    controller.sceneBridgingOptions = [.toolbars, .title]
    let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
    let window = SnapshotWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.title = title
    window.setContentSize(size)
    if !titled {
        window.isOpaque = false
        window.backgroundColor = .clear
    }
    if quiet {
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)  // behind the desktop picture
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.center()
        window.orderFrontRegardless()
    } else {
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
    return window
}

@MainActor
func render(_ view: some View, size: CGSize, to url: URL, titled: Bool = true, title: String = "") async {
    let window = makeWindow(view, size: size, titled: titled, title: title)
    await capture(window, to: url)
    window.orderOut(nil)
    window.contentViewController = nil
}

/// Can become key even when borderless, so controls render in their active state.
final class SnapshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    // Off screen, a window may be taller than the display.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        offscreen ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
    // Hidden windows would show frozen values.
    override var occlusionState: NSWindow.OcclusionState { quiet ? .visible : super.occlusionState }
}

/// The menu in a popover shape (the real one adds the system menu material).
struct MenuFrame<Content: View>: View {
    let content: Content
    var body: some View {
        content
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator))
    }
}

/// Interruptions and monitoring gaps only (0.4.3).
@MainActor
func interruptionScreens(_ dir: URL) async {
    let night = await Replay.overnight()
    let failing = await running(makeController(prober: .timedOut))
    let ended = await Replay.overnight()
    ended.stop()
    let old = makeController(history: sampleHistory())
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        let size = CGSize(width: 740, height: 560), tall = CGSize(width: 740, height: 1_300)
        await render(StatisticsView(controller: night, pane: .overview), size: size, to: file("21-overnight-overview"))
        await render(StatisticsView(controller: night, pane: .connectivity), size: tall, to: file("22-overnight-connectivity"))
        await render(HistoryView(controller: ended, selection: ended.history.first?.id), size: CGSize(width: 920, height: 1_500),
                     to: file("23-overnight-history"), title: "History")
        await render(StatisticsView(controller: failing, pane: .connectivity), size: tall, to: file("24-first-check-failed"))
        await render(HistoryView(controller: old, selection: old.history.last?.id), size: CGSize(width: 920, height: 900),
                     to: file("25-history-older-session"), title: "History")
    }
    for c in [night, failing] { c.stop() }
}

/// A simulated night: an upload until a drop at 3 am, sleep, a silence and an HTTP error.
func sampleNight() -> SessionTimeline {
    let evening = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-3 * 3_600 + 1_200)
    func at(_ minute: Double) -> Moment { Moment(date: evening + minute * 60, uptime: minute * 60) }
    var r = TimelineRecorder(at: at(0), state: .running, hasNetwork: true)
    r.checksEnabled(every: 60)
    for n in 1...560 {
        let m = Double(n)
        if n == 420 { r.set(.asleep, at: at(m)) }
        if n == 480 { r.set(.running, at: at(m)) }
        if (420..<480).contains(n) || (500..<512).contains(n) { continue }  // asleep; nothing seen
        if n == 340 { r.set(hasNetwork: false, at: at(m)); r.event(.networkLost, at: at(m)) }
        if n == 352 { r.set(hasNetwork: true, at: at(m)); r.event(.networkBack, detail: "Wi-Fi", at: at(m)) }
        if n == 345 { r.event(.uploadLow, at: at(340)) }
        if n == 200 || n == 341 { r.event(.endpointLost, at: at(m)) }
        if n == 208 || n == 353 { r.event(.endpointBack, at: at(m)) }
        let offline = (340..<352).contains(n), wave = Double(n * 7919 % 97) / 97
        let up = offline ? 0 : n < 340 ? 3_100_000 + wave * 900_000 : 9_000 + wave * 8_000
        let down = offline ? 0 : (60..<95).contains(n) ? 6_000_000 + wave * 3_000_000 : 40_000 + wave * 90_000
        r.traffic(TrafficSample(bytesIn: UInt64(down * 60), bytesOut: UInt64(up * 60), duration: 60), every: 60, at: at(m))
        let lost = offline || (200..<208).contains(n), error = (380..<386).contains(n)
        r.check(reachable: !lost, succeeded: !lost && !error, at: at(m))
    }
    return r.snapshot(at: at(560))
}

/// The menu with session presets (0.5.0).
@MainActor
func presetScreens(_ dir: URL) async {
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        for (name, preset) in [("33-menu-preset-overnight", SessionPreset.overnight), ("34-menu-preset-upload", .largeUpload)] {
            let menu = MenuFrame(content: MenuView(controller: makeController { $0.durationPreset = .unlimited; $0.apply(preset) }))
            await render(menu, size: NSHostingView(rootView: menu).fittingSize,
                         to: dir.appending(path: "\(name)-\(dark ? "dark" : "light").png"), titled: false)
        }
    }
}

/// The upload of the same night, through the app's own Transfer Watch.
func sampleWatch(_ night: SessionTimeline) -> TransferWatchLog? {
    var settings = AppSettings()
    settings.transferWatchUpload = true
    var watch = TransferWatch(settings)
    for minute in 1..<420 {
        let moment = Moment(date: night.start + Double(minute) * 60, uptime: Double(minute) * 60)
        _ = watch?.ingest(TrafficSample(bytesIn: 0, bytesOut: minute < 340 ? 200_000_000 : 500_000, duration: 60), at: moment)
    }
    var log = watch?.summary
    log?.periods[0].noNetwork = true
    return log
}

/// The session timeline (0.5.0): a night in History, a short session in Statistics.
@MainActor
func timelineScreens(_ dir: URL) async {
    var past = sampleHistory()
    let night = sampleNight()
    past[0].timeline = night
    past[0].start = night.start
    past[0].end = night.start + night.length
    past[0].activeDuration = night.length - 3_600
    // The same night in the figures as in the picture.
    let sum = night.buckets.reduce(into: (ok: 0, failed: 0, down: UInt64(0), up: UInt64(0))) {
        $0.ok += Int($1.succeeded); $0.failed += Int($1.unanswered + $1.httpErrors)
        $0.down += UInt64($1.bytesIn); $0.up += UInt64($1.bytesOut)
    }
    (past[0].checksSucceeded, past[0].checksFailed) = (sum.ok, sum.failed)
    past[0].availability = Double(sum.ok) / Double(sum.ok + sum.failed)
    (past[0].systemBytesDownloaded, past[0].systemBytesUploaded) = (sum.down, sum.up)
    past[1].isIncomplete = true
    past[0].transferWatch = sampleWatch(night)
    let watching = await running(makeController { $0.transferWatchUpload = true; $0.transferWatchDownload = true })
    let old = makeController(history: past), live = await running(makeController())
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        await render(HistoryView(controller: old, selection: past[0].id), size: CGSize(width: 1_100, height: 700),
                     to: file("26-timeline-night"), title: "History")
        await render(HistoryView(controller: old, selection: past[0].id), size: CGSize(width: 1_100, height: 1_150),
                     to: file("27-timeline-events"), title: "History")
        await render(HistoryView(controller: old, selection: past[1].id), size: CGSize(width: 920, height: 480),
                     to: file("28-history-incomplete"), title: "History")
        await render(StatisticsView(controller: live), size: CGSize(width: 740, height: 700), to: file("29-timeline-live"))
        await render(HistoryView(controller: old, selection: past[0].id), size: CGSize(width: 920, height: 1_500),
                     to: file("30-transfer-watch-history"), title: "History")
        await render(SettingsView(controller: makeController { $0.transferWatchUpload = true }, tab: .network),
                     size: CGSize(width: 540, height: 860), to: file("31-transfer-watch-settings"), title: "Settings")
        let menu = MenuFrame(content: MenuView(controller: watching))
        await render(menu, size: NSHostingView(rootView: menu).fittingSize, to: file("32-transfer-watch-menu"), titled: false)
    }
    live.stop()
    watching.stop()
}

/// The night of `sampleNight`, with figures that agree with the picture.
func sampleNightSummary() -> SessionSummary {
    let night = sampleNight()
    var s = sampleHistory()[0]
    let sum = night.buckets.reduce(into: (ok: 0, failed: 0, down: UInt64(0), up: UInt64(0))) {
        $0.ok += Int($1.succeeded); $0.failed += Int($1.unanswered + $1.httpErrors)
        $0.down += UInt64($1.bytesIn); $0.up += UInt64($1.bytesOut)
    }
    s.timeline = night
    (s.start, s.end, s.activeDuration) = (night.start, night.start + night.length, night.length - 3_600)
    (s.checksSucceeded, s.checksFailed) = (sum.ok, sum.failed)
    s.availability = Double(sum.ok) / Double(sum.ok + sum.failed)
    (s.systemBytesDownloaded, s.systemBytesUploaded) = (sum.down, sum.up)
    s.transferWatch = sampleWatch(night)
    s.name = "Overnight upload"
    func at(_ minute: Double) -> Moment { Moment(date: night.start + minute * 60 + 1, uptime: minute * 60 + 1) }
    var log = ConnectivityTimeline()
    log.checksRunning(every: 60, at: at(0))
    for n in 1...560 {
        let m = Double(n)
        if n == 420 { log.checksPaused(.systemSleep, at: at(m)) }
        if n == 480 { log.checksRunning(every: 60, at: at(m)) }
        if (420..<480).contains(n) || (500..<512).contains(n) { continue }
        let offline = (340..<352).contains(n), lost = offline || (200..<208).contains(n)
        log.record(reachable: !lost, hasNetwork: !offline, failure: lost ? (offline ? .notConnected : .timedOut) : nil, duration: 1, at: at(m))
    }
    s.connectivityLog = log.log(at: at(560))
    return s
}

/// Every state of Transfer Watch, reached through its own rules: minutes of upload above and below 50 KB/s.
struct TransferWatchStates: View {
    static func watch(_ minutes: [(Int, busy: Bool)]) -> (TransferWatch, Date) {
        var settings = AppSettings(), clock = 0.0
        settings.transferWatchUpload = true
        var watch = TransferWatch(settings)!
        let start = Calendar.current.startOfDay(for: .now) + 3_600
        for (count, busy) in minutes {
            for _ in 0..<(count * 6) {
                clock += 10
                _ = watch.ingest(TrafficSample(bytesIn: 0, bytesOut: busy ? 9_000_000 : 20_000, duration: 10), at: Moment(date: start + clock, uptime: clock))
            }
        }
        return (watch, start + clock)
    }

    var body: some View {
        let cases: [(String, [(Int, busy: Bool)], Bool)] = [
            ("Nothing yet", [(1, false)], true), ("Uploading", [(10, true)], true), ("Just dropped", [(10, true), (3, false)], true),
            ("Low", [(10, true), (9, false)], true), ("Resumed", [(10, true), (9, false), (5, true)], true), ("Paused, or Network Monitor off", [(10, true)], false),
            ("Session over, never uploaded", [(20, false)], false), ("Session over, steady", [(20, true)], false),
            ("Session over, low at the end", [(10, true), (22, false)], false), ("Session over, resumed", [(10, true), (9, false), (5, true)], false),
            ("Session over, low twice", [(10, true), (9, false), (5, true), (12, false)], false),
        ]
        VStack(alignment: .leading, spacing: 14) {
            ForEach(cases, id: \.0) { name, minutes, monitoring in
                let (watch, end) = Self.watch(minutes)
                HStack(alignment: .firstTextBaseline) {
                    Text(name).foregroundStyle(.secondary).frame(width: 200, alignment: .leading)
                    TransferWatchState(watch: watch, direction: .upload, sessionEnd: name.hasPrefix("Session over") ? end : nil, isMonitoring: monitoring)
                }
            }
        }
        .font(.system(size: 13)).padding(24).frame(width: 760, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The report, the menu around it and History (0.6.0). REVIEW_HISTORY is a copy of a real
/// history file: those pictures are named "real", everything else is simulated.
@MainActor
func reportScreens(_ dir: URL) async {
    let real = ProcessInfo.processInfo.environment["REVIEW_HISTORY"].map { HistoryStore(fileURL: URL(fileURLWithPath: $0)).load() } ?? []
    var past = sampleHistory()
    past[0] = sampleNightSummary()
    past[1].isIncomplete = true
    (past[2].name, past[4].name) = ("Backup to NAS", "AI coding session")
    let watching = await running(makeController { $0.apply(.largeUpload); $0.sessionName = "Upload to Dropbox"; $0.durationPreset = .unlimited })
    let failing = await running(makeController(prober: .timedOut))
    let paused = await running(makeController())
    paused.suspend(.systemSleep)
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(dark ? "dark" : "light").png") }
        func menu(_ c: SessionController, _ name: String) async {
            let menu = MenuFrame(content: MenuView(controller: c))
            await render(menu, size: NSHostingView(rootView: menu).fittingSize, to: file(name), titled: false)
        }
        for (label, history) in [("simulated", past), ("real", real)] where !history.isEmpty {
            let c = makeController(history: history) { $0.apply(.overnight); $0.durationPreset = .unlimited }
            await render(StatisticsView(controller: c), size: CGSize(width: 820, height: 1_320), to: file("40-report-\(label)"), title: "Session Report")
            await render(HistoryView(controller: c, selection: history[0].id), size: CGSize(width: 1_180, height: 680), to: file("41-history-\(label)"), title: "History")
            await render(HistoryView(controller: c, selection: history[0].id), size: CGSize(width: 1_100, height: 2_100), to: file("42-events-\(label)"), title: "History")
            await menu(c, "43-menu-last-session-\(label)")
        }
        await render(TransferWatchStates(), size: NSHostingView(rootView: TransferWatchStates()).fittingSize, to: file("54-transfer-watch-states-simulated"), titled: false)
        await menu(makeController(), "44-menu-first-start-simulated")
        await menu(watching, "45-menu-watching-simulated")
        await menu(failing, "46-menu-unreachable-simulated")
        await menu(paused, "47-menu-paused-simulated")
        await menu(makeController(permitted: false), "48-menu-permission-simulated")
        await render(StatisticsView(controller: watching), size: CGSize(width: 820, height: 680), to: file("49-report-live-simulated"), title: "Session Report")
        await render(StatisticsView(controller: watching, pane: .network), size: CGSize(width: 820, height: 1_000), to: file("50-network-simulated"), title: "Session Report")
        await render(StatisticsView(controller: makeController()), size: CGSize(width: 820, height: 500), to: file("51-report-empty"), title: "Session Report")
        await render(HistoryView(controller: makeController()), size: CGSize(width: 1_100, height: 500), to: file("52-history-empty"), title: "History")
        await render(StatisticsView(controller: makeController(history: past)), size: CGSize(width: 600, height: 1_500), to: file("53-report-narrow-simulated"), title: "Session Report")
    }
    for c in [watching, failing, paused] { c.stop() }
}

@MainActor
func screens(_ dir: URL) async {
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        func file(_ name: String) -> URL { dir.appending(path: "\(name)-\(mode).png") }
        func fitted(_ view: some View, _ name: String) async {
            await render(view, size: NSHostingView(rootView: view).fittingSize, to: file(name), titled: false)
        }
        func menu(_ c: SessionController, _ name: String) async { await fitted(MenuFrame(content: MenuView(controller: c)), name) }

        await menu(makeController(), "01-menu-stopped")
        let live = await running(makeController())
        await menu(live, "02-menu-running")
        await menu(makeController(permitted: false), "03-menu-permission-missing")
        let failing = await running(makeController(prober: .timedOut))
        await menu(failing, "04-menu-connection-failure")
        let paused = await running(makeController())
        paused.suspend(.systemSleep)
        await menu(paused, "05-menu-paused")

        let size = CGSize(width: 740, height: 560)
        for (index, pane) in StatisticsView.Pane.allCases.enumerated() {
            await render(StatisticsView(controller: live, pane: pane), size: size,
                         to: file(String(format: "%02d-statistics-%@", 6 + index, pane.rawValue)))
        }
        await render(StatisticsView(controller: makeController()), size: size, to: file("10-statistics-empty"))

        // The real Settings scene, so the toolbar tabs are the ones users get.
        let model = ReviewModel.shared
        model.controller = makeController()
        for (index, tab) in SettingsView.Tab.allCases.enumerated() {
            model.tab = tab
            await captureSettings(to: file(String(format: "%02d-settings-%@", 11 + index, tab.rawValue)))
        }
        model.controller = live
        model.tab = .connectivity
        await captureSettings(to: file("17-settings-locked-during-session"))

        let historySize = CGSize(width: 1_180, height: 680)
        let withHistory = makeController(history: sampleHistory())
        await render(HistoryView(controller: withHistory, selection: withHistory.history.first?.id), size: historySize,
                     to: file("18-history-populated"), title: "History")
        await render(HistoryView(controller: makeController()), size: historySize, to: file("19-history-empty"), title: "History")
        await fitted(MenuFrame(content: WelcomeView(controller: makeController { $0 = AppSettings() }) {}), "20-welcome")
        await fitted(MenuFrame(content: WelcomeView(controller: makeController { $0 = AppSettings() }, hasStarted: true) {}), "21-welcome-running")
        for c in [live, failing, paused] { c.stop() }
    }
}

@MainActor
func captureSettings(to url: URL) async {
    // The standard Settings… item (Command-comma) of the app menu.
    if let menu = NSApp.mainMenu?.items.first?.submenu,
       let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) { menu.performActionForItem(at: index) }
    NSApp.activate()
    try? await Task.sleep(for: .milliseconds(500))
    guard let window = NSApp.windows.first(where: { $0.isVisible && ($0.identifier?.rawValue ?? "").contains("Settings") }) else {
        return print("Settings window not found: \(NSApp.windows.map { $0.identifier?.rawValue ?? "-" })")
    }
    window.makeKeyAndOrderFront(nil)
    await capture(window, to: url)
    window.orderOut(nil)
}

/// CPU use of the Statistics window while visible and after it is ordered out.
@MainActor
func performance(_ dir: URL) async {
    func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
    func percent(_ seconds: Double) async -> String {
        try? await Task.sleep(for: .seconds(3))
        let start = cpu()
        try? await Task.sleep(for: .seconds(seconds))
        return String(format: "%.2f %%", (cpu() - start) / seconds * 100)
    }
    let c = makeController()
    c.start()
    var lines = ""
    func measure(_ name: String, _ window: NSWindow) async {
        let open = await percent(8)
        window.orderOut(nil)
        lines += "\(name) visible: \(open), hidden: \(await percent(8))\n"
    }
    await measure("Report of a running session", makeWindow(StatisticsView(controller: c), size: CGSize(width: 860, height: 740), titled: true, title: ""))
    await measure("Menu of a running session", makeWindow(MenuView(controller: c), size: CGSize(width: 360, height: 640), titled: false, title: ""))
    c.stop()
    try? lines.write(to: dir.appending(path: "performance.txt"), atomically: true, encoding: .utf8)
}

// MARK: - Assets

@MainActor
func png(size: Int, to url: URL, draw: (CGContext, CGFloat) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let ctx = context.cgContext
    ctx.translateBy(x: 0, y: CGFloat(size))  // y-down, like the brand geometry
    ctx.scaleBy(x: 1, y: -1)
    draw(ctx, CGFloat(size))
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
}

func svgPath(_ path: CGPath) -> String {
    var d = ""
    func f(_ p: CGPoint) -> String { String(format: "%.2f %.2f", p.x, p.y) }
    path.applyWithBlock { element in
        let e = element.pointee
        switch e.type {
        case .moveToPoint: d += "M\(f(e.points[0]))"
        case .addLineToPoint: d += "L\(f(e.points[0]))"
        case .addQuadCurveToPoint: d += "Q\(f(e.points[0])) \(f(e.points[1]))"
        case .addCurveToPoint: d += "C\(f(e.points[0])) \(f(e.points[1])) \(f(e.points[2]))"
        case .closeSubpath: d += "Z"
        @unknown default: break
        }
    }
    return d
}

// MARK: - Installer background

/// The background of the installer window, drawn in window points (y down).
/// Icon positions must match scripts/dmg-layout.py.
@MainActor func dmgBackground(_ dir: URL) throws {
    let window = CGSize(width: 640, height: 400), icons = (app: CGPoint(x: 170, y: 176), folder: CGPoint(x: 470, y: 176))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for scale in [1, 2] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(window.width) * scale, pixelsHigh: Int(window.height) * scale,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = window
        NSGraphicsContext.saveGraphicsState()
        let bitmap = NSGraphicsContext(bitmapImageRep: rep)!
        let ctx = bitmap.cgContext
        ctx.translateBy(x: 0, y: window.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        // Warm paper, the website's day background.
        ctx.setFillColor(NSColor(hex: 0xFAF8ED).cgColor)
        ctx.fill(CGRect(origin: .zero, size: window))

        // The brand arcs, large and barely visible, around the Applications folder.
        ctx.addPath(BrandMark.arcs(in: CGRect(x: 311, y: 26, width: 300, height: 300)))
        ctx.setFillColor(NSColor(hex: 0xE0EEE3).withAlphaComponent(0.55).cgColor)
        ctx.fillPath()

        // From the app to the folder: a thin line that ends in an arrow.
        let from = icons.app.x + 92, to = icons.folder.x - 92, y = icons.app.y
        ctx.setStrokeColor(NSColor(hex: 0x087F72).cgColor)
        ctx.setLineWidth(2.5)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: CGPoint(x: from, y: y))
        ctx.addLine(to: CGPoint(x: to, y: y))
        ctx.move(to: CGPoint(x: to - 11, y: y - 11))
        ctx.addLine(to: CGPoint(x: to, y: y))
        ctx.addLine(to: CGPoint(x: to - 11, y: y + 11))
        ctx.strokePath()

        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        for (text, size, weight, color, top) in [("Drag the app to Applications", 17.0, NSFont.Weight.semibold, 0x102825, 306.0),
                                                 ("Updating? Quit the running app first.", 12.0, .regular, 0x38534A, 334.0)] {
            NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(hex: UInt32(color)), .paragraphStyle: centred
            ]).draw(in: CGRect(x: 0, y: top, width: window.width, height: 26))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: dir.appending(path: scale == 1 ? "background.png" : "background@2x.png"))
    }
    print("wrote \(dir.path)")
}

@MainActor
func assets(_ dir: URL) throws {
    let fm = FileManager.default
    let iconset = fm.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
    try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            png(size: base * scale, to: iconset.appending(path: name)) { AppIcon.draw(in: $0, size: $1) }
        }
    }
    let icns = dir.appending(path: "AppIcon.icns")
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
    try task.run()
    task.waitUntilExit()
    print("wrote \(icns.path) (iconutil exit \(task.terminationStatus))")

    let brand = dir.appending(path: "Brand")
    try fm.createDirectory(at: brand, withIntermediateDirectories: true)
    png(size: 1024, to: brand.appending(path: "app-icon-1024.png")) { AppIcon.draw(in: $0, size: $1) }

    // Standalone mark: graphite arcs (light backgrounds) and soft white arcs (dark backgrounds).
    for (name, arc) in [("mark-on-light", 0x17191B), ("mark-on-dark", 0xF4F5F3)] {
        png(size: 1024, to: brand.appending(path: "\(name).png")) { ctx, size in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            ctx.addPath(BrandMark.arcs(in: rect))
            ctx.setFillColor(NSColor(hex: UInt32(arc)).cgColor)
            ctx.fillPath()
            ctx.addPath(BrandMark.indicator(.running, in: rect))
            ctx.setFillColor(NSColor(hex: name == "mark-on-light" ? 0x087F72 : 0x39C9AB).cgColor)
            ctx.fillPath()
        }
        let rect = CGRect(x: 0, y: 0, width: 512, height: 512)
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" role="img" aria-label="Awake &amp; Online">
          <path fill="#\(String(format: "%06X", arc))" d="\(svgPath(BrandMark.arcs(in: rect)))"/>
          <path fill="#\(name == "mark-on-light" ? "087F72" : "39C9AB")" d="\(svgPath(BrandMark.indicator(.running, in: rect)))"/>
        </svg>

        """
        try svg.write(to: brand.appending(path: "\(name).svg"), atomically: true, encoding: .utf8)
    }

    // Menu bar templates at 2x for review (the app draws them as vectors at run time).
    for variant in [("running", BrandMark.Variant.running), ("stopped", .stopped), ("paused", .paused), ("problem", .problem)] {
        png(size: 36, to: brand.appending(path: "menubar-\(variant.0)@2x.png")) { ctx, size in
            let rect = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: 1, dy: 1)
            ctx.addPath(BrandMark.arcs(in: rect))
            ctx.addPath(BrandMark.indicator(variant.1, in: rect))
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
        }
    }

    print("wrote brand assets to \(brand.path)")
}

// MARK: - Main

// The script passes mode and directory in the environment: AppKit treats
// command-line arguments as files to open and then shows no window.
let environment = ProcessInfo.processInfo.environment
if environment["REVIEW_MODE"] != nil {  // US English, whatever this Mac is set to
    UserDefaults.standard.setVolatileDomain(["AppleLocale": "en_US", "AppleLanguages": ["en-US"]], forName: UserDefaults.argumentDomain)
}
let arguments = if let mode = environment["REVIEW_MODE"], let directory = environment["REVIEW_OUTPUT"] {
    [CommandLine.arguments[0], mode, directory]
} else { CommandLine.arguments }
guard arguments.count >= 3, ["assets", "dmg", "screens", "interruptions", "timeline", "presets", "report", "redesign", "rules", "tasks", "first", "demo", "marketing", "performance"].contains(arguments[1]) else {
    print("usage: DesignSnapshots assets|dmg|screens|interruptions|marketing|performance <output directory>")
    exit(2)
}
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

@MainActor @Observable
final class ReviewModel {
    static let shared = ReviewModel()
    var controller = makeController()
    var tab = SettingsView.Tab.general
    /// Screenshots taken without focus, listed in `inactive.txt`.
    @ObservationIgnored var inactive: [String] = []
}

/// Runs the review independently of any window's lifetime.
final class ReviewDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            switch arguments[1] {
            case "performance": await performance(output)
            case "interruptions": await interruptionScreens(output)
            case "presets": await presetScreens(output)
            case "timeline": await timelineScreens(output)
            case "report": await reportScreens(output)
            case "redesign": await redesignScreens(output)
            case "rules": await rulesScreens(output)
            case "tasks": await taskScreens(output)
            case "first": await firstScreens(output)
            case "demo": await demoFrames(output)
            case "marketing": await Replay.screens(output)
            default: await screens(output)
            }
            if !ReviewModel.shared.inactive.isEmpty {
                try? ReviewModel.shared.inactive.joined(separator: "\n").write(to: output.appending(path: "inactive.txt"), atomically: true, encoding: .utf8)
            }
            exit(0)
        }
    }
}

/// Provides the real Settings scene.
struct ReviewApp: App {
    @NSApplicationDelegateAdaptor(ReviewDelegate.self) private var delegate

    var body: some Scene {
        Settings {
            SettingsView(controller: ReviewModel.shared.controller, tab: ReviewModel.shared.tab)
                .id(ReviewModel.shared.tab)
        }
    }
}

if arguments[1] == "assets" {
    do { try assets(output) } catch { print("error: \(error)"); exit(1) }
} else if arguments[1] == "dmg" {
    do { try dmgBackground(output) } catch { print("error: \(error)"); exit(1) }
} else {
    ReviewApp.main()
}
