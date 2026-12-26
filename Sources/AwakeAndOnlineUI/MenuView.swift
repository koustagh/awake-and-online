import AppKit
import AwakeAndOnlineCore
import NetworkAwareness
import SwiftUI

/// The menu bar window. While stopped: what the next session does, one button and the last
/// result. During a session: how long, how much, whether the endpoint answers, and Stop.
public struct MenuView: View {
    @Bindable var controller: SessionController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// The closed menu keeps its views alive, so live values are only read while it is
    /// visible. Hidden, the last values stay frozen.
    @State private var isVisible = false
    @State private var frozen = Live()
    @State private var direction = TransferDirection.upload
    @State private var showsModules: Bool
    @State private var contentHeight: CGFloat = 0
    private let maximumHeight: CGFloat?
    /// "Task" was chosen, but no app or command yet.
    @State private var wantsTask: Bool
    /// The open list of apps and commands; nil while it is closed.
    @State private var tasks: [SessionTask]?

    /// Everything that changes by itself during a session.
    private struct Live: Equatable {
        var timeline: SessionTimeline?
        var up: Double?, down: Double?
        var total: TransferPair?
        var isMonitoring = false
        var connectivity = ConnectivityStatus.off
        var latency: TimeInterval?
        var watch: WatchLine?
        var issue: String?
        var rules: String?
        var session: SessionSummary.ID?
    }

    private struct WatchLine: Equatable {
        var text: String
        var isLow: Bool
    }

    private var live: Live {
        guard isVisible, controller.state != .stopped else { return frozen }
        let n = controller.network, latest = controller.latestSession?.summary
        return Live(timeline: controller.timeline, up: controller.isMonitoring ? n.currentOutRate : nil, down: controller.isMonitoring ? n.currentInRate : nil,
                    total: n.sessionTransfer, isMonitoring: controller.isMonitoring, connectivity: controller.connectivity,
                    latency: controller.connectivity == .reachable ? controller.statistics.lastResponseTime : nil, watch: watchLine,
                    issue: latest.flatMap { SessionReport($0, isRunning: true) }.flatMap { report in report.issues.isEmpty ? nil : report.status }, rules: SessionRules.progress(controller.settings, countdown: controller.autoStopCountdown, power: controller.power), session: latest?.id)
    }

    /// Transfer Watch for the direction that is shown.
    private var watchLine: WatchLine? {
        guard controller.isMonitoring, let watch = controller.transferWatch, watch.directions.contains(direction) else { return nil }
        let isLow = if case .low = watch.status(direction) { true } else { false }
        return WatchLine(text: "Watch: " + TransferWatchDisplay.status(watch, direction).lowercasedFirst, isLow: isLow)
    }

    /// `showsModules`, `showsTasks` and `maximumHeight` are for the review tool.
    public init(controller: SessionController, showsModules: Bool = false, showsTasks: Bool = false, maximumHeight: CGFloat? = nil) {
        self.controller = controller
        self.maximumHeight = maximumHeight
        _showsModules = State(initialValue: showsModules)
        _wantsTask = State(initialValue: showsTasks)
        _tasks = State(initialValue: showsTasks ? controller.taskCandidates() : nil)
        _direction = State(initialValue: controller.settings.watchedDirections == [.download] ? .download : .upload)
    }

    public var body: some View {
        let limit = maximumHeight ?? (NSScreen.main?.visibleFrame.height ?? 900) - 12
        Group {
            // Scrolls only on a display that is too small for it.
            if contentHeight > limit { ScrollView { content }.frame(height: limit) } else { content }
        }
        .frame(width: 360)
        .brandSurface()
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .background { if maximumHeight == nil { MenuWindowFitter(height: min(contentHeight, limit)) } }
        .onAppear { controller.jiggler.refreshPermission() }
    }

    private var content: some View {
        let live = live
        return VStack(alignment: .leading, spacing: Brand.Space.m) {
            header
            line
            if controller.state == .stopped {
                newSession
                line
                recording
            } else {
                running(live)
                if controller.settings.probeEnabled { connection(live) }
                if controller.settings.networkMonitorEnabled || live.timeline?.hasTraffic == true { traffic(live) }
                recording
            }
            if let error = controller.lastError { ErrorText(error) }
            primaryAction
            if controller.state == .stopped { lastSession } else { currentIssue(live) }
            line
            footer
        }
        .padding(.horizontal, 18).padding(.top, Brand.Space.m).padding(.bottom, Brand.Space.s)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        .onChange(of: live) { _, new in frozen = new }
        .onChange(of: controller.state) {
            wantsTask = false
            tasks = nil
        }
    }

    private var line: some View { Rectangle().fill(Brand.separator).frame(height: 1).accessibilityHidden(true) }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            BrandMarkView(variant: BrandMark.Variant(controller.state), arcColor: Brand.softWhite, dotColor: Brand.signalTeal)
                .padding(3).frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Brand.charcoal))
            Text("Awake & Online").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Menu {
                Button("About Awake & Online") {
                    NSApp.activate()
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
                Divider()
                Button("Quit Awake & Online") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(Brand.text2)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("About and Quit").accessibilityLabel("More: About and Quit")
        }
    }

    // MARK: New session

    private var newSession: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New session").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            kinds
            Text([controller.settings.scopeCaption, controller.settings.watchCaption].compactMap(\.self).joined(separator: " "))
                .font(.system(size: 12)).foregroundStyle(Brand.text2).fixedSize(horizontal: false, vertical: true)
            if isTask { TaskRow(controller: controller, candidates: $tasks) }
            HStack(spacing: Brand.Space.l) {
                caption("Name").frame(width: 58, alignment: .leading)
                TextField("Session name", text: $controller.settings.sessionName, prompt: Text("Optional").foregroundStyle(Brand.text2))
                    .labelsHidden().textFieldStyle(.plain).font(.system(size: 13))
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.surface2.opacity(0.65)))
            }
            HStack {
                caption("Duration")
                Spacer()
                endLabel
            }
            .padding(.top, 2)
            durations
            if controller.settings.durationPreset == .custom { customDuration }
            if controller.settings.durationPreset == .until { untilTime }
            if let rules = otherRules {
                Button { openRules() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Brand.Space.xs) {
                        Text("Also ends " + rules).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        Spacer(minLength: Brand.Space.xs)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).accessibilityHidden(true)
                    }
                    .font(.system(size: 12)).foregroundStyle(Brand.text2).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHint("Opens Session Rules in Settings")
            }
        }
    }

    /// The rules besides the one for the task, which has its own switch above.
    private var otherRules: String? {
        var settings = controller.settings
        settings.endsWhenTaskExits = false
        return SessionRules.summary(settings, task: controller.task)
    }

    private func openRules() {
        SettingsNavigation.shared.requested = .general
        NSApp.activate()
        openSettings()
    }

    private func caption(_ text: String) -> some View { Text(text).font(.system(size: 13)).foregroundStyle(Brand.text2) }

    /// When the session would end if it started now.
    private var endLabel: some View {
        TimelineView(.animation(minimumInterval: 5, paused: !isVisible)) { context in
            Group {
                if durationError != nil {
                    Label("1 min to 24 h", systemImage: "exclamationmark.circle").foregroundStyle(Brand.warning)
                } else if let end = controller.settings.sessionEnd(from: context.date, calendar: controller.calendar) {
                    Text("Ends at " + SessionEnd.text(end, from: context.date, calendar: controller.calendar)).foregroundStyle(Brand.accent)
                } else {
                    Text("Runs until you stop it").foregroundStyle(Brand.text2)
                }
            }
            .font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
    }

    private var durationError: AppSettings.ValidationError? { controller.settings.durationValidationError }

    private var durations: some View {
        HStack(spacing: 6) {
            chip(.unlimited, "∞")
            chip(.m30, "30m")
            chip(.h1, "1h")
            chip(.h2, "2h")
            chip(.custom, "Custom").frame(minWidth: 72)
            moreDurations
        }
    }

    private func chip(_ preset: SessionDurationPreset, _ title: String) -> some View {
        let isSelected = controller.settings.durationPreset == preset
        return Button(title) { controller.settings.durationPreset = preset }
            .buttonStyle(ChipButtonStyle(isSelected: isSelected))
            .accessibilityLabel(preset.title).accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(preset.title)
    }

    private static let longer: [(SessionDurationPreset, String)] = [(.m15, "15m"), (.h4, "4h"), (.h8, "8h"), (.until, "Until")]

    private var moreDurations: some View {
        let current = Self.longer.first { $0.0 == controller.settings.durationPreset }
        return Menu {
            Picker("Duration", selection: $controller.settings.durationPreset) {
                ForEach(SessionDurationPreset.allCases) { preset in
                    if preset == .custom { Divider() }
                    Text(preset == .until ? "Until a Specific Time…" : preset.title).tag(preset)
                }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            ChipLabel(isSelected: current != nil) {
                if let current { Text(current.1) } else { Image(systemName: "ellipsis") }
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: 44)
        .help("More durations, or until a specific time")
        .accessibilityLabel("More durations").accessibilityValue(current?.0.title ?? "")
    }

    private var customDuration: some View {
        let minutes = controller.settings.customDurationMinutes
        return HStack(spacing: Brand.Space.s) {
            caption("Custom time")
            Spacer()
            NumberField(title: "Hours", unit: "h", range: 0...24, value: Binding { minutes / 60 } set: { setCustom($0, minutes % 60) })
            NumberField(title: "Minutes", unit: "m", range: 0...59, step: 5, value: Binding { minutes % 60 } set: { setCustom(minutes / 60, $0) })
        }
    }

    /// 24 hours is the most: with 24 in the first field, the minutes go to 0.
    private func setCustom(_ hours: Int, _ minutes: Int) {
        controller.settings.customDurationMinutes = min(AppSettings.customDurationRange.upperBound, max(0, hours * 60 + minutes))
    }

    private var untilTime: some View {
        HStack {
            caption("Until")
            Spacer()
            DatePicker("Until", selection: Binding {
                let minute = controller.settings.untilMinute
                return controller.calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
            } set: { date in
                let parts = controller.calendar.dateComponents([.hour, .minute], from: date)
                controller.settings.untilMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }, displayedComponents: .hourAndMinute)
            .datePickerStyle(.stepperField).labelsHidden().fixedSize()
        }
    }

    // MARK: Kind of session

    /// A task says when a session ends, the presets what it records: the engine is the same for all.
    private var isTask: Bool { wantsTask || controller.task != nil }

    private var kinds: some View {
        HStack(spacing: 6) {
            kind(.keepAwake).frame(width: 88)
            kind(.overnight)
            Button("Task") {
                guard !isTask else { return }
                wantsTask = true
                tasks = controller.taskCandidates()
            }
            .buttonStyle(ChipButtonStyle(isSelected: isTask))
            .accessibilityLabel("Task session").accessibilityAddTraits(isTask ? .isSelected : [])
            .help("Follows one app or command, and can end when it exits")
            otherKinds
        }
    }

    private func kind(_ preset: SessionPreset) -> some View {
        let isSelected = !isTask && controller.settings.preset == preset
        return Button(preset.shortTitle) { choose(preset) }
            .buttonStyle(ChipButtonStyle(isSelected: isSelected))
            .accessibilityLabel(preset.title).accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(preset.modules.map { "Uses \($0.summary)" } ?? "")
    }

    private static let others: [SessionPreset] = [.largeUpload, .largeDownload, .networkDiagnostics, .custom]

    private var otherKinds: some View {
        let current = Self.others.first { !isTask && $0 == controller.settings.preset }
        return Menu {
            Picker("More kinds", selection: Binding { current } set: { if let preset = $0 { choose(preset) } }) {
                ForEach(Self.others) { Text($0.title).tag(SessionPreset?.some($0)) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            ChipLabel(isSelected: current != nil) {
                if let current { Text(current.shortTitle) } else { Image(systemName: "ellipsis") }
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: current == nil ? 44 : 76)
        .help("Large upload or download, network only, or your own choice")
        .accessibilityLabel("More kinds of sessions").accessibilityValue(current?.title ?? "")
    }

    private func choose(_ preset: SessionPreset) {
        wantsTask = false
        tasks = nil
        controller.follow(nil)
        var settings = controller.settings
        settings.apply(preset)
        controller.settings = settings  // one change, so the switches move together
        if preset == .custom { showsModules = true }
    }

    // MARK: Modules

    private var modules: some View {
        VStack(alignment: .leading, spacing: Brand.Space.xs) {
            ModuleToggleRow(title: "Keep Awake", symbol: "sun.max",
                            detail: ModuleDetail.keepAwake(controller.settings, held: controller.keepAwakeHeld),
                            isOn: $controller.settings.keepAwakeEnabled)
            ModuleToggleRow(title: "Connectivity", symbol: "antenna.radiowaves.left.and.right",
                            detail: ModuleDetail.connectivity(controller.settings),
                            isOn: $controller.settings.probeEnabled)
            ModuleToggleRow(title: "Network Monitor", symbol: "waveform.path.ecg",
                            detail: ModuleDetail.networkMonitor(controller.settings),
                            isOn: $controller.settings.networkMonitorEnabled)
            ModuleToggleRow(title: "Mouse Jiggler", symbol: "cursorarrow.motionlines",
                            detail: ModuleDetail.jiggler(controller.settings, status: controller.jiggler.status, hasPermission: controller.jiggler.hasPermission),
                            warning: needsPermission, isOn: $controller.settings.jigglerEnabled)
            if needsPermission { permissionCallout.padding(.vertical, Brand.Space.xs) }
        }
    }

    /// What the report will know. The switches are one click away, before and during a session.
    private var recording: some View {
        VStack(alignment: .leading, spacing: Brand.Space.s) {
            Button { showsModules.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: Brand.Space.l) {
                    caption("Records").frame(width: 58, alignment: .leading)
                    Text(controller.settings.recorded(hasBattery: controller.power?.percent != nil)).font(.system(size: 13)).foregroundStyle(Brand.text).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if needsPermission { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Brand.warning).accessibilityLabel("Needs Accessibility permission") }
                    Image(systemName: showsModules ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.text2).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint(showsModules ? "Hides the switches" : "Shows the switches")
            if showsModules { modules } else {
                if controller.state != .stopped, let text = controller.settings.runningCaption {
                    Text(text).font(.system(size: 12)).foregroundStyle(Brand.text2)
                }
                if needsPermission { permissionCallout }
            }
        }
    }

    private var needsPermission: Bool { controller.settings.jigglerEnabled && !controller.jiggler.hasPermission }

    private var permissionCallout: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mouse Jiggler moves the pointer only after you allow Accessibility for this copy of the app in System Settings. If the switch is already on, it belongs to an earlier build: remove that entry with − and add this app again.")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Accessibility Settings…") { MouseJiggler.requestPermission() }.controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Brand.innerRadius, style: .continuous).fill(Brand.warning.opacity(0.12)))
    }

    // MARK: Running

    @ViewBuilder
    private func running(_ live: Live) -> some View {
        if let startedAt = controller.startedAt {
            TimelineView(.animation(minimumInterval: 1, paused: !isVisible)) { context in
                VStack(alignment: .leading, spacing: Brand.Space.xs) {
                    HStack(spacing: Brand.Space.s) {
                        SessionStateSymbol(state: controller.state)
                        Text(controller.sessionName ?? SessionDisplay.title(state: controller.state, origin: controller.origin))
                            .font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            .help(controller.sessionName ?? "")
                            .accessibilityLabel([SessionDisplay.title(state: controller.state, origin: controller.origin), controller.sessionName].compactMap(\.self).joined(separator: ", "))
                    }
                    Text(SessionDisplay.clock(context.date.timeIntervalSince(startedAt)))
                        .font(.system(size: 38, weight: .semibold)).monospacedDigit().contentTransition(.identity)
                        .accessibilityLabel("Elapsed").accessibilityValue(StatFormat.duration(context.date.timeIntervalSince(startedAt)))
                    Text(remaining(at: context.date)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Brand.text2)
                    if let detail = SessionDisplay.pauseDetail(controller.suspendReasons) {
                        Text(detail).font(.system(size: 12)).foregroundStyle(Brand.warning)
                    }
                }
            }
            // Without a task the row waits behind the switches: it can still be chosen during a session.
            if controller.task != nil || showsModules { TaskRow(controller: controller, candidates: $tasks) }
            if let rules = otherRules {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Also ends " + rules).foregroundStyle(Brand.text2)
                    if let progress = live.rules { Text(progress).monospacedDigit().foregroundStyle(Brand.text) }
                }
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            if controller.endsAt != nil {
                HStack(spacing: 6) {
                    caption("Extend").frame(width: 58, alignment: .leading)
                    ForEach([(15, "+15 min"), (30, "+30 min"), (60, "+1 hr")], id: \.0) { minutes, title in
                        Button(title) { controller.extend(by: minutes) }
                            .buttonStyle(ChipButtonStyle(accented: true))
                            .disabled(!controller.canExtend(by: minutes))
                            .accessibilityLabel("Extend by \(minutes) minutes")
                    }
                }
            }
        }
    }

    private func remaining(at date: Date) -> String {
        if let endsAt = controller.endsAt {
            return "\(StatFormat.countdown(endsAt.timeIntervalSince(date))) left  ·  Ends at \(SessionEnd.text(endsAt, from: date, calendar: controller.calendar))"
        }
        if let end = controller.scheduledEnd { return "Scheduled  ·  Ends at \(SessionEnd.text(end, from: date, calendar: controller.calendar))" }
        if let task = controller.task, task.isSupervised { return "Runs until \(task.name) exits" }
        return "Runs until you stop it"
    }

    // MARK: Traffic

    private func traffic(_ live: Live) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if live.isMonitoring || live.timeline?.hasTraffic == true { Picker("Direction", selection: $direction) { ForEach([TransferDirection.upload, .download]) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small) }
                Text("All Mac traffic").font(.system(size: 12)).foregroundStyle(Brand.text2).lineLimit(1)
                Spacer()
                Text((direction == .upload ? live.up : live.down).map(StatFormat.rate) ?? "—")
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(direction == .upload ? Brand.accent : Brand.series2)
                    .accessibilityLabel("Current rate: " + ((direction == .upload ? live.up : live.down).map(StatFormat.rate) ?? "not measured yet"))
            }
            if let timeline = live.timeline, timeline.hasTraffic {
                ActivityGraph(timeline: timeline, direction: direction)
                if let total = live.total {
                    Text("This session: \(StatFormat.bytes(total.up)) up, \(StatFormat.bytes(total.down)) down").font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2)
                }
            } else {
                Text("Measuring…")
                    .font(.system(size: 12)).foregroundStyle(Brand.text2)
            }
            if let watch = live.watch {
                Text(watch.text).font(.system(size: 11)).foregroundStyle(watch.isLow ? Brand.warning : Brand.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func connection(_ live: Live) -> some View {
        HStack(spacing: Brand.Space.s) {
            ConnectivitySymbol(status: live.connectivity).font(.system(size: 14))
            Text(SessionDisplay.connectivityHeadline(live.connectivity, enabled: controller.settings.probeEnabled)).font(.system(size: 13))
            Spacer()
            if let latency = live.latency { Text(StatFormat.responseTime(latency)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Brand.text2) }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    @ViewBuilder
    private var primaryAction: some View {
        if controller.state == .stopped {
            Button("Start Session") { controller.start() }
                .buttonStyle(FilledButtonStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(durationError != nil || (isTask && controller.task == nil))
                .help(isTask && controller.task == nil ? "Choose an app or command first" : "")
        } else {
            Button("Stop Session") { controller.stop() }
                .buttonStyle(FilledButtonStyle()).keyboardShortcut(".", modifiers: .command)
        }
    }

    @ViewBuilder
    private var lastSession: some View {
        if let last = controller.latestSession?.summary {
            let status = SessionReport.status(last), hasIssue = !SessionIssue.find(in: last).isEmpty
            resultRow(status.tone, "Last session · \(status.text.replacingOccurrences(of: " to review", with: ""))", hasIssue ? "Jump to issue" : "Report") {
                if hasIssue { jump(to: last.id, window: controller.history.contains { $0.id == last.id } ? "history" : "statistics") } else { openReport() }
            }
            .help("\(last.title), \(StatFormat.compactDuration(last.duration)), ended \(last.end.formatted(.relative(presentation: .named)))")
        }
    }

    @ViewBuilder
    private func currentIssue(_ live: Live) -> some View {
        if let issue = live.issue, let id = live.session {
            resultRow(.attention, issue, "Jump to issue") { jump(to: id, window: "statistics") }
        }
    }

    private func resultRow(_ tone: SessionReport.Tone, _ text: String, _ action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: Brand.Space.s) {
            ToneSymbol(tone: tone).font(.system(size: 13))
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: Brand.Space.xs)
            Button(action: perform) {
                HStack(spacing: 4) { Text(action); Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).accessibilityHidden(true) }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.accent).contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
        }
    }

    private func jump(to id: SessionSummary.ID, window: String) {
        ReportNavigation.shared.issueSession = id
        if window == "statistics" { StatisticsNavigation.shared.requested = .overview }
        open(window)
    }

    private func openReport() {
        StatisticsNavigation.shared.requested = .overview
        open("statistics")
    }

    private var footer: some View {
        HStack(spacing: 0) {
            Button { openReport() } label: { Label("Report", systemImage: "doc.text").frame(maxWidth: .infinity) }
            Button { open("history") } label: { Label("History", systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity) }
            Button {
                NSApp.activate()
                openSettings()
            } label: { Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity) }
        }
        .buttonStyle(QuietButtonStyle())
    }

    private func open(_ id: String) {
        NSApp.activate()
        openWindow(id: id)
    }
}

/// The last half hour of one direction, from the steps the session records anyway.
private struct ActivityGraph: View {
    let timeline: SessionTimeline
    let direction: TransferDirection

    var body: some View {
        let window = min(1_800, max(timeline.length, 120)), start = max(0, timeline.length - window)
        let cells = timeline.cells, color = direction == .upload ? Brand.accent : Brand.series2
        let first = Int(start / timeline.bucketLength)
        let rates = cells.dropFirst(first).map { direction == .upload ? $0.up : $0.down }
        let scale = StatFormat.scale(rates.compactMap(\.self).max() ?? 0)
        VStack(spacing: 3) {
            Canvas { ctx, size in
                let bottom = size.height - 1
                var bars = Path(), quiet = Path(), missing = Path()
                for (n, rate) in rates.enumerated() {
                    let from = Double(first + n) * timeline.bucketLength - start
                    let left = max(0, from / window * size.width), right = min(size.width, (from + timeline.covered(first + n)) / window * size.width)
                    guard right > left else { continue }
                    let inset: CGFloat = right - left > 3 ? 0.5 : 0
                    if let rate {
                        let h = rate / scale.top * bottom
                        if h >= 1.5 { bars.addRect(CGRect(x: left + inset, y: bottom - h, width: right - left - 2 * inset, height: h)) }
                        else { quiet.addRect(CGRect(x: left, y: bottom - 1.5, width: max(1, (right - left) / 2), height: 1.5)) }
                    } else {
                        missing.addRect(CGRect(x: left, y: 0, width: right - left, height: bottom))
                    }
                }
                ctx.fill(missing, with: .color(Brand.surface2.opacity(0.45)))
                ctx.fill(bars, with: .color(color.opacity(0.85)))
                ctx.fill(quiet, with: .color(color.opacity(0.85)))
                ctx.fill(Path(CGRect(x: 0, y: bottom, width: size.width, height: 1)), with: .color(Brand.separator))
            }
            .frame(height: 68)
            HStack {
                Text(timeline.date(start).formatted(date: .omitted, time: .shortened))
                Spacer()
                Text("Up to \(scale.label), \(StatFormat.compactDuration(timeline.bucketLength)) steps")
                Spacer()
                Text("Now")
            }
            .font(.system(size: 11)).monospacedDigit().foregroundStyle(Brand.text2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(direction.title) activity, last \(StatFormat.compactDuration(window)), up to \(scale.label)")
    }
}
