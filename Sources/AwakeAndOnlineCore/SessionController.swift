import Foundation
import NetworkAwareness
import Observation

public enum SessionState: Equatable, Sendable {
    case stopped, running, suspended
}

public enum SuspendReason: String, Sendable {
    case systemSleep = "system sleep"
    case sessionInactive = "user session inactive"
}

/// Owns the session lifecycle. Start/Stop are idempotent; every feature is
/// switched on or off only through `applyComponents()`, so there is exactly
/// one timer/loop per feature and nothing outlives a stopped session.
/// Statistics are event-driven (no polling), kept after Stop and reset on Start.
@MainActor
@Observable
public final class SessionController {
    public private(set) var state: SessionState = .stopped
    public private(set) var startedAt: Date?
    public private(set) var statistics = SessionStatistics()
    @ObservationIgnored private var isDisplayOn = true
    public private(set) var isProbing = false
    public private(set) var lastError: String?
    public private(set) var suspendReasons: Set<SuspendReason> = []
    /// Passive interface counters; separate from the HTTP statistics.
    public private(set) var network = NetworkMonitorStatistics()
    public private(set) var isMonitoring = false
    /// Manual Transfer Test; independent of the session, kept until the next test.
    public private(set) var transferTest = TransferTestStatistics()
    /// Wall-clock end of a timed session (nil = until stopped / scheduled).
    public private(set) var endsAt: Date?
    public private(set) var origin: SessionOrigin = .manual
    private var recorder: TimelineRecorder?
    /// nil when no direction is watched in this session.
    public private(set) var transferWatch: TransferWatch?
    /// Name of the running session, or of the last one.
    public private(set) var sessionName: String?
    @ObservationIgnored private var sessionPreset: SessionPreset = .custom
    /// The last session that ended since launch, also when the history can't be written.
    private var lastSummary: SessionSummary?
    /// When a low-activity notification was last sent, by direction.
    @ObservationIgnored private var lowNotices: [TransferDirection: TimeInterval] = [:]
    /// Traffic around the threshold must not cause a notification every few minutes.
    static let noticeSpacing: TimeInterval = 30 * 60
    /// The network the timeline last knew about; changes during a pause are not events.
    @ObservationIgnored private var recordedPath: PathSummary?
    /// Kind of power assertion actually held right now (nil = none).
    public private(set) var keepAwakeHeld: KeepAwakeHold?
    /// Completed sessions, newest first (at most `HistoryStore.maximumEntries`).
    public private(set) var history: [SessionSummary] = []

    public enum KeepAwakeHold: Equatable, Sendable { case systemSleep, systemAndDisplaySleep }

    public var connectivity: ConnectivityStatus {
        guard state != .stopped, settings.probeEnabled else { return .off }
        if isProbing && statistics.lastReachable == nil { return .checking }
        guard let reachable = statistics.lastReachable else { return isProbing ? .checking : .waiting }
        return reachable ? .reachable : .unreachable
    }

    /// Toggles take effect immediately; other settings apply on the next Start.
    public var settings: AppSettings {
        didSet {
            store.save(settings)
            noteModuleChanges(from: oldValue)
            if settings != oldValue { lastError = nil }  // may be fixed; re-reported below if not
            if settings.notificationsEnabled && !oldValue.notificationsEnabled { notifier?.requestAuthorization() }
            applyComponents()
            updateMinutesLeft()
            if settings.endsWhenTaskExits { endIfTaskIsDone() }
            if settings.schedule != oldValue.schedule { evaluateSchedule() }
        }
    }

    @ObservationIgnored private let prober: any HTTPProbing
    @ObservationIgnored private let keepAwake: any KeepAwakeControlling
    @ObservationIgnored public let jiggler: any JiggleControlling
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let now: @MainActor () -> Date
    /// Seconds on a clock that also runs during sleep and ignores clock changes.
    @ObservationIgnored private let uptime: @MainActor () -> TimeInterval
    @ObservationIgnored private var probeLoop: Task<Void, Never>?
    /// The most recently cancelled loop; a new loop waits for it to finish so
    /// a cancelled request still winding down never overlaps a new one.
    @ObservationIgnored private var finishingLoop: Task<Void, Never>?
    /// Incremented whenever a probe loop starts or stops; results carrying an
    /// older token are from a previous loop and are not recorded as results.
    @ObservationIgnored private var probeToken = 0
    /// Incremented on every Start; late results from older sessions are ignored entirely.
    @ObservationIgnored private var sessionID = 0
    @ObservationIgnored private var lastPath: PathSummary?
    @ObservationIgnored private let counters: any InterfaceCounterReading
    @ObservationIgnored private var monitorLoop: Task<Void, Never>?
    /// The wait between two samples; tests replace it to let hours pass quickly.
    @ObservationIgnored var monitorPause: @MainActor (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    @ObservationIgnored private let transferProber: any HTTPProbing
    @ObservationIgnored private var transferLoop: Task<Void, Never>?
    @ObservationIgnored private var transferToken = 0
    /// Incremented on every Transfer Test start; late results of older tests are ignored.
    @ObservationIgnored private var transferRun = 0
    /// Minimum time between Transfer Test request starts (bounds request rate).
    @ObservationIgnored var transferSpacing: Duration = .milliseconds(500)
    /// Delay before re-checking the endpoint after a network change (debounces bursts).
    @ObservationIgnored var networkRecheckDelay: TimeInterval = 2
    /// Longest wait for a network after waking. Wi-Fi typically drops about 2 s after a
    /// wake and is back 7–10 s after it; a check in between is a false failure.
    @ObservationIgnored var wakeGrace: TimeInterval = 15
    @ObservationIgnored private var wokeAt: TimeInterval?
    @ObservationIgnored public var calendar = Calendar.current
    @ObservationIgnored private let historyStore: HistoryStore?
    @ObservationIgnored private let checkpoints: CheckpointStore?
    /// Once a minute while running: notes in the timeline that the app is alive, and saves the checkpoint.
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    /// Time between two saved states of a running session. It bounds what a crash can lose.
    @ObservationIgnored var checkpointInterval: TimeInterval = 60
    /// Identifies the session in its checkpoints and in the history.
    @ObservationIgnored private var summaryID = UUID()
    @ObservationIgnored private let notifier: (any Notifying)?
    @ObservationIgnored private var alerts = ConnectivityAlerts()
    @ObservationIgnored private var modulesUsed: Set<String> = []
    @ObservationIgnored private var automaticEnd: AutomaticEnd?
    /// The app or command that the running session follows, or that the next one will. Never stored:
    /// after a restart nothing is followed until the user chooses again.
    public private(set) var task: SessionTask?
    public private(set) var taskLog: TaskLog?
    @ObservationIgnored let processes: any ProcessObserving
    /// Processes that the followed one left behind in its group.
    @ObservationIgnored private var othersWatched: Set<ProcessIdentity> = []
    /// The task and what it left behind have ended.
    @ObservationIgnored private var taskIsDone = false
    /// How long the end waits for the exit status from `awake-and-online run`.
    @ObservationIgnored var exitStatusGrace: TimeInterval = 2
    @ObservationIgnored private var graceTask: Task<Void, Never>?
    /// Whole minutes a timed session has left, for the menu bar; nil while that isn't shown there.
    /// Follows the heartbeat, so it needs no timer of its own.
    public private(set) var minutesLeft: Int?
    /// Battery and power adapter as macOS last reported them; nil when it doesn't say.
    public private(set) var power: PowerStatus?
    @ObservationIgnored private var powerRecorder = PowerRecorder()
    /// The latest check that got a response, since Start or the last pause.
    @ObservationIgnored private var lastAnswer: Moment?
    /// When a notification about activity that stayed low after a recovery was sent.
    @ObservationIgnored private var recoveryNotices: [TransferDirection: TimeInterval] = [:]
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?

    public init(prober: any HTTPProbing, keepAwake: any KeepAwakeControlling,
                jiggler: any JiggleControlling, store: SettingsStore,
                counters: any InterfaceCounterReading = SystemInterfaceCounters(),
                transferProber: (any HTTPProbing)? = nil,
                history: HistoryStore? = nil, checkpoints: CheckpointStore? = nil, notifier: (any Notifying)? = nil,
                processes: (any ProcessObserving)? = nil,
                now: @escaping @MainActor () -> Date = { Date() },
                uptime: (@MainActor () -> TimeInterval)? = nil) {
        self.prober = prober
        self.historyStore = history
        self.checkpoints = checkpoints
        self.notifier = notifier
        self.processes = processes ?? SystemProcesses()
        self.history = history?.load() ?? []
        self.counters = counters
        self.transferProber = transferProber ?? prober
        self.keepAwake = keepAwake
        self.jiggler = jiggler
        self.store = store
        self.now = now
        let origin = ContinuousClock.now
        self.uptime = uptime ?? { origin.duration(to: .now) / .seconds(1) }
        settings = store.load()
        jiggler.onAttempt = { [weak self] in self?.jiggleAttempted($0) }
        recoverUnfinishedSession()
    }

    public convenience init(notifier: (any Notifying)? = nil) {
        self.init(prober: EndpointProbe(), keepAwake: PowerAssertion(), jiggler: MouseJiggler(), store: SettingsStore(),
                  transferProber: EndpointProbe(), history: .standard(), checkpoints: .standard(), notifier: notifier)
    }

    /// Starts a session. A manual start uses the selected duration; a scheduled
    /// one ends with its schedule window instead. `name` replaces the name in the settings for this
    /// session, and `command` is what `awake-and-online run` starts: the session lasts as long as it does.
    @discardableResult
    public func start(origin: SessionOrigin = .manual, name: String? = nil, command: SessionTask? = nil) -> Bool {
        guard state == .stopped else { return true }
        if let chosen = command ?? task, !processes.isRunning(chosen.process) {
            task = nil
            if origin == .manual {
                lastError = "\(chosen.name) has already exited. Choose another task, or start without one."
                return false
            }
        }
        if let error = settings.validationError {
            lastError = error.message
            return false
        }
        if settings.batteryIsTooLow(power), let percent = power?.percent {
            let text = "The battery is at \(percent)%, and the session rules end sessions at \(settings.batteryLimit)%. Connect the power adapter or change the limit in Settings › General."
            lastError = text
            if origin == .scheduled { notify("Scheduled session didn't start", text) }
            return false
        }
        let date = now()
        lastError = nil
        sessionID += 1
        summaryID = UUID()
        statistics = SessionStatistics()
        network = NetworkMonitorStatistics()
        statistics.sessionStart = date
        noteDisplay(at: date)
        startedAt = date
        self.origin = origin
        alerts = ConnectivityAlerts()
        lowNotices = [:]
        recoveryNotices = [:]
        sessionName = SessionName.clean(name ?? settings.sessionName)
        if let command { task = command }
        taskLog = nil
        taskIsDone = false
        sessionPreset = settings.preset
        modulesUsed = []
        automaticEnd = nil
        lastAnswer = nil
        endsAt = origin == .manual && command == nil ? settings.sessionEnd(from: date, calendar: calendar) : nil
        state = suspendReasons.isEmpty ? .running : .suspended
        if state == .suspended { statistics.paused.begin(at: date) }
        recorder = TimelineRecorder(at: moment(), state: timelineState, hasNetwork: lastPath?.hasNetwork)
        recordedPath = lastPath
        powerRecorder = PowerRecorder()
        _ = powerRecorder.ingest(power)
        transferWatch = TransferWatch(settings)
        applyComponents()
        scheduleExpiry()
        followTask()
        saveCheckpoint()
        return true
    }

    public func stop(reason: SessionEndReason = .manual) { end(reason) }

    /// `automatic` says why the app ends the session by itself.
    private func end(_ reason: SessionEndReason, automatic: AutomaticEnd? = nil) {
        guard state != .stopped else { return }
        let date = now()
        automaticEnd = automatic
        if automatic?.kind == .lowActivity { recorder?.event(.autoStopped, at: moment()) }
        if automatic?.kind == .lowBattery { recorder?.event(.batteryStopped, at: moment()) }
        state = .stopped
        startedAt = nil
        endsAt = nil
        expiryTask?.cancel()
        expiryTask = nil
        updateMinutesLeft()
        graceTask?.cancel()
        processes.stopWatching()
        othersWatched = []
        applyComponents()
        statistics.paused.end(at: date)
        statistics.displayOff.end(at: date)
        statistics.sessionEnd = date
        statistics.timeline.finish(at: moment())
        recorder?.finish(at: moment())
        saveSummary(reason: reason, at: date)
        task = nil
        if reason == .timerExpired, let summary = lastSummary {
            notify("\(summary.title) completed", SessionReport.headline(summary).text)
        } else if let automatic, let summary = lastSummary {
            notify("\(summary.name ?? "Session"): \(automatic.title.lowercasedFirst)", automatic.explanation)
        }
    }

    /// Re-checks the session timer and the schedule against the wall clock.
    /// Call after wake, a system clock change or a day change.
    public func clockChanged() {
        if state != .stopped { recorder?.clockChecked(at: moment()) }
        checkExpiry()
        evaluateSchedule()
    }

    public func clearHistory() {
        historyStore?.clear()
        history = []
        lastSummary = nil
    }

    /// The running session up to now, or else the last one. nil before the first.
    public var latestSession: (summary: SessionSummary, isRunning: Bool)? {
        if state != .stopped, let summary = summary(reason: .manual, at: now()) { return (summary, true) }
        return (lastSummary ?? history.first).map { ($0, false) }
    }

    /// Whether there is one, without building it: views outside the visibility gate read only this.
    public var hasLatestSession: Bool { state != .stopped || lastSummary != nil || !history.isEmpty }

    /// Renames the running session or a saved one; an empty name removes it.
    public func rename(_ id: SessionSummary.ID, to text: String) {
        let name = SessionName.clean(text)
        if state != .stopped, id == summaryID {
            sessionName = name
            saveCheckpoint()
            return
        }
        if lastSummary?.id == id { lastSummary?.name = name }
        if id == summaryID { sessionName = name }
        if let historyStore { history = historyStore.rename(id, to: name) }
    }

    // MARK: - Timed sessions

    /// The longest a timed session may still run, also after extending it.
    public static let maximumRemaining: TimeInterval = 86_400

    /// Only a session with an end time of its own can be extended: one without has nothing to
    /// extend, and a scheduled one ends with its window.
    public func canExtend(by minutes: Int) -> Bool {
        guard state != .stopped, let endsAt, minutes > 0 else { return false }
        return max(endsAt, now()).timeIntervalSince(now()) + Double(minutes) * 60 <= Self.maximumRemaining
    }

    /// Moves the end time and replaces the single expiry timer. The session itself isn't touched.
    @discardableResult
    public func extend(by minutes: Int) -> Bool {
        guard canExtend(by: minutes), let endsAt else { return false }
        self.endsAt = max(endsAt, now()).addingTimeInterval(Double(minutes) * 60)
        recorder?.event(.extended, detail: ConnectivityDisplay.duration(Double(minutes) * 60), at: moment())
        // While paused no timer runs; `resume` arms it again.
        if suspendReasons.isEmpty { scheduleExpiry() }
        saveCheckpoint()
        return true
    }

    /// End of the schedule window that a scheduled session follows.
    public var scheduledEnd: Date? {
        guard state != .stopped, origin == .scheduled else { return nil }
        return settings.schedule.activeWindow(at: now(), calendar: calendar)?.end
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = nil
        updateMinutesLeft()
        guard let endsAt else { return }
        let delay = max(0, endsAt.timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.checkExpiry()
        }
    }

    /// Stops a timed session whose end time has passed (also after sleep or a
    /// clock change); otherwise re-arms the single expiry timer.
    func checkExpiry() {
        guard state != .stopped, let endsAt else { return }
        if now() >= endsAt { stop(reason: .timerExpired) } else { scheduleExpiry() }
    }

    private func updateMinutesLeft() {
        let left = settings.menuBarShowsTime && state != .stopped ? endsAt.map { max(0, Int(($0.timeIntervalSince(now()) / 60).rounded(.up))) } : nil
        if left != minutesLeft { minutesLeft = left }
    }

    // MARK: - Task

    /// What can be followed right now. Reads the process table once.
    public func taskCandidates() -> [SessionTask] { processes.candidates() }

    /// Chooses the app or command to follow, for the running session or the next one; nil follows none.
    /// Only that process is looked at, and nothing is ever sent to it.
    @discardableResult
    public func follow(_ new: SessionTask?) -> Bool {
        guard new != task else { return true }
        if let new, !processes.isRunning(new.process) {
            lastError = "\(new.name) has already exited."
            return false
        }
        lastError = nil
        if state != .stopped, let old = task {
            processes.stopWatching()
            graceTask?.cancel()
            othersWatched = []
            if taskLog?.isOver == false {
                taskLog?.unfollowedAt = now()
                recorder?.event(.taskUnfollowed, detail: old.name, at: moment())
            }
        }
        task = new
        taskIsDone = false
        if state != .stopped {
            if new != nil { followTask() }
            saveCheckpoint()
        }
        return true
    }

    private func followTask() {
        guard let task else { return }
        taskLog = TaskLog(name: task.name, followedAt: now())
        recorder?.event(.taskFollowed, detail: task.name, at: moment())
        processes.watch(task.process) { [weak self] in self?.processExited(task.process) }
    }

    private func processExited(_ process: ProcessIdentity) {
        guard state != .stopped, let task, taskLog != nil, !taskIsDone else { return }
        if process == task.process {
            guard taskLog?.exitedAt == nil else { return }
            taskLog?.exitedAt = now()
            recorder?.event(.taskExited, detail: task.name, at: moment())
            if task.isSupervised { return waitForExitStatus() }
        } else {
            othersWatched.remove(process)
        }
        // A launcher may exit while what it started goes on. Those processes stay in its group.
        let left = task.leadsGroup ? processes.group(of: task.process.pid).filter { $0 != task.process } : []
        if process == task.process { taskLog?.othersLeft = left.count }
        for other in left where othersWatched.insert(other).inserted {
            processes.watch(other) { [weak self] in self?.processExited(other) }
        }
        if left.isEmpty, othersWatched.isEmpty {
            if process != task.process {
                taskLog?.othersEndedAt = now()
                recorder?.event(.taskOthersEnded, detail: task.name, at: moment())
            }
            taskEnded()
        } else {
            saveCheckpoint()
        }
    }

    /// The command line tool sees the same exit and knows the status. If it doesn't tell in time
    /// (it was killed, for example), the status stays unknown.
    private func waitForExitStatus() {
        graceTask?.cancel()
        graceTask = Task { [weak self, exitStatusGrace] in
            try? await Task.sleep(for: .seconds(exitStatusGrace))
            guard !Task.isCancelled else { return }
            self?.taskEnded()
        }
    }

    /// The exit status of a supervised command. False when that session is over: nothing is added then.
    func commandFinished(session: UUID, status: Int?, signal: Int?) -> Bool {
        guard state != .stopped, session == summaryID, let task, task.isSupervised, taskLog != nil, !taskIsDone else { return false }
        if taskLog?.exitedAt == nil {
            taskLog?.exitedAt = now()
            recorder?.event(.taskExited, detail: task.name, at: moment())
        }
        taskLog?.exitStatus = status
        taskLog?.signal = signal
        graceTask?.cancel()
        taskEnded()
        return true
    }

    private func taskEnded() {
        guard state != .stopped, !taskIsDone, let taskLog else { return }
        taskIsDone = true
        processes.stopWatching()
        if endIfTaskIsDone() { return }
        saveCheckpoint()
        notify("\(taskLog.name) exited", (TaskDisplay.result(taskLog).map { $0 + ". " } ?? "") + "The session goes on. " + TaskDisplay.caveat)
    }

    /// While paused nothing is kept awake, so this waits until the session goes on.
    @discardableResult
    private func endIfTaskIsDone() -> Bool {
        guard state == .running, taskIsDone, let task, settings.endsWhenTaskExits || task.isSupervised else { return false }
        end(.manual, automatic: .taskExited(task.name))
        return true
    }

    /// The session's own identifier, for `awake-and-online run`.
    var currentSession: UUID? { state == .stopped ? nil : summaryID }

    // MARK: - Schedule

    /// Start of the window the schedule last acted on (persisted), so a window
    /// starts a session at most once, even across restarts and manual stops.
    private var handledWindowStart: Date? {
        get { store.scheduleMarker() }
        set { store.setScheduleMarker(newValue) }
    }

    /// Applies the opt-in schedule at the current time and arms one timer for
    /// the next transition. Rules: inside a window not yet handled, a stopped
    /// app starts a scheduled session (a running manual session is left alone);
    /// outside any window, a scheduled session stops. Manual sessions are never
    /// stopped by the schedule.
    public func evaluateSchedule() {
        scheduleTask?.cancel()
        scheduleTask = nil
        let date = now()
        let schedule = settings.schedule
        if let window = schedule.activeWindow(at: date, calendar: calendar) {
            // While paused (sleep, other user active) the window stays unhandled,
            // so it is acted on at resume.
            if handledWindowStart != window.start, suspendReasons.isEmpty {
                handledWindowStart = window.start
                if state == .stopped { start(origin: .scheduled) }
            }
        } else if state != .stopped && origin == .scheduled {
            stop(reason: .scheduleEnded)
        }
        guard let next = schedule.nextTransition(after: date, calendar: calendar) else { return }
        let delay = max(0, next.timeIntervalSince(date))
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.evaluateSchedule()
        }
    }

    // MARK: - History and notifications

    private func saveSummary(reason: SessionEndReason, at date: Date) {
        guard let summary = summary(reason: reason, at: date) else { return }
        lastSummary = summary
        guard let historyStore else { return }
        let result = historyStore.add(summary)
        history = result.entries
        // If the history can't be written, the last checkpoint is all there is: keep it.
        if result.saved { checkpoints?.clear() }
    }

    /// The session as it would be saved if it ended at `date`.
    private func summary(reason: SessionEndReason, at date: Date) -> SessionSummary? {
        guard let start = statistics.sessionStart else { return nil }
        let s = statistics
        let measured = network.sampleCount > 1
        return SessionSummary(
            id: summaryID, start: start, end: date, activeDuration: s.activeDuration(at: date), origin: origin, endReason: reason,
            modules: ["Mouse Jiggler", "Keep Awake", "Connectivity", "Network Monitor"].filter(modulesUsed.contains),
            checksSucceeded: s.successCount, checksFailed: s.failureCount, checksCancelled: s.cancelledCount,
            availability: s.availability, averageResponseTime: s.averageResponseTime,
            appBytesSent: s.bytesSent, appBytesReceived: s.bytesReceived,
            systemBytesDownloaded: measured ? network.bytesIn : nil, systemBytesUploaded: measured ? network.bytesOut : nil,
            networkChanges: s.networkChanges, connectivityLog: connectivityLog, timeline: timeline?.compacted(),
            transferWatch: transferWatch?.summary, name: sessionName, preset: sessionPreset.rawValue,
            mouse: modulesUsed.contains("Mouse Jiggler") ? s.mouse : nil,
            displayOffAt: s.displayOffAt, displayOffDuration: s.displayOffAt == nil ? nil : s.displayOff.total(at: date), automaticEnd: automaticEnd, power: powerRecorder.log, task: taskLog)
    }

    private func saveCheckpoint() {
        guard let checkpoints, state != .stopped else { return }
        let date = now()
        if let summary = summary(reason: .quit, at: date) { checkpoints.save(summary, at: date) }
    }

    /// Adds a session that a crash left behind to the history, as incomplete. It is never
    /// resumed: nothing starts here, and the schedule already counts its window as handled.
    private func recoverUnfinishedSession() {
        guard let historyStore, let checkpoints, let summary = checkpoints.unfinished() else { return }
        let result = historyStore.add(summary)
        history = result.entries
        if result.saved { checkpoints.clear() }
    }

    /// Interruptions and gaps up to now; final once the session has stopped.
    public var connectivityLog: ConnectivityLog? { statistics.timeline.log(at: moment()) }

    /// The course of the session up to now; final once it has stopped, nil before the first one.
    public var timeline: SessionTimeline? { recorder?.snapshot(at: moment()) }

    private var timelineState: TimelineRecorder.State {
        suspendReasons.contains(.systemSleep) ? .asleep : suspendReasons.isEmpty ? .running : .inactive
    }

    /// Notes a lost, returned or different network. Changes while paused (macOS wakes in the
    /// background now and then) are not listed; a difference is noted after the pause.
    private func notePath() {
        guard state == .running, let path = lastPath, let before = recordedPath else {
            if state == .running {
                recordedPath = lastPath
                recorder?.set(hasNetwork: lastPath?.hasNetwork, at: moment())
            }
            return
        }
        recorder?.set(hasNetwork: path.hasNetwork, at: moment())
        recordedPath = path
        let type = path.interfaces.first?.type
        if path.hasNetwork != before.hasNetwork {
            if path.hasNetwork == false { recorder?.event(.networkLost, at: moment()) }
            if path.hasNetwork == true { recorder?.event(.networkBack, detail: type, at: moment()) }
        } else if path.interfaces.first != before.interfaces.first {
            recorder?.event(.networkChanged, detail: type, at: moment())
        }
    }

    private func noteModuleChanges(from old: AppSettings) {
        guard state != .stopped else { return }
        for (was, on, name) in [(old.jigglerEnabled, settings.jigglerEnabled, "Mouse Jiggler"),
                                (old.keepAwakeEnabled, settings.keepAwakeEnabled, "Keep Awake"),
                                (old.probeEnabled, settings.probeEnabled, "Connectivity"),
                                (old.networkMonitorEnabled, settings.networkMonitorEnabled, "Network Monitor")] where was != on {
            recorder?.event(on ? .moduleOn : .moduleOff, detail: name, at: moment())
        }
    }

    private func moment() -> Moment { Moment(date: now(), uptime: uptime()) }

    private func notify(_ title: String, _ body: String) {
        guard settings.notificationsEnabled else { return }
        notifier?.post(title: title, body: body)
    }

    public func suspend(_ reason: SuspendReason) {
        suspendReasons.insert(reason)
        lastAnswer = nil
        stopTransferTest()
        expiryTask?.cancel()  // re-armed on resume; checked against the wall clock
        if state == .running {
            state = .suspended
            statistics.paused.begin(at: now())
        }
        recorder?.set(timelineState, at: moment())
        applyComponents()
        saveCheckpoint()  // the battery may run out during sleep
    }

    public func resume(_ reason: SuspendReason) {
        suspendReasons.remove(reason)
        if reason == .systemSleep {
            prober.resetConnections()  // a pooled connection from before the sleep may be dead
            wokeAt = uptime()
        }
        if state == .suspended, suspendReasons.isEmpty {
            state = .running
            statistics.paused.end(at: now())
        }
        recorder?.set(timelineState, at: moment())
        notePath()
        if endIfBatteryIsLow() { return clockChanged() }
        applyComponents()
        saveCheckpoint()
        // First the battery, then the time, then the task: whichever is met first by this order is the reason.
        if suspendReasons.isEmpty {
            clockChanged()
            endIfTaskIsDone()
        }
    }

    /// The power adapter was connected or disconnected, or the charge changed. What happened during
    /// sleep arrives with the next wake.
    public func powerChanged(_ status: PowerStatus?) {
        guard status != power else { return }
        power = status
        guard state != .stopped else { return }
        for event in powerRecorder.ingest(status) { recorder?.event(event.kind, detail: event.detail, at: moment()) }
        endIfBatteryIsLow()
    }

    /// Battery protection. A paused session holds nothing awake, so it's checked when it goes on.
    @discardableResult
    private func endIfBatteryIsLow() -> Bool {
        guard state == .running, settings.batteryIsTooLow(power), let percent = power?.percent else { return false }
        end(.manual, automatic: .lowBattery(percent: percent, limit: settings.batteryLimit))
        return true
    }

    /// The display turned on or off. It is only noted for the report; the session goes on.
    public func displayChanged(isOn: Bool) {
        isDisplayOn = isOn
        if state != .stopped { noteDisplay(at: now()) }
    }

    private func noteDisplay(at date: Date) {
        if isDisplayOn {
            statistics.displayOff.end(at: date)
        } else {
            statistics.displayOff.begin(at: date)
            if statistics.displayOffAt == nil { statistics.displayOffAt = date }
        }
    }

    public func networkPathChanged(_ path: PathSummary) {
        let previous = lastPath
        lastPath = path
        guard let previous, previous != path else { return }
        notePath()
        prober.resetConnections()  // no stale pooled connection or metrics
        if state != .stopped { statistics.networkChanges += 1 }
        // Re-check the endpoint on the new path soon (debounced: a burst of
        // changes restarts the wait, so only one request follows it).
        if probeLoop != nil {
            stopProbeLoop()
            applyComponents(probeDelay: networkRecheckDelay)
        }
    }

    // MARK: - Components

    /// Wait before a check right after waking: long enough for a network change
    /// to arrive, and up to `wakeGrace` while macOS reports no network.
    private func delayAfterWake() -> TimeInterval {
        guard let wokeAt, uptime() - wokeAt < wakeGrace else { return 0 }
        return lastPath?.hasNetwork == false ? wakeGrace - (uptime() - wokeAt) : networkRecheckDelay
    }

    /// Tells the timeline whether checks run now, and if not, why.
    private func updateTimeline() {
        if probeLoop != nil {
            statistics.timeline.checksRunning(every: settings.probeInterval, at: moment())
            recorder?.checksEnabled(every: settings.probeInterval)
        } else if state != .stopped {
            let cause: MonitoringGapCause = !settings.probeEnabled ? .checksOff
                : suspendReasons.contains(.systemSleep) ? .systemSleep
                : suspendReasons.contains(.sessionInactive) ? .sessionInactive : .checksOff
            statistics.timeline.checksPaused(cause, at: moment())
        }
    }

    private func applyComponents(probeDelay: TimeInterval = 0) {
        defer { updateTimeline() }
        let probeDelay = max(probeDelay, delayAfterWake())
        let active = state == .running

        if active {
            if heartbeat == nil {
                let interval = checkpointInterval
                heartbeat = Task { [weak self] in
                    while true {
                        // The tolerance lets macOS combine this with other wakeups.
                        try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval / 6))
                        guard !Task.isCancelled, let self else { return }
                        recorder?.advance(to: moment())
                        saveCheckpoint()
                        updateMinutesLeft()
                    }
                }
            }
        } else {
            heartbeat?.cancel()
            heartbeat = nil
        }

        keepAwake.setKeepDisplayAwake(settings.keepDisplayAwake)
        if active && settings.keepAwakeEnabled {
            do { try keepAwake.activate() } catch { lastError = "\(error)" }
        } else {
            keepAwake.deactivate()
        }
        // Count only time the assertion was actually held.
        if keepAwake.isActive != statistics.keepAwake.isRunning {
            if keepAwake.isActive { statistics.keepAwake.begin(at: now()) } else { statistics.keepAwake.end(at: now()) }
        }
        keepAwakeHeld = keepAwake.isActive ? (keepAwake.keepsDisplayAwake ? .systemAndDisplaySleep : .systemSleep) : nil
        if active {
            for (on, name) in [(settings.jigglerEnabled, "Mouse Jiggler"), (settings.keepAwakeEnabled, "Keep Awake"),
                               (settings.probeEnabled, "Connectivity"), (settings.networkMonitorEnabled, "Network Monitor")] where on {
                modulesUsed.insert(name)
            }
        }

        // A module switched on during a session was not covered by the check at Start.
        let jigglerError = settings.jigglerValidationError
        if active && settings.jigglerEnabled, let jigglerError { lastError = jigglerError.message }
        if active && settings.jigglerEnabled && jigglerError == nil {
            jiggler.start(distance: settings.jiggleDistance, interval: settings.jiggleInterval)
        } else {
            jiggler.stop()
        }

        // Passive monitor: reads local counters only, never contacts the network.
        let monitorError = settings.monitorValidationError
        if active && settings.networkMonitorEnabled, let monitorError { lastError = monitorError.message }
        if active && settings.networkMonitorEnabled && monitorError == nil {
            if monitorLoop == nil {
                let interval = settings.monitorInterval
                monitorLoop = Task { [weak self] in await self?.runMonitorLoop(interval: interval) }
                isMonitoring = true
            }
        } else if let loop = monitorLoop {
            loop.cancel()
            monitorLoop = nil
            isMonitoring = false
            network.interrupt()
            transferWatch?.interrupt()
        }

        if active && settings.probeEnabled {
            guard probeLoop == nil else { return }
            do {
                let request = try settings.probeRequest()
                probeToken += 1
                let token = probeToken
                let session = sessionID
                let interval = settings.probeInterval
                let previous = finishingLoop
                probeLoop = Task { [weak self] in
                    await previous?.value
                    if probeDelay > 0 { try? await Task.sleep(for: .seconds(probeDelay)) }
                    await self?.runProbeLoop(token: token, session: session, request: request, interval: interval)
                }
            } catch {
                lastError = error.message
            }
        } else if probeLoop != nil {
            stopProbeLoop()
        }
    }

    private func stopProbeLoop() {
        probeToken += 1
        if isProbing { statistics.recordCancellation() }
        probeLoop?.cancel()  // cancels the in-flight request too
        finishingLoop = probeLoop
        probeLoop = nil
        isProbing = false
    }

    private func runProbeLoop(token: Int, session: Int, request: ProbeRequest, interval: TimeInterval) async {
        let clock = ContinuousClock()
        while !Task.isCancelled, token == probeToken {
            let begin = clock.now
            isProbing = true
            let result = await prober.probe(request)  // sequential: never overlaps
            guard !Task.isCancelled, token == probeToken else {
                // Already counted as cancelled; keep only the bytes it really moved,
                // and nothing at all if a newer session has started meanwhile.
                if session == sessionID { statistics.addLateTransfer(result) }
                return
            }
            isProbing = false
            record(result)
            try? await Task.sleep(until: begin + .seconds(interval), clock: clock)
        }
    }

    private func runMonitorLoop(interval: TimeInterval) async {
        while !Task.isCancelled {
            network.ingest(counters.read(), at: now(), uptime: uptime())
            if let sample = network.lastSample {
                recorder?.traffic(sample, every: interval, at: moment())
                watchTransfer(sample, every: interval)
                checkAutoStop()
            } else if network.lastSampleAt == nil {
                transferWatch?.interrupt()  // a failed read
            }
            await monitorPause(interval)
        }
    }

    /// Transfer Watch reports and never sends anything. Only `checkAutoStop` may end the session.
    private func watchTransfer(_ sample: TrafficSample, every interval: TimeInterval) {
        guard transferWatch != nil else { return }
        guard sample.isTimely(every: interval) else {
            transferWatch?.interrupt()
            return
        }
        for alert in transferWatch?.ingest(sample, at: moment()) ?? [] {
            switch alert {
            case .started(let direction, let since):
                recorder?.event(direction == .upload ? .uploadStart : .downloadStart, at: moment().earlier(by: max(0, now().timeIntervalSince(since))))
            case .low(let direction, _):
                noteLowActivity(direction)
            case .stillLow(let recovery):
                noteStillLow(recovery)
            case .resumed(let direction):
                recorder?.event(direction == .upload ? .uploadActive : .downloadActive, at: moment())
                // Only after a notification that it was low.
                guard lowNotices[direction] == .infinity else { continue }
                lowNotices[direction] = uptime()
                let text = TransferWatchDisplay.resumed(direction, thresholdKB: settings.transferWatchThresholdKB)
                notify(text.title, text.body)
            }
        }
    }

    /// Seconds until Auto-Stop would end the session if activity stays low; nil while it isn't low.
    public var autoStopCountdown: TimeInterval? {
        guard state == .running, isMonitoring, isLowActivityRuleOn, let since = transferWatch?.quiet(at: moment()) else { return nil }
        return max(0, Double(settings.autoStopMinutes) * 60 - (uptime() - since.uptime))
    }

    /// A command of `awake-and-online run` may well work without any traffic.
    private var isLowActivityRuleOn: Bool { settings.isAutoStopActive && task?.isSupervised != true }

    /// Auto-Stop: ends the session once every watched direction has been quiet for long enough.
    /// Silence that something else may explain never counts: without a network, while the endpoint
    /// doesn't respond, or before a check has confirmed that it does.
    private func checkAutoStop() {
        guard state == .running, isLowActivityRuleOn, let watch = transferWatch else { return }
        if lastPath?.hasNetwork == false || settings.probeEnabled && statistics.lastReachable == false {
            transferWatch?.restartQuiet()
            return
        }
        guard let since = watch.quiet(at: moment()), uptime() - since.uptime >= Double(settings.autoStopMinutes) * 60 else { return }
        if settings.probeEnabled, (lastAnswer?.uptime ?? -.infinity) < since.uptime { return }
        end(.manual, automatic: .lowActivity(watch.directions, thresholdKB: watch.thresholdKB, minutes: settings.autoStopMinutes))
    }

    private func noteLowActivity(_ direction: TransferDirection) {
        guard let period = transferWatch?.summary.periods.last(where: { $0.direction == direction }), let timeline else { return }
        let start = moment().earlier(by: period.duration)
        // What the timeline saw since then, and shortly before.
        let seen = timeline.total(from: timeline.length - period.duration - 60)
        transferWatch?.note(direction, noNetwork: seen.offline > 0, endpointUnreachable: seen.unanswered > 0)
        recorder?.event(direction == .upload ? .uploadLow : .downloadLow, at: start)
        guard let noted = transferWatch?.summary.periods.last(where: { $0.direction == direction }) else { return }
        // Every period is recorded, but notifications keep a distance.
        if let last = lowNotices[direction], last == .infinity || uptime() - last < Self.noticeSpacing { return }
        // Whether activity follows the recovery is about to be known: one notification then, not two.
        if transferWatch?.isRecovering(direction) == true { return }
        lowNotices[direction] = .infinity  // until activity resumes
        let text = TransferWatchDisplay.alert(noted, thresholdKB: settings.transferWatchThresholdKB)
        notify(text.title, text.body)
    }

    private func noteStillLow(_ recovery: TransferRecovery) {
        let direction = recovery.direction
        recorder?.event(direction == .upload ? .uploadStillLow : .downloadStillLow, detail: ConnectivityDisplay.duration(recovery.duration), at: moment())
        if let last = recoveryNotices[direction], uptime() - last < Self.noticeSpacing { return }
        recoveryNotices[direction] = uptime()
        // This one says that it's low, too.
        if case .low = transferWatch?.status(direction) { lowNotices[direction] = .infinity } else { lowNotices[direction] = uptime() }
        let text = TransferWatchDisplay.stillLow(recovery, thresholdKB: settings.transferWatchThresholdKB)
        notify(text.title, text.body)
    }

    // MARK: - Transfer Test (manual, bounded)

    /// Starts a Transfer Test against the configured, user-authorized endpoint.
    /// It runs one request at a time and stops by itself at the data budget
    /// or the duration, on a failure, on pause or on `stopTransferTest()`.
    @discardableResult
    public func startTransferTest() -> Bool {
        guard !transferTest.isRunning else { return true }
        guard suspendReasons.isEmpty else { return false }
        let plan: TransferTestPlan
        do { plan = try settings.transferTestPlan() } catch {
            lastError = error.message
            return false
        }
        lastError = nil
        transferToken += 1
        let token = transferToken
        transferRun += 1
        let run = transferRun
        transferTest = TransferTestStatistics(plan: plan, startedAt: now())
        let previous = transferLoop
        transferLoop = Task { [weak self] in
            await previous?.value  // never overlap a cancelled test still winding down
            await self?.runTransferTest(token: token, run: run)
        }
        return true
    }

    public func stopTransferTest() {
        guard let loop = transferLoop else { return }
        transferToken += 1
        loop.cancel()  // cancels the in-flight request too
        transferTest.finish(.cancelled, at: now())
    }

    private func runTransferTest(token: Int, run: Int) async {
        let clock = ContinuousClock()
        while token == transferToken, !Task.isCancelled {
            let begin = clock.now
            switch transferTest.nextRequest(at: now()) {
            case .failure(let reason):
                transferTest.finish(reason, at: now())
                return
            case .success(let request):
                let result = await transferProber.probe(request)
                guard token == transferToken, !Task.isCancelled else {
                    // Stopped meanwhile: keep the bytes it really moved, unless a newer test started.
                    if run == transferRun { transferTest.addLateTransfer(result) }
                    return
                }
                if transferTest.record(result, at: now()) != nil { return }
                try? await Task.sleep(until: begin + transferSpacing, clock: clock)
            }
        }
    }

    private func record(_ result: ProbeResult) {
        let routeSource = result.observation?.remoteAddress.flatMap { RouteLookup.sourceAddress(toward: $0) }
        let classification = Classifier.classify(observation: result.observation, routeSource: routeSource,
                                                 interfaces: InterfaceInventory.current())
        statistics.record(result, classification: classification)
        if result.outcome != .cancelled {
            if result.isReachable {
                lastAnswer = moment()
                transferWatch?.checkAnswered(at: moment())
            } else {
                transferWatch?.restartQuiet()
                transferWatch?.checkFailed(at: moment().earlier(by: result.duration), lastAnswer: lastAnswer)
            }
            statistics.timeline.record(reachable: result.isReachable, hasNetwork: lastPath?.hasNetwork, failure: result.failure,
                                       duration: result.duration, at: moment())
            recorder?.check(reachable: result.isReachable, succeeded: result.outcome.isSuccess, status: result.httpStatus,
                            duration: result.duration, at: moment())
            switch alerts.update(reachable: result.isReachable) {
            case .lost:
                recorder?.event(.endpointLost, at: moment())
                notify("Endpoint check failed", "\(settings.endpoint) didn't respond to a check: \(result.outcome).")
            case .restored:
                recorder?.event(.endpointBack, at: moment())
                notify("Endpoint responded again", "\(settings.endpoint) responded to the latest check.")
            case nil: break
            }
        }
    }

    private func jiggleAttempted(_ attempt: JiggleAttempt) {
        if state == .running { statistics.recordMouse(attempt, at: now()) }
    }
}
