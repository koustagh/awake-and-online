import Foundation

/// A part of a session worth looking at. Observations that overlap in time, such as unanswered
/// checks and a drop in traffic, form one issue but stay listed one by one: nothing says that
/// one caused the other.
public struct SessionIssue: Equatable, Sendable, Identifiable {
    public struct Observation: Equatable, Sendable {
        public enum Kind: Sendable { case unanswered, httpErrors, noNetwork, asleep, gap, lowActivity, endedUnexpectedly, lowBattery, commandFailed }
        public var kind: Kind
        /// Seconds since the start of the session.
        public var start: TimeInterval
        public var end: TimeInterval
        /// False when no recovery was seen; `end` is then the last thing that was.
        public var recovered: Bool
        public var title: String
    }

    public var id: Int
    public var observations: [Observation]

    public var start: TimeInterval { observations.map(\.start).min() ?? 0 }
    public var end: TimeInterval { observations.map(\.end).max() ?? 0 }
    public var recovery: TimeInterval? { observations.allSatisfy(\.recovered) ? end : nil }
    public var title: String {
        observations.count > 1 ? "\(observations[0].title), and \(observations.count - 1) more" : observations.first?.title ?? ""
    }

    /// The issue with its recovery and some time around it.
    public func range(in timeline: SessionTimeline) -> ClosedRange<TimeInterval> {
        let margin = max(120, (end - start) * 0.3)
        return timeline.clamped(max(0, start - margin), min(max(1, timeline.length), end + margin))
    }

    /// In order of time. Empty for sessions without a recorded course.
    public static func find(in s: SessionSummary) -> [SessionIssue] {
        guard let timeline = s.timeline, timeline.length >= 1 else { return [] }
        var found: [Observation] = []
        func add(_ kind: Observation.Kind, _ start: TimeInterval, _ end: TimeInterval, _ recovered: Bool, _ title: String) {
            let start = min(timeline.length, max(0, start))
            found.append(Observation(kind: kind, start: start, end: min(timeline.length, max(start, end)), recovered: recovered, title: title))
        }
        for i in s.connectivityLog?.interruptions ?? [] {
            add(.unanswered, timeline.offset(of: i.firstFailure), timeline.offset(of: i.nextResponse ?? i.lastFailure), i.nextResponse != nil,
                i.failedChecks == 1 ? "1 check \(ConnectivityDisplay.verb(i))" : "\(i.failedChecks) checks got no response")
        }
        for (n, event) in timeline.events.enumerated() {
            let kind: Observation.Kind
            switch event.kind {
            case .networkLost: kind = .noNetwork
            case .httpErrors: kind = .httpErrors
            // Without Keep Awake, sleep is what the user asked for.
            case .sleep where s.modules.contains("Keep Awake"): kind = .asleep
            default: continue
            }
            let end = timeline.events.dropFirst(n + 1).first { $0.kind == SessionReport.ends[event.kind] }
            add(kind, event.offset, end?.offset ?? event.offset, end != nil, event.title)
        }
        for gap in s.connectivityLog?.gaps ?? [] where gap.cause == .unknown {
            add(.gap, timeline.offset(of: gap.start), timeline.offset(of: gap.end), true, "Monitoring gap, cause unknown")
        }
        var recoveries = s.transferWatch?.recoveries ?? []
        for period in s.transferWatch?.periods ?? [] {
            // Auto-Stop waited for this one.
            if s.endedBecauseOfLowActivity, !period.resumed, abs(s.end.timeIntervalSince(period.end)) < 60 { continue }
            var title = "\(period.direction.title) activity fell"
            // The same silence, not a second observation.
            if let n = recoveries.firstIndex(where: { $0.direction == period.direction && $0.end >= period.start && $0.response <= period.end }) {
                recoveries.remove(at: n)
                title = "\(period.direction.title) activity stayed low after the endpoint responded"
            }
            add(.lowActivity, timeline.offset(of: period.start), timeline.offset(of: period.end), period.resumed, title)
        }
        for r in recoveries {
            add(.lowActivity, timeline.offset(of: r.response), timeline.offset(of: r.end), r.resumed, "\(r.direction.title) activity stayed low after the endpoint responded")
        }
        if let end = s.automaticEnd, end.kind == .lowBattery { add(.lowBattery, timeline.length, timeline.length, false, end.title) }
        if let task = s.task, task.endedBadly, let exited = task.exitedAt, let result = TaskDisplay.result(task) {
            add(.commandFailed, timeline.offset(of: exited), timeline.offset(of: exited), false, "\(task.name): \(result.lowercasedFirst)")
        }
        if s.isIncomplete == true { add(.endedUnexpectedly, timeline.length, timeline.length, false, "Ended unexpectedly") }

        var issues: [SessionIssue] = []
        for observation in found.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if let last = issues.last, observation.start <= last.end + 60 {
                issues[issues.count - 1].observations.append(observation)
            } else {
                issues.append(SessionIssue(id: issues.count, observations: [observation]))
            }
        }
        return issues
    }
}

public extension SessionTimeline {
    /// Place of a wall-clock time on the axis, kept inside the session.
    func offset(of date: Date) -> TimeInterval { min(length, max(0, date.timeIntervalSince(start))) }

    /// The stored check whose response came at `offset`, if single checks were kept.
    func check(endingAt offset: TimeInterval) -> TimelineCheck? {
        checks.first { abs($0.offset + $0.duration - offset) <= 1.5 }
    }

    /// Everything that was recorded about one moment. Pure: it only reads.
    func evidence(at offset: TimeInterval, cells: [TimelineCell]) -> TimelineEvidence? {
        guard !buckets.isEmpty, cells.count == buckets.count else { return nil }
        let index = min(buckets.count - 1, max(0, Int(offset / bucketLength))), b = buckets[index], cell = cells[index]
        let step = StatFormat.compactDuration(bucketLength)
        var notes: [String] = []
        var endpoint: String?, check: TimelineCheck?, state = cell.endpoint
        if hasChecks {
            // The latest check that had begun, as long as the next one wasn't overdue.
            if cell.endpoint != .notMonitored, let latest = checks.last(where: { $0.offset <= offset + 0.5 }),
               offset - latest.offset <= max(bucketLength, 1.5 * (checkInterval ?? 0)) { check = latest }
            if let check {
                // A bucket holds the checks that ended in it; a single check also knows when it began.
                let lost = cell.endpoint == .noNetwork || cell.endpoint == .noResponse
                if check.isSuccess { state = .reachable } else if check.status != nil { state = .httpError }
                else if !lost { state = offset <= check.offset + check.duration + 0.5 ? .noResponse : .betweenChecks }
            }
            let failed = Int(b.unanswered + b.httpErrors), all = failed + Int(b.succeeded)
            endpoint = failed > 0 && all > 1 ? "\(state.title), \(failed) of \(all) checks" : state.title
            notes.append("Checked every \(StatFormat.seconds(checkInterval ?? 0)); nothing is known in between.")
            if checks.isEmpty { notes.append("Status and response time of single checks weren't stored.") }
        }
        if hasTraffic {
            let seconds = covered(index)
            if cell.up == nil { notes.append("Traffic wasn't measured here.") }
            else if Double(b.measured) < seconds * 0.9 { notes.append("Traffic is an average of \(StatFormat.compactDuration(Double(b.measured))) out of \(StatFormat.compactDuration(seconds)).") }
            else { notes.append("Traffic is an average over \(step).") }
        }
        let near = max(bucketLength, 60)
        return TimelineEvidence(offset: offset, mac: cell.mac, endpoint: endpoint, endpointState: state, check: check, up: cell.up, down: cell.down,
                                events: events.filter { abs($0.offset - offset) <= near }, uncertainty: notes.joined(separator: " "))
    }
}

/// What is known about one moment of a session. Missing values are nil, never zero.
public struct TimelineEvidence: Equatable, Sendable {
    public var offset: TimeInterval
    public var mac: TimelineCell.Mac
    /// nil when Connectivity was off for the whole session.
    public var endpoint: String?
    public var endpointState: TimelineCell.Endpoint
    /// The latest check, where single checks were stored.
    public var check: TimelineCheck?
    public var up: Double?
    public var down: Double?
    public var events: [TimelineEvent]
    public var uncertainty: String

    public static func text(_ check: TimelineCheck) -> String {
        let time = check.duration < 10 ? StatFormat.responseTime(check.duration) : StatFormat.seconds(check.duration.rounded())
        return check.status.map { "HTTP \($0) in \(time)" } ?? "No response after \(time)"
    }
}
