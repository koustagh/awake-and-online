import Foundation
import NetworkAwareness

public extension ConnectionClassification {
    /// Human-readable classification, shared by the Statistics window and the report.
    var summary: String {
        switch self {
        case .tunnelInterface(let name): "Tunnel interface (\(name))"
        case .nonTunnelInterface(let name): "Non-tunnel interface (\(name))"
        case .proxy: "Proxy connection"
        case .unknown(let reason): "Unknown: " + reason.summary
        }
    }
}

public extension ConnectionClassification.UnknownReason {
    var summary: String {
        switch self {
        case .noConnectionMetrics: "no connection metrics"
        case .noLocalAddress: "no local address"
        case .loopback: "loopback"
        case .addressNotOnAnyInterface(let a): "\(a) is not on any interface"
        case .ambiguousInterfaces(let names): "ambiguous (\(names.joined(separator: ", ")))"
        }
    }
}

public extension SessionController.KeepAwakeHold? {
    /// Shared by the Statistics window and the report.
    var summary: String {
        switch self {
        case .systemSleep: "Held: prevents idle system sleep"
        case .systemAndDisplaySleep: "Held: prevents idle system and display sleep"
        case nil: "Not held"
        }
    }
}

/// Plain-text snapshot of every Statistics section, generated on demand.
/// By default IP addresses, custom endpoints and URL parameters are redacted;
/// preset endpoints are shown by name. User info in URLs is never included.
public struct StatisticsReport {
    /// Session-level values the report needs besides the three statistics structs.
    public struct Context {
        public var sessionStatus: String
        public var sessionName: String?
        public var endsAt: Date?
        public var keepAwakeHeld: SessionController.KeepAwakeHold?
        public var connectivity: ConnectivityStatus
        public var endpoint: String?
        public var transferEndpoint: String?
        public var monitorStatus: String
        public var hasAccessibility: Bool
        public var connectivityLog: ConnectivityLog?
        public var timeline: SessionTimeline?
        public var transferWatch: TransferWatch?

        public init(sessionStatus: String, sessionName: String? = nil, endsAt: Date? = nil, keepAwakeHeld: SessionController.KeepAwakeHold? = nil,
                    connectivity: ConnectivityStatus = .off, endpoint: String? = nil, transferEndpoint: String? = nil,
                    monitorStatus: String = "Off", hasAccessibility: Bool = false,
                    connectivityLog: ConnectivityLog? = nil, timeline: SessionTimeline? = nil,
                    transferWatch: TransferWatch? = nil) {
            self.sessionStatus = sessionStatus
            self.sessionName = sessionName
            self.endsAt = endsAt
            self.keepAwakeHeld = keepAwakeHeld
            self.connectivity = connectivity
            self.endpoint = endpoint
            self.transferEndpoint = transferEndpoint
            self.monitorStatus = monitorStatus
            self.hasAccessibility = hasAccessibility
            self.connectivityLog = connectivityLog
            self.timeline = timeline
            self.transferWatch = transferWatch
        }
    }

    public static let redacted = "[redacted]"

    public static func make(_ c: Context, stats s: SessionStatistics, network n: NetworkMonitorStatistics,
                            test t: TransferTestStatistics, now: Date, appVersion: String, osVersion: String,
                            includeNetworkDetails: Bool) -> String {
        var lines: [String] = []
        func section(_ title: String) { lines.append(""); lines.append(title.uppercased()) }
        func row(_ label: String, _ value: String?) { lines.append("\(label): \(value ?? "—")") }
        let started = s.sessionStart != nil
        let iso = ISO8601DateFormatter()

        lines.append("Awake & Online Statistics")
        row("App version", appVersion)
        row("macOS", osVersion)
        row("Report time", iso.string(from: now))
        row("Network details", includeNetworkDetails ? "included" : "redacted")

        section("Overview")
        row("Session", c.sessionStatus)
        row("Name", c.sessionName)
        row("Started", s.sessionStart.map(iso.string))
        row("Elapsed", started ? StatFormat.duration(s.elapsed(at: now)) : nil)
        row("Remaining", c.endsAt.map { StatFormat.duration($0.timeIntervalSince(now)) })
        row("Paused", started ? StatFormat.duration(s.paused.total(at: s.sessionEnd ?? now)) : nil)
        row("Keep Awake held", started ? StatFormat.duration(s.keepAwake.total(at: s.sessionEnd ?? now)) : nil)
        row("Power assertion", c.keepAwakeHeld.summary)
        row("Mouse movement cycles", "\(s.mouseCycles)")

        section("Connectivity")
        row("Status", c.connectivity.title)
        row("Endpoint", c.endpoint.map { endpoint($0, include: includeNetworkDetails) })
        row("Successful checks", "\(s.successCount)")
        row("Failed checks", "\(s.failureCount)")
        row("Failed with an HTTP response", c.connectivityLog.map { "\(s.failureCount - $0.unansweredChecks)" })
        row("Failed without a response", c.connectivityLog.map { "\($0.unansweredChecks)" })
        row("Cancelled checks", "\(s.cancelledCount)")
        row("Availability", s.availability.map(StatFormat.percent))
        row("Availability counts", "successful responses (HTTP 2xx)")
        row("Last successful check", s.lastSuccessAt.map(iso.string))
        row("Last result", s.lastOutcome?.description)
        row("Last response time", s.lastResponseTime.map(StatFormat.responseTime))
        row("Average response time", s.averageResponseTime.map(StatFormat.responseTime))
        row("Minimum response time", s.minResponseTime.map(StatFormat.responseTime))
        row("Maximum response time", s.maxResponseTime.map(StatFormat.responseTime))

        section("Interruptions and Monitoring Gaps")
        let log = c.connectivityLog, display = ConnectivityDisplay { date, _ in iso.string(from: date) }
        let since = s.timeline.ongoingSince
        row("Check interval", log.map { StatFormat.seconds($0.checkInterval) })
        row("Longest unreachable period", display.longest(log, completedChecks: s.completedCount, ongoingSince: since))
        row("Interruptions observed", log.map { "\($0.interruptionCount)" })
        for i in log?.interruptions ?? [] {
            let ongoing = i.firstFailure == since
            lines.append("- \(display.title(i, ongoing: ongoing)). \(display.detail(i, ongoing: ongoing)). \(ConnectivityDisplay.network(i))")
        }
        row("Periods without checks", log.map { "\($0.gapCount)" })
        row("Time without checks", log.map { ConnectivityDisplay.duration($0.unmonitoredDuration) })
        for gap in log?.gaps ?? [] { lines.append("- \(gap.cause.title): \(display.range(gap))") }

        section("Session Timeline")
        row("Observed", c.timeline.map(\.summary).flatMap { $0.isEmpty ? nil : $0 })
        if let dropped = c.timeline?.droppedEvents, dropped > 0 { row("Events not kept", "\(dropped)") }
        for event in c.timeline?.events ?? [] { lines.append("- \(iso.string(from: c.timeline!.date(event.offset))): \(event.title)") }

        section("Application Network Usage")
        row("Sent", StatFormat.bytes(s.bytesSent))
        row("Received", StatFormat.bytes(s.bytesReceived))
        row("Total", StatFormat.bytes(s.totalBytes))
        row("Last check", s.lastRequestBytes.map(StatFormat.bytes))
        row("Average send rate", s.uploadRate(at: now).map(StatFormat.rate))
        row("Average receive rate", s.downloadRate(at: now).map(StatFormat.rate))

        section("Connection Diagnostics")
        row("Network changes", "\(s.networkChanges)")
        row("Route", s.classification?.classification.summary)
        row("Interface", s.lastInterface)
        let o = s.lastObservation
        row("Local address", o?.localAddress.map { "\($0)" + (o?.localPort.map { " port \($0)" } ?? "") })
        row("Remote address", o?.remoteAddress.map { "\($0)" + (o?.remotePort.map { " port \($0)" } ?? "") })
        row("Connection", o.map { $0.isReusedConnection ? "kept from an earlier check" : "new for this check" })
        row("DNS / TCP / TLS", o?.timings.connecting)
        row("First byte after", o?.timings.firstByte.map(StatFormat.responseTime))
        if let notes = s.classification?.notes, !notes.isEmpty { row("Notes", notes.joined(separator: " ")) }

        section("Mouse Jiggler")
        row("Accessibility", c.hasAccessibility ? "Granted" : "Not granted")
        row("Last attempt", s.lastMouseAttemptAt.map(iso.string))
        row("Completed cycles", "\(s.mouseCycles)")
        row("Skipped attempts", "\(s.mouseSkipped)")
        row("Last skip reason", s.lastMouseSkip?.summary)

        section("Transfer Test")
        row("Endpoint", t.plan.map { endpoint($0.url.absoluteString, include: includeNetworkDetails) }
            ?? c.transferEndpoint.flatMap { $0.isEmpty ? nil : endpoint($0, include: includeNetworkDetails) })
        row("Status", t.isRunning ? "Running" : t.stopReason?.description)
        row("Requests", "\(t.requests)")
        row("Downloaded", StatFormat.bytes(t.bytesReceived))
        row("Uploaded", StatFormat.bytes(t.bytesSent))
        row("Budget left", t.remainingBudget.map(StatFormat.bytes))
        row("Elapsed", t.startedAt == nil ? nil : StatFormat.duration(t.elapsed(at: now)))
        row("Average download rate", t.downloadRate(at: now).map(StatFormat.rate))

        section("System Network Usage")
        let measured = n.sampleCount > 1
        row("Monitor", c.monitorStatus)
        row("Downloaded", measured ? StatFormat.bytes(Int64(clamping: n.bytesIn)) : nil)
        row("Uploaded", measured ? StatFormat.bytes(Int64(clamping: n.bytesOut)) : nil)
        row("Combined", measured ? StatFormat.bytes(Int64(clamping: n.bytesIn &+ n.bytesOut)) : nil)
        row("Current download / upload", pair(n.currentInRate, n.currentOutRate))
        row("Average download / upload", pair(n.averageInRate, n.averageOutRate))
        row("Peak download / upload", pair(n.peakInRate, n.peakOutRate))
        row("Counter resets", "\(n.counterResets)")

        if let watch = c.transferWatch {
            section("Transfer Watch (all traffic of this Mac)")
            row("Low activity", "below \(watch.thresholdKB) KB/s for \(watch.inactivityMinutes) min")
            for direction in watch.directions {
                let ended = s.sessionEnd.map { TransferWatchDisplay.result(watch.summary, direction, end: $0, time: iso.string) }
                row(direction.title, ended.map { r in [r.title, r.detail].compactMap(\.self).joined(separator: ". ") }
                    ?? TransferWatchDisplay.status(watch, direction, time: iso.string))
            }
            for period in watch.summary.periods {
                lines.append("- " + ([TransferWatchDisplay.title(period, time: iso.string), TransferWatchDisplay.context(period)] as [String?])
                    .compactMap(\.self).joined(separator: ". "))
            }
            for recovery in watch.summary.recoveries ?? [] { lines.append("- " + TransferWatchDisplay.sequence(recovery, time: iso.string)) }
        }

        let listed = n.sortedInterfaces.filter { $0.kind != .loopback }
        for (title, items) in [("Interfaces (in totals)", listed.filter(\.countsTowardTotal)),
                               ("Tunnel and bridge interfaces (not in totals)", listed.filter { !$0.countsTowardTotal })] {
            section(title)
            if items.isEmpty { lines.append("—") }
            for i in items {
                let state = !i.isPresent ? " (removed)" : (!i.isUp ? " (down)" : "")
                lines.append("\(i.name)\(state): ↓ \(StatFormat.bytes(Int64(clamping: i.bytesIn))) ↑ \(StatFormat.bytes(Int64(clamping: i.bytesOut)))"
                    + ", current " + (pair(i.inRate, i.outRate) ?? "—")
                    + ", peak " + (pair(i.peakInRate, i.peakOutRate) ?? "—"))
            }
        }

        let text = lines.joined(separator: "\n") + "\n"
        return includeNetworkDetails ? text : redactIPAddresses(text)
    }

    private static func pair(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        return "\(StatFormat.rate(a)) / \(StatFormat.rate(b))"
    }

    /// Presets by name. A custom endpoint is redacted unless details are included;
    /// even then, user info is dropped and query/fragment values are redacted.
    static func endpoint(_ text: String, include: Bool) -> String {
        let preset = EndpointPreset.matching(text)
        if preset != .custom { return preset.title }
        guard include else { return "Custom endpoint \(redacted)" }
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return redacted }
        parts.user = nil
        parts.password = nil
        parts.queryItems = parts.queryItems?.map { URLQueryItem(name: $0.name, value: $0.value == nil ? nil : redacted) }
        if parts.fragment != nil { parts.fragment = redacted }
        return parts.string ?? redacted
    }

    /// Replaces every token that parses as an IPv4 or IPv6 address.
    static func redactIPAddresses(_ text: String) -> String {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;()[]\"'"))
        var result = ""
        var token = ""
        func flush() {
            // Also catch an address followed by sentence punctuation ("… 10.0.0.2.").
            var core = token, tail = ""
            while IPAddress(string: core) == nil, let last = core.last, last == "." || last == ":" {
                tail = String(last) + tail
                core.removeLast()
            }
            result += IPAddress(string: core) != nil ? redacted + tail : token
            token = ""
        }
        for scalar in text.unicodeScalars {
            if separators.contains(scalar) {
                flush()
                result.unicodeScalars.append(scalar)
            } else {
                token.unicodeScalars.append(scalar)
            }
        }
        flush()
        return result
    }
}

public extension ConnectionTimings {
    /// "12 ms / 18 ms / 24 ms"; nil when no step is known, — for a single unknown one.
    var connecting: String? {
        guard domainLookup != nil || tcp != nil || tls != nil else { return nil }
        return [domainLookup, tcp, tls].map { $0.map(StatFormat.responseTime) ?? "—" }.joined(separator: " / ")
    }
}
