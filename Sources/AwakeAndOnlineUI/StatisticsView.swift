import AppKit
import AwakeAndOnlineCore
import NetworkAwareness
import SwiftUI

/// Which pane to open, for "View Report" in the menu: the window can be open on another one.
@MainActor @Observable
public final class StatisticsNavigation {
    public static let shared = StatisticsNavigation()
    public var requested: StatisticsView.Pane?
}

/// The current (or last) session: a readable report, and three panes with the
/// technical figures. Live values refresh once per second, only while this window is open.
public struct StatisticsView: View {
    public enum Pane: String, CaseIterable, Identifiable, Sendable {
        case overview, connectivity, network, diagnostics
        public var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: "Report"
            case .connectivity: "Connectivity"
            case .network: "Network"
            case .diagnostics: "Diagnostics"
            }
        }

        var symbol: String {
            switch self {
            case .overview: "doc.text.magnifyingglass"
            case .connectivity: "dot.radiowaves.left.and.right"
            case .network: "arrow.up.arrow.down"
            case .diagnostics: "stethoscope"
            }
        }
    }

    @Bindable var controller: SessionController
    @State private var selection: Pane?
    private var pane: Pane { selection ?? .overview }
    @State private var includeNetworkDetails = false
    @State private var allSelected = false
    @State private var copied = false
    /// Live values tick once per second only while the window is visible.
    @State private var isVisible = false
    /// Shown while hidden, so a closed window doesn't redraw on every sample.
    @State private var frozen: Snapshot?

    private struct Snapshot {
        var session: SessionStatistics
        var network: NetworkMonitorStatistics
        var test: TransferTestStatistics
        var log: ConnectivityLog?
        var timeline: SessionTimeline?
        var watch: TransferWatch?
        var latest: (summary: SessionSummary, isRunning: Bool)?
    }

    private var live: Snapshot {
        Snapshot(session: controller.statistics, network: controller.network, test: controller.transferTest,
                 log: controller.connectivityLog, timeline: controller.timeline, watch: controller.transferWatch,
                 latest: pane == .overview ? controller.latestSession : nil)
    }

    public init(controller: SessionController, pane: Pane = .overview) {
        self.controller = controller
        _selection = State(initialValue: pane)
    }

    /// On the report pane, the toolbar copies the report; elsewhere, all figures.
    private var copiesReport: Bool { pane == .overview && controller.hasLatestSession }

    private var subtitle: String {
        if pane == .overview, controller.state == .stopped { return controller.hasLatestSession ? "Last session" : "" }
        return SessionDisplay.status(state: controller.state, started: controller.state != .stopped || controller.statistics.sessionStart != nil)
    }

    public var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .scrollContentBackground(.hidden).background(Brand.background)
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
        } detail: {
            TimelineView(.animation(minimumInterval: 1, paused: !isVisible)) { context in
                detail(now: context.date)
            }
            .navigationTitle(pane.title)
            .navigationSubtitle(subtitle)
        }
        .brandSurface()
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if copied {
                    Text("Copied").foregroundStyle(Brand.text2)
                } else if allSelected {
                    Text("\(copiesReport ? "Report" : "All statistics") selected · ⌘C to copy").foregroundStyle(Brand.text2)
                }
                if !copiesReport {
                    Toggle("Include network details", isOn: $includeNetworkDetails)
                        .toggleStyle(.checkbox)
                        .help("Include IP addresses and custom endpoint URLs in the copied report. Off: they are redacted.")
                }
                if copiesReport {
                    CopyReportMenu { controller.latestSession.map { SessionReport($0.summary, isRunning: $0.isRunning) } }
                } else {
                    Button("Copy Statistics", systemImage: "doc.on.doc", action: copyReport)
                        .labelStyle(.titleAndIcon)
                        .help("Copy a plain-text report of every section")
                }
            }
        }
        // Cmd+A selects the complete report (hidden; no visual change), then Cmd+C copies it.
        .background {
            Button("Select All") { allSelected = true }
                .keyboardShortcut("a")
                .hidden()
            Button("Copy", action: copyReport)
                .keyboardShortcut(allSelected ? KeyboardShortcut("c") : nil)
                .hidden()
        }
        .frame(minWidth: 600, minHeight: 400)
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .onChange(of: isVisible) { _, visible in frozen = visible ? nil : live }
        .onChange(of: StatisticsNavigation.shared.requested, initial: true) { _, requested in
            guard let requested else { return }
            selection = requested
            StatisticsNavigation.shared.requested = nil
        }
    }

    @ViewBuilder
    private func detail(now: Date) -> some View {
        let shown = frozen ?? live
        let s = shown.session
        if pane == .overview {
            if let latest = shown.latest {
                SessionReportView(summary: latest.summary, isRunning: latest.isRunning) { controller.rename(latest.summary.id, to: $0) }
                    .id(latest.summary.id)
            } else {
                EmptyStateView(title: "No session yet", symbol: "doc.text.magnifyingglass",
                               message: "Start a session from the menu bar. Its report appears here while it runs and stays after it ends.")
            }
        } else {
            Form {
                switch pane {
                case .overview: EmptyView()
                case .connectivity: connectivity(s, shown.log, now: now)
                case .network: network(s, shown.network, shown.watch, now: now)
                case .diagnostics: diagnostics(s, shown.test, now: now)
                }
            }
            .formStyle(CardFormStyle())
        }
    }

    // MARK: Connectivity

    @ViewBuilder
    private func connectivity(_ s: SessionStatistics, _ log: ConnectivityLog?, now: Date) -> some View {
        Section {
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    ConnectivitySymbol(status: controller.connectivity)
                    Text(controller.connectivity.title)
                }
            }
            StatRow("Endpoint", controller.settings.probeEnabled ? controller.settings.endpoint : nil)
            StatRow("Last successful check", s.lastSuccessAt.map { $0.formatted(date: .omitted, time: .standard) })
            StatRow("Last result", s.lastOutcome?.description)
        } header: {
            Text("Endpoint")
        } footer: {
            Footnote("Reachable means the endpoint returned an HTTP response. It does not show that a VPN is connected or that traffic is encrypted.")
        }
        if let log {
            ConnectivityLogRows(log: log, completedChecks: s.completedCount, sessionLength: s.elapsed(at: now),
                                ongoingSince: s.timeline.ongoingSince)
        }
        Section {
            StatRow("Successful checks", "\(s.successCount)")
            StatRow("Failed: HTTP error or other response", log.map { "\(s.failureCount - $0.unansweredChecks)" })
            StatRow("Failed: no response", log.map { "\($0.unansweredChecks)" })
            StatRow("Cancelled checks", "\(s.cancelledCount)")
            StatRow("Availability", s.availability.map(StatFormat.percent))
        } header: {
            Text("Checks")
        } footer: {
            Footnote(ConnectivityDisplay.availabilityNote)
        }
        Section("Response time") {
            StatRow("Last response time", s.lastResponseTime.map(StatFormat.responseTime))
            StatRow("Average response time", s.averageResponseTime.map(StatFormat.responseTime))
            StatRow("Minimum / maximum", pair(s.minResponseTime, s.maxResponseTime, StatFormat.responseTime))
        }
    }

    // MARK: Network

    @ViewBuilder
    private func network(_ s: SessionStatistics, _ n: NetworkMonitorStatistics, _ watch: TransferWatch?, now: Date) -> some View {
        let measured = n.sampleCount > 1
        let listed = n.sortedInterfaces.filter { $0.kind != .loopback }
        Section {
            StatRow("Sent", StatFormat.bytes(s.bytesSent))
            StatRow("Received", StatFormat.bytes(s.bytesReceived))
            StatRow("Total", StatFormat.bytes(s.totalBytes))
            StatRow("Last check", s.lastRequestBytes.map(StatFormat.bytes))
            StatRow("Average send / receive rate", pair(s.uploadRate(at: now), s.downloadRate(at: now), StatFormat.rate))
        } header: {
            Text("Application HTTP transfer")
        } footer: {
            Footnote("Only this app's connectivity checks (HTTP headers and bodies, from URLSession metrics). Rates use active (unpaused) time.")
        }
        Section {
            Toggle("Network Monitor", isOn: $controller.settings.networkMonitorEnabled)
            StatRow("Status", monitorStatus)
            StatRow("Downloaded", measured ? StatFormat.bytes(Int64(clamping: n.bytesIn)) : nil)
            StatRow("Uploaded", measured ? StatFormat.bytes(Int64(clamping: n.bytesOut)) : nil)
            StatRow("Combined", measured ? StatFormat.bytes(Int64(clamping: n.bytesIn &+ n.bytesOut)) : nil)
            StatRow("Current download / upload", pair(n.currentInRate, n.currentOutRate, StatFormat.rate))
            StatRow("Average download / upload", pair(n.averageInRate, n.averageOutRate, StatFormat.rate))
            StatRow("Peak download / upload", pair(n.peakInRate, n.peakOutRate, StatFormat.rate))
            StatRow("Counter resets", "\(n.counterResets)")
                .help("An interface was created again, or its counter started over. That sampling interval counts as 0.")
            interfaceRows(listed.filter(\.countsTowardTotal))
        } header: {
            Text("Mac network transfer · physical and other interfaces")
        } footer: {
            Footnote("All apps on this Mac, from interface byte counters. No packets are captured and no traffic is sent. Counting starts at the first sample and pauses with the session. — means not measured yet.")
        }
        if let watch {
            Section {
                ForEach(watch.directions) { direction in
                    TransferWatchState(watch: watch, direction: direction, sessionEnd: s.sessionEnd, isMonitoring: controller.isMonitoring)
                }
                TransferWatchRows(log: watch.summary)
            } header: {
                Text("Transfer Watch")
            } footer: {
                Footnote(TransferWatchDisplay.footnote)
            }
        }
        Section {
            let tunnels = listed.filter { !$0.countsTowardTotal }
            if tunnels.isEmpty {
                Text("No tunnel or bridge interfaces seen.").foregroundStyle(Brand.text2)
            }
            interfaceRows(tunnels)
        } header: {
            Text("Tunnel and bridge interfaces · not in totals")
        } footer: {
            Footnote("Tunnel and bridge traffic usually also crosses a physical interface, so it is listed separately and not added to the totals. macOS creates tunnel interfaces for its own services: one is not proof of an active VPN.")
        }
    }

    @ViewBuilder
    private func interfaceRows(_ items: [InterfaceTraffic]) -> some View {
        ForEach(items) { i in
            StatRow(interfaceLabel(i), "↓ \(StatFormat.bytes(Int64(clamping: i.bytesIn)))  ↑ \(StatFormat.bytes(Int64(clamping: i.bytesOut)))"
                + (i.inRate.map { "  ·  \(StatFormat.rate($0)) / \(StatFormat.rate(i.outRate ?? 0))" } ?? ""))
        }
    }

    private func interfaceLabel(_ i: InterfaceTraffic) -> String {
        var label = i.name
        if !i.isPresent { label += " (removed)" } else if !i.isUp { label += " (down)" }
        return label
    }

    private var monitorStatus: String {
        controller.isMonitoring ? "Sampling every \(StatFormat.duration(controller.settings.monitorInterval))"
            : (controller.settings.networkMonitorEnabled ? "Waiting for a running session" : "Off")
    }

    // MARK: Diagnostics

    @ViewBuilder
    private func diagnostics(_ s: SessionStatistics, _ t: TransferTestStatistics, now: Date) -> some View {
        let started = s.sessionStart != nil
        Section("Session") {
            StatRow("Started", s.sessionStart.map { $0.formatted(date: .abbreviated, time: .standard) })
            StatRow("Elapsed", started ? SessionDisplay.clock(s.elapsed(at: now)) : nil)
            StatRow("Remaining", controller.endsAt.map { StatFormat.duration($0.timeIntervalSince(now)) })
            StatRow("Paused", started ? StatFormat.duration(s.paused.total(at: s.sessionEnd ?? now)) : nil)
            StatRow("Keep Awake held", started ? StatFormat.duration(s.keepAwake.total(at: s.sessionEnd ?? now)) : nil)
            StatRow("Power assertion", controller.keepAwakeHeld.summary)
        }
        Section {
            StatRow("Network changes", "\(s.networkChanges)")
            StatRow("Route", s.classification?.classification.summary)
            StatRow("Interface", s.lastInterface)
            StatRow("Local address", s.lastObservation?.localAddress.map { addr in
                "\(addr)" + (s.lastObservation?.localPort.map { " port \($0)" } ?? "")
            })
            StatRow("Remote address", s.lastObservation?.remoteAddress.map { addr in
                "\(addr)" + (s.lastObservation?.remotePort.map { " port \($0)" } ?? "")
            })
            if let o = s.lastObservation {
                StatRow("Connection", o.isReusedConnection ? "Kept from an earlier check" : "New for this check")
                StatRow("DNS / TCP / TLS", o.timings.connecting)
                StatRow("First byte after", o.timings.firstByte.map(StatFormat.responseTime))
            }
            if let notes = s.classification?.notes, !notes.isEmpty {
                StatRow("Notes", notes.joined(separator: " "))
            }
        } header: {
            Text("Connection diagnostics")
        } footer: {
            Footnote((s.lastObservation == nil ? "" : "The times are from the last check that reached the network. A kept connection has no DNS, TCP or TLS step. ") + "Route: best guess for this app's last check only, from the local address and interface list. A tunnel interface is not proof of an active VPN or of encryption, and other apps may be routed differently (split tunnel, per-app VPN, proxies).")
        }
        Section("Mouse Jiggler") {
            StatRow("Accessibility", controller.jiggler.hasPermission ? "Granted" : "Not granted")
            StatRow("Last attempt", s.lastMouseAttemptAt.map { $0.formatted(date: .omitted, time: .standard) })
            StatRow("Completed cycles", "\(s.mouseCycles)")
            StatRow("Skipped attempts", "\(s.mouseSkipped)")
            StatRow("Last skip reason", s.lastMouseSkip?.summary)
        }
        Section {
            StatRow("Status", t.isRunning ? "Running" : t.stopReason?.description)
            StatRow("Requests", "\(t.requests)")
            StatRow("Downloaded", StatFormat.bytes(t.bytesReceived))
            StatRow("Uploaded", StatFormat.bytes(t.bytesSent))
            StatRow("Budget left", t.remainingBudget.map(StatFormat.bytes))
            StatRow("Elapsed", t.startedAt == nil ? nil : StatFormat.duration(t.elapsed(at: now)))
            StatRow("Average download rate", t.downloadRate(at: now).map(StatFormat.rate))
            HStack {
                if let error = controller.settings.transferValidationError {
                    Text(error.message).font(.system(size: 11)).foregroundStyle(Brand.text2)
                }
                Spacer()
                if t.isRunning {
                    Button("Stop Transfer Test") { controller.stopTransferTest() }
                } else {
                    Button("Run Transfer Test") { controller.startTransferTest() }
                        .disabled(controller.settings.transferValidationError != nil)
                }
            }
        } header: {
            Text("Transfer Test")
        } footer: {
            Footnote("Manual and bounded: stops at the data budget or duration set in Settings › Network. Counted separately from Connectivity.")
        }
    }

    // MARK: Copy

    private func copyReport() {
        if copiesReport, let latest = controller.latestSession {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(SessionReport(latest.summary, isRunning: latest.isRunning).text, forType: .string)
            return confirmCopy()
        }
        let c = controller
        let context = StatisticsReport.Context(
            sessionStatus: SessionDisplay.status(state: c.state, started: c.statistics.sessionStart != nil), sessionName: c.sessionName,
            endsAt: c.endsAt, keepAwakeHeld: c.keepAwakeHeld, connectivity: c.connectivity,
            endpoint: c.settings.probeEnabled ? c.settings.endpoint : nil,
            transferEndpoint: c.settings.transferEndpoint,
            monitorStatus: monitorStatus, hasAccessibility: c.jiggler.hasPermission,
            connectivityLog: c.connectivityLog, timeline: c.timeline, transferWatch: c.transferWatch)
        let version = AppIdentity.version ?? "development build"
        let report = StatisticsReport.make(context, stats: c.statistics, network: c.network, test: c.transferTest,
                                           now: .now, appVersion: version,
                                           osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                                           includeNetworkDetails: includeNetworkDetails)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        confirmCopy()
    }

    private func confirmCopy() {
        allSelected = false
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func pair(_ a: Double?, _ b: Double?, _ format: (Double) -> String) -> String? {
        guard let a, let b else { return nil }
        return "\(format(a)) / \(format(b))"
    }
}
