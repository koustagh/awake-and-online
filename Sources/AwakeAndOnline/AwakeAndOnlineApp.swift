import AppKit
import AwakeAndOnlineCore
import AwakeAndOnlineUI
import NetworkAwareness
import SwiftUI
import UserNotifications

@main
enum Main {
    static func main() {
        if let status = CommandLineTool.run() { exit(status) }
        AwakeAndOnlineApp.main()
    }
}

struct AwakeAndOnlineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.dismissWindow) private var dismissWindow
    private let store = SettingsStore()

    var body: some Scene {
        MenuBarExtra {
            MenuView(controller: appDelegate.controller)
        } label: {
            if let minutes = appDelegate.controller.minutesLeft { Text(SessionDisplay.menuBarTime(minutes)) }
            Image(nsImage: MenuBarIcon.image(BrandMark.Variant(appDelegate.controller)))
                .accessibilityLabel("Awake & Online, " + SessionDisplay.title(state: appDelegate.controller.state,
                                                                             origin: appDelegate.controller.origin)
                    + (BrandMark.Variant(appDelegate.controller) == .problem ? ", last check got no response" : ""))
        }
        .menuBarExtraStyle(.window)

        Window("Session Report", id: "statistics") {
            StatisticsView(controller: appDelegate.controller)
        }
        .defaultSize(width: 860, height: 740)
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { _, context in fitted(860, 740, context) }
        .defaultLaunchBehavior(.suppressed)

        Window("History", id: "history") {
            HistoryView(controller: appDelegate.controller)
        }
        .defaultSize(width: 980, height: 780)
        .windowResizability(.contentMinSize)
        .defaultWindowPlacement { _, context in fitted(980, 780, context) }
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(controller: appDelegate.controller)
        }

        // Shown once, at the first launch; closing it any way counts as seen.
        Window("Welcome to Awake & Online", id: "welcome") {
            WelcomeView(controller: appDelegate.controller) { dismissWindow(id: "welcome") }
                .onAppear { NSApp.activate() }
                .onDisappear { store.welcomeShown = true }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(store.welcomeShown ? .suppressed : .presented)
    }

    /// Default size, shrunk to fit the visible screen area of small displays.
    private func fitted(_ width: CGFloat, _ height: CGFloat, _ context: WindowPlacementContext) -> WindowPlacement {
        let visible = context.defaultDisplay.visibleRect.size
        return WindowPlacement(size: CGSize(width: min(width, visible.width - 40), height: min(height, visible.height - 40)))
    }
}

/// Menu bar template images, one per state (shape, not colour, tells them apart).
@MainActor
enum MenuBarIcon {
    private static let running = BrandMark.menuBarImage(.running)
    private static let stopped = BrandMark.menuBarImage(.stopped)
    private static let paused = BrandMark.menuBarImage(.paused)

    private static let problem = BrandMark.menuBarImage(.problem)

    static func image(_ variant: BrandMark.Variant) -> NSImage {
        switch variant {
        case .running: running
        case .stopped: stopped
        case .paused: paused
        case .problem: problem
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let controller = SessionController(notifier: SystemNotifier())
    private let pathObserver = PathObserver()
    private let powerObserver = PowerObserver()
    private var controlPort: ControlPort?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only (also when launched via `swift run`, without Info.plist).
        NSApp.setActivationPolicy(.accessory)

        // Network changes only drop pooled connections; nothing is contacted here.
        pathObserver.start { [weak self] summary in
            Task { @MainActor in self?.controller.networkPathChanged(summary) }
        }

        // Before the schedule: battery protection may keep a session from starting.
        powerObserver.start { [weak self] status in self?.controller.powerChanged(status) }

        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, SuspendReason, Bool)] = [
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive, false),
        ]
        observers = events.map { name, reason, suspend in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if suspend { self?.controller.suspend(reason) } else {
                        // The charge from before a sleep is out of date.
                        self?.controller.powerChanged(PowerObserver.current())
                        self?.controller.resume(reason)
                    }
                }
            }
        }
        // The display can turn off while the Mac stays awake; the report says so.
        controller.displayChanged(isOn: CGDisplayIsAsleep(CGMainDisplayID()) == 0)
        for (name, isOn) in [(NSWorkspace.screensDidSleepNotification, false), (NSWorkspace.screensDidWakeNotification, true)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.displayChanged(isOn: isOn) }
            })
        }
        // Wall-clock changes (manual time change, time zone, midnight): re-check timers and schedule.
        let local = NotificationCenter.default
        for name in [Notification.Name.NSSystemClockDidChange, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            observers.append(local.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.controller.calendar = .current
                    self?.controller.clockChanged()
                }
            })
        }
        // Returning from System Settings: pick up a newly granted Accessibility permission.
        observers.append(local.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.controller.jiggler.refreshPermission() }
        })

        if AppIdentity.isAppBundle { UNUserNotificationCenter.current().delegate = self }
        // Last: a request from the command line tool must find everything above in place.
        defer { controlPort = ControlPort { [controller] in controller.handle($0) } }
        // Opt-in schedule only; a launch never resumes a manual session.
        controller.evaluateSchedule()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    func applicationWillTerminate(_ notification: Notification) {
        controlPort?.close()
        controller.stopTransferTest()
        controller.stop(reason: .quit)  // releases the power assertion, stops jiggler and monitor, cancels requests
        pathObserver.cancel()
        powerObserver.cancel()
    }
}
