import AwakeAndOnlineCore
import NetworkAwareness
import SwiftUI

/// Which pane to show when another view opens Settings.
@MainActor @Observable
public final class SettingsNavigation {
    public static let shared = SettingsNavigation()
    public var requested: SettingsView.Tab?
}

/// Preference panes (toolbar tabs in the Settings window). Every setting and
/// its persistence are unchanged; settings other than the module switches
/// apply on the next Start, so the panes are locked while a session runs.
public struct SettingsView: View {
    public enum Tab: String, CaseIterable, Sendable {
        case general, mouse, keepAwake, connectivity, network, about
    }

    @Bindable var controller: SessionController
    @State private var tab: Tab

    public init(controller: SessionController, tab: Tab = .general) {
        self.controller = controller
        _tab = State(initialValue: tab)
    }

    public var body: some View {
        TabView(selection: $tab) {
            pane(general).tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
            pane(mouse).tabItem { Label("Mouse", systemImage: "cursorarrow.motionlines") }.tag(Tab.mouse)
            pane(keepAwake).tabItem { Label("Keep Awake", systemImage: "sun.max") }.tag(Tab.keepAwake)
            pane(connectivity).tabItem { Label("Connectivity", systemImage: "dot.radiowaves.left.and.right") }.tag(Tab.connectivity)
            pane(network).tabItem { Label("Network", systemImage: "arrow.up.arrow.down") }.tag(Tab.network)
            Form { about }.formStyle(.grouped).scrollContentBackground(.hidden).background(Brand.background)
                .tabItem { Label("About", systemImage: "info.circle") }.tag(Tab.about)
        }
        .tint(Brand.accent)
        .frame(width: 540)
        .frame(minHeight: 360, idealHeight: 520)
        .onAppear { controller.jiggler.refreshPermission() }
        .onChange(of: SettingsNavigation.shared.requested, initial: true) { _, requested in
            guard let requested else { return }
            tab = requested
            SettingsNavigation.shared.requested = nil
        }
    }

    /// One scrollable pane, locked during a session (with an explanation).
    private func pane(_ content: some View) -> some View {
        Form {
            if controller.state != .stopped {
                Section {
                    Label("Stop the session to change these settings. Module switches stay available in the menu.",
                          systemImage: "lock")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            content.disabled(controller.state != .stopped)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden).background(Brand.background)
    }

    // MARK: General

    @ViewBuilder
    private var general: some View {
        Section {
            Picker("Duration", selection: $controller.settings.durationPreset) {
                ForEach(SessionDurationPreset.allCases) { Text($0.title).tag($0) }
            }
            if controller.settings.durationPreset == .custom {
                TextField("Custom duration (minutes)", value: $controller.settings.customDurationMinutes, format: .number)
                if controller.settings.validationError == .customDurationOutOfRange {
                    ErrorText(AppSettings.ValidationError.customDurationOutOfRange.message)
                }
            }
            if controller.settings.durationPreset == .until {
                DatePicker("Ends at", selection: minuteBinding(\.untilMinute), displayedComponents: .hourAndMinute)
            }
            Toggle("End when the task exits", isOn: $controller.settings.endsWhenTaskExits)
            activityRule
            batteryRule
        } header: {
            Text("Session Rules")
        } footer: {
            Footnote("Whichever comes first ends the session, and the report says which one it was. " + rulesNote)
        }
        Section {
            Toggle("Daily schedule", isOn: $controller.settings.schedule.enabled)
            if controller.settings.schedule.enabled {
                LabeledContent("Days") {
                    HStack(spacing: Brand.Space.xs) {
                        ForEach(Array(zip(1...7, Calendar.current.veryShortWeekdaySymbols)), id: \.0) { day, symbol in
                            Toggle(symbol, isOn: weekdayBinding(day))
                                .toggleStyle(.button)
                                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                        }
                    }
                }
                DatePicker("Start", selection: minuteBinding(\.schedule.startMinute), displayedComponents: .hourAndMinute)
                DatePicker("Stop", selection: minuteBinding(\.schedule.stopMinute), displayedComponents: .hourAndMinute)
                if !controller.settings.schedule.isValid {
                    ErrorText(AppSettings.ValidationError.scheduleInvalid.message)
                }
            }
        } header: {
            Text("Schedule")
        } footer: {
            Footnote("Starts a session at the start time on the selected days and stops it at the stop time (next day if earlier). Manually started sessions are never stopped by the schedule, and a window that was stopped manually is not restarted.")
        }
        Section {
            Toggle("Notifications", isOn: $controller.settings.notificationsEnabled)
        } header: {
            Text("Notifications")
        } footer: {
            Footnote("A check without a response and the next response (once each), Transfer Watch (low activity at most every 30 minutes), timed session completed, the exit of a task, and a session that ended by itself. macOS asks for permission when you turn this on.")
        }
        Section {
            Toggle("Show connection problems", isOn: $controller.settings.menuBarShowsProblems)
            Toggle("Show the time left", isOn: $controller.settings.menuBarShowsTime)
        } header: {
            Text("Menu bar")
        } footer: {
            Footnote("While a session runs with Connectivity on, the dot becomes an exclamation mark when the endpoint doesn't respond. The time left (1:05 is 1 hour and 5 minutes) appears for sessions with an end time and changes about once a minute.")
        }
    }

    @ViewBuilder
    private var activityRule: some View {
        Toggle("End after low network activity", isOn: $controller.settings.endsAfterLowActivity)
        if controller.settings.endsAfterLowActivity {
            Picker("Activity", selection: $controller.settings.watchedActivity) {
                ForEach(WatchedActivity.allCases) { Text($0.title).tag(WatchedActivity?.some($0)) }
            }
            TextField("Low below (KB/s)", value: $controller.settings.transferWatchThresholdKB, format: .number)
            TextField("For (minutes)", value: $controller.settings.autoStopMinutes, format: .number)
            if let error = controller.settings.transferWatchValidationError { ErrorText(error.message) }
        }
    }

    @ViewBuilder
    private var batteryRule: some View {
        let hasBattery = controller.power?.percent != nil
        Toggle("End at low battery", isOn: $controller.settings.batteryProtectionEnabled).disabled(!hasBattery)
        if hasBattery, controller.settings.batteryProtectionEnabled {
            TextField("Battery limit (percent)", value: $controller.settings.batteryLimit, format: .number)
            if let error = controller.settings.batteryValidationError { ErrorText(error.message) }
        }
    }

    /// Explains only the rules that are on.
    private var rulesNote: String {
        var text: [String] = []
        if controller.settings.endsWhenTaskExits {
            text.append("The task is the app or command you choose in the menu, for one session. If it leaves processes running in its group, the session waits for them. An exit doesn't show whether the work succeeded.")
        }
        if controller.settings.endsAfterLowActivity {
            text.append("Low activity counts after at least a minute above the rate. It covers the whole Mac, not one app or file, so it doesn't show whether a transfer finished. Sleep, missing measurements, a lost network and an endpoint that doesn't respond start the time again.")
        }
        if controller.power?.percent == nil { text.append("macOS reports no battery for this Mac.") }
        else if controller.settings.batteryProtectionEnabled { text.append("The battery limit applies only without a power adapter. The Mac can then sleep, and the session doesn't start again when power returns.") }
        return text.joined(separator: " ")
    }

    // MARK: Mouse

    @ViewBuilder
    private var mouse: some View {
        Section {
            TextField("Distance (points)", value: $controller.settings.jiggleDistance, format: .number)
            TextField("Interval (seconds)", value: $controller.settings.jiggleInterval, format: .number)
            if let error = controller.settings.jigglerValidationError { ErrorText(error.message) }
        } header: {
            Text("Movement")
        } footer: {
            Footnote("Moves the pointer by this distance and straight back. Never clicks, scrolls or types, and skips a cycle while the mouse is in use.")
        }
        Section {
            LabeledContent("Accessibility") {
                Label(hasAccessibility ? "Granted" : "Not granted",
                      systemImage: hasAccessibility ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(hasAccessibility ? .green : .orange)
            }
            LabeledContent("This copy") { Text(AppIdentity.bundlePath).textSelection(.enabled).lineLimit(2) }
            Button("Open Accessibility Settings…") { MouseJiggler.requestPermission() }
        } header: {
            Text("Permission")
        } footer: {
            Footnote("macOS grants Accessibility to one code identity. If the switch in System Settings is on but this shows Not granted, that entry belongs to another copy or an earlier build (ad hoc signatures change with every build): remove it with −, add this app again, then reopen this window. The code signature is in About.")
        }
    }

    // MARK: Keep Awake

    @ViewBuilder
    private var keepAwake: some View {
        Section {
            LabeledContent("System sleep") { Text("Idle sleep prevented during a session") }
            Toggle("Also keep the display awake", isOn: $controller.settings.keepDisplayAwake)
        } header: {
            Text("Sleep")
        } footer: {
            Footnote("By default only idle system sleep is prevented and the display may sleep. Closing the lid, choosing Sleep, screen lock and administrator policies still apply.")
        }
    }

    // MARK: Connectivity

    @ViewBuilder
    private var connectivity: some View {
        Section("Endpoint") {
            Picker("Preset", selection: presetBinding) {
                ForEach(EndpointPreset.allCases) { Text($0.title).tag($0) }
            }
            TextField("Endpoint", text: $controller.settings.endpoint, prompt: Text("https://example.com/health"))
                .disabled(EndpointPreset.matching(controller.settings.endpoint) != .custom)
            Picker("Method", selection: $controller.settings.method) {
                ForEach(HTTPMethod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            StatRow("Will contact", URL(string: controller.settings.endpoint)?.host())
        }
        Section {
            TextField("Check interval (seconds)", value: $controller.settings.probeInterval, format: .number)
            TextField("Timeout (seconds)", value: $controller.settings.timeout, format: .number)
            TextField("Response size limit (KB)", value: $controller.settings.bodyLimitKB, format: .number)
            if controller.settings.probeEnabled || !controller.settings.endpoint.isEmpty,
               let error = controller.settings.probeValidationError {
                ErrorText(error.message)
            }
        } header: {
            Text("Checks")
        } footer: {
            Footnote("Only HTTPS, standard certificate validation, redirects not followed, bounded and discarded response bodies, one request at a time. Nothing is requested until Connectivity is switched on and a session runs. A successful check does not prove that a VPN is connected.")
        }
    }

    // MARK: Network

    @ViewBuilder
    private var network: some View {
        Section {
            TextField("Sampling interval (seconds)", value: $controller.settings.monitorInterval, format: .number)
            if let error = controller.settings.monitorValidationError { ErrorText(error.message) }
        } header: {
            Text("Network Monitor")
        } footer: {
            Footnote("Passive: reads this Mac's interface byte counters. Sends no traffic and needs no endpoint.")
        }
        Section {
            Toggle("Watch upload activity", isOn: watchBinding(\.transferWatchUpload))
            Toggle("Watch download activity", isOn: watchBinding(\.transferWatchDownload))
            if !controller.settings.watchedDirections.isEmpty {
                TextField("Low below (KB/s)", value: $controller.settings.transferWatchThresholdKB, format: .number)
                TextField("For (minutes)", value: $controller.settings.transferWatchMinutes, format: .number)
                if let error = controller.settings.transferWatchValidationError { ErrorText(error.message) }
                if !controller.settings.networkMonitorEnabled { ErrorText("Transfer Watch needs Network Monitor, which is off.") }
                if !controller.settings.notificationsEnabled {
                    LabeledContent("Notifications are off") {
                        Button("Turn On") { controller.settings.notificationsEnabled = true }
                    }
                }
            }
        } header: {
            Text("Transfer Watch")
        } footer: {
            Footnote("Tells you when activity stops after at least a minute above this rate, and when it resumes. To end the session then, see General › Session Rules. " + TransferWatchDisplay.footnote)
        }
        Section {
            TextField("Test endpoint", text: $controller.settings.transferEndpoint, prompt: Text("https://your-server.example/testfile"))
            TextField("Response size limit (KB)", value: $controller.settings.transferResponseLimitKB, format: .number)
            TextField("Data budget (MB)", value: $controller.settings.transferBudgetMB, format: .number)
            TextField("Duration (seconds)", value: $controller.settings.transferDuration, format: .number)
            if !controller.settings.transferEndpoint.isEmpty, let error = controller.settings.transferValidationError {
                ErrorText(error.message)
            }
        } header: {
            Text("Transfer Test")
        } footer: {
            Footnote("Run manually from Session Report › Diagnostics. Use only an endpoint you are authorized to test. Requests run one at a time and stop at the data budget or duration. Uses the Connectivity timeout.")
        }
    }

    // MARK: About

    @ViewBuilder
    private var about: some View {
        Section {
            HStack(spacing: Brand.Space.l) {
                AppIconImage().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Awake & Online").font(.system(size: 17, weight: .semibold))
                    Text("More than a mouse jiggler.").foregroundStyle(.secondary)
                    Text(AppIdentity.version.map { "Version \($0)" } ?? "Development build").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, Brand.Space.xs)
            Link("awakeand.online", destination: URL(string: "https://awakeand.online")!)
        }
        Section("Build") {
            StatRow("App location", AppIdentity.bundlePath)
            StatRow("Code signature", AppIdentity.signing)
        }
        Section {
            Footnote("Local only: no accounts, telemetry, analytics or ads. Connectivity contacts only the endpoint shown in Settings › Connectivity, only while it is on during a session. Network Monitor reads byte counters and sends nothing. History stores counters and timestamps on this Mac.")
        } header: {
            Text("Privacy")
        }
    }

    // MARK: Bindings

    private var hasAccessibility: Bool { controller.jiggler.hasPermission }

    private func weekdayBinding(_ day: Int) -> Binding<Bool> {
        Binding {
            controller.settings.schedule.weekdays.contains(day)
        } set: { on in
            if on { controller.settings.schedule.weekdays.insert(day) } else { controller.settings.schedule.weekdays.remove(day) }
        }
    }

    private func minuteBinding(_ keyPath: WritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding {
            let minute = controller.settings[keyPath: keyPath]
            return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            controller.settings[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }

    /// Transfer Watch works on the Network Monitor's samples, so switching it on switches that on too.
    private func watchBinding(_ keyPath: WritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding {
            controller.settings[keyPath: keyPath]
        } set: { on in
            var settings = controller.settings
            settings[keyPath: keyPath] = on
            if on { settings.networkMonitorEnabled = true }
            controller.settings = settings
        }
    }

    /// Choosing a preset fills in its URL; Custom clears a preset URL for editing.
    private var presetBinding: Binding<EndpointPreset> {
        Binding {
            EndpointPreset.matching(controller.settings.endpoint)
        } set: { preset in
            if let url = preset.url {
                controller.settings.endpoint = url
            } else if EndpointPreset.matching(controller.settings.endpoint) != .custom {
                controller.settings.endpoint = ""
            }
        }
    }
}

/// The app's own icon (from the bundle), or the brand mark under `swift run`.
struct AppIconImage: View {
    var body: some View {
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") != nil {
            Image(nsImage: NSApp.applicationIconImage).resizable()
        } else {
            AppIconArtwork()
        }
    }
}
