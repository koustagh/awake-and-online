import Foundation

/// How one bucket is drawn and described. Pure, so the "unknown is not zero" rules are tested.
public struct TimelineCell: Equatable, Sendable {
    public enum Mac: Equatable, Sendable { case awake, asleep, inactive, unknown }
    public enum Endpoint: Equatable, Sendable { case reachable, httpError, noResponse, noNetwork, betweenChecks, notMonitored }

    public var mac: Mac
    public var endpoint: Endpoint
    /// Average rates in bytes per second; nil where nothing was measured.
    public var down: Double?
    public var up: Double?
}

public extension SessionTimeline {
    /// One cell per bucket. The state with the most time wins; checks are points in time, so
    /// a response is shown until the next check is due, but never across a pause. A check without
    /// one says nothing about the time after it: only another failure right after it fills the gap.
    var cells: [TimelineCell] {
        var last: (state: TimelineCell.Endpoint, end: TimeInterval)?
        var cells = buckets.enumerated().map { index, b in
            let covered = Float(self.covered(index))
            let unknown = covered - b.running - b.asleep - b.inactive
            let mac: TimelineCell.Mac = b.running >= max(b.asleep, b.inactive, unknown) ? .awake
                : b.asleep >= max(b.inactive, unknown) ? .asleep : b.inactive >= unknown ? .inactive : .unknown
            var endpoint = TimelineCell.Endpoint.notMonitored
            let begin = Double(index) * bucketLength
            if b.offline > covered / 2 || b.unanswered > 0 && b.offline > 0 { endpoint = .noNetwork }
            else if b.unanswered > 0 { endpoint = .noResponse }
            else if b.httpErrors > 0 { endpoint = .httpError }
            else if b.succeeded > 0 { endpoint = .reachable }
            else if mac == .awake, let last, let checkInterval, begin - last.end <= 1.5 * checkInterval { endpoint = last.state }
            if b.unanswered + b.httpErrors + b.succeeded > 0 { last = (endpoint, begin + bucketLength) }
            if mac != .awake { last = nil }
            // Under a tenth of the bucket says too little about all of it.
            let measured = Double(b.measured), enough = b.measured > 0 && b.measured >= min(covered, 10) / 10
            return TimelineCell(mac: mac, endpoint: endpoint, down: enough ? Double(b.bytesIn) / measured : nil,
                                up: enough ? Double(b.bytesOut) / measured : nil)
        }
        var nextFailed = false
        for i in buckets.indices.reversed() {
            let b = buckets[i], failed = b.unanswered > 0
            if b.succeeded + b.httpErrors + b.unanswered > 0 { nextFailed = failed }
            else if cells[i].endpoint == .notMonitored { nextFailed = false }
            else if cells[i].endpoint == .noResponse, !nextFailed { cells[i].endpoint = .betweenChecks }
        }
        return cells
    }

    /// Asleep, not known and so on over the whole session, for VoiceOver.
    var summary: String {
        let total = buckets.reduce(TimelineBucket(), +)
        func part(_ seconds: Float, _ name: String) -> String? {
            seconds >= 1 ? "\(name) \(ConnectivityDisplay.duration(Double(seconds)))" : nil
        }
        let unknown = Float(length) - total.running - total.asleep - total.inactive
        return [part(total.running, "awake"), part(total.asleep, "asleep"), part(total.inactive, "another user active"),
                unknown > 2 ? part(unknown, "not known") : nil].compactMap(\.self).joined(separator: ", ")
    }

    /// The whole session, in seconds from its start.
    var fullRange: ClosedRange<TimeInterval> { 0...max(1, length) }

    /// Bucket under a position from 0 to 1 on the visible part of the time axis.
    func index(at fraction: Double, in range: ClosedRange<TimeInterval>? = nil) -> Int? {
        guard !buckets.isEmpty, length > 0, (0...1).contains(fraction) else { return nil }
        let range = range ?? fullRange
        return max(0, min(buckets.count - 1, Int((range.lowerBound + fraction * (range.upperBound - range.lowerBound)) / bucketLength)))
    }

    /// Whole-minute (or longer) steps for the axis, two to five of them.
    func axisStep(for length: TimeInterval) -> TimeInterval {
        let steps: [TimeInterval] = [60, 120, 300, 600, 900, 1_800, 3_600, 7_200, 10_800, 21_600, 43_200, 86_400]
        return steps.first { length / $0 <= 5 } ?? (length / 5 / 86_400).rounded(.up) * 86_400
    }

    /// The shortest part worth showing: below a few buckets there is nothing more to see.
    var shortestRange: TimeInterval { min(max(1, length), max(60, 6 * bucketLength)) }

    /// A part of the session: inside it, and never shorter than `shortestRange`.
    func clamped(_ from: TimeInterval, _ to: TimeInterval) -> ClosedRange<TimeInterval> {
        let end = max(1, length), size = min(end, max(shortestRange, abs(to - from)))
        let start = min(max(0, (from + to) / 2 - size / 2), end - size)
        return start...(start + size)
    }

    /// Zooms around a moment: a factor below 1 shows less time, above 1 more.
    func zoomed(_ range: ClosedRange<TimeInterval>, by factor: Double, around moment: TimeInterval? = nil) -> ClosedRange<TimeInterval> {
        let size = (range.upperBound - range.lowerBound) * factor
        let middle = moment.map { min(range.upperBound, max(range.lowerBound, $0)) } ?? (range.lowerBound + range.upperBound) / 2
        return clamped(middle - size / 2, middle + size / 2)
    }

    /// Events within one bucket, for the moment under the pointer.
    func events(in index: Int) -> [TimelineEvent] {
        let begin = Double(index) * bucketLength
        return events.filter { $0.offset >= begin && ($0.offset < begin + bucketLength || index == buckets.count - 1) }
    }
}

public extension TimelineCell.Mac {
    var title: String {
        switch self {
        case .awake: "Mac awake"
        case .asleep: "Mac asleep"
        case .inactive: "Paused, another user active"
        case .unknown: "Not recorded"
        }
    }
}

public extension TimelineCell.Endpoint {
    var title: String {
        switch self {
        case .reachable: "Responding"
        case .httpError: "HTTP error"
        case .noResponse: "No response"
        case .noNetwork: "macOS reported no network"
        case .betweenChecks: "Not known between checks"
        case .notMonitored: "Not monitored"
        }
    }
}

public extension TimelineEvent {
    var title: String {
        switch kind {
        case .sleep: "Mac went to sleep"
        case .wake: "Mac woke up"
        case .userAway: "Another user became active"
        case .userBack: "This user became active again"
        case .networkLost: "macOS reported no network"
        case .networkBack: "macOS reported a network again" + (detail.map { " (\($0))" } ?? "")
        case .networkChanged: "Network changed" + (detail.map { " to \($0)" } ?? "")
        case .endpointLost: "Check got no response"
        case .endpointBack: "Endpoint responded again"
        case .uploadLow: "Upload activity fell"
        case .uploadActive: "Upload activity resumed"
        case .downloadLow: "Download activity fell"
        case .downloadActive: "Download activity resumed"
        case .moduleOn: "\(detail ?? "Module") switched on"
        case .moduleOff: "\(detail ?? "Module") switched off"
        case .httpErrors: "Endpoint answered with an error"
        case .httpOK: "Endpoint answered normally again"
        case .uploadStart: "Upload activity started"
        case .downloadStart: "Download activity started"
        case .clockChanged: "Clock changed; times here count from the start"
        case .extended: "Session extended" + (detail.map { " by \($0)" } ?? "")
        case .autoStopped: "Session ended after low activity"
        case .uploadStillLow, .downloadStillLow:
            (kind == .uploadStillLow ? "Upload" : "Download") + " activity still low" + (detail.map { " \($0) after the endpoint responded" } ?? "")
        case .batteryStopped: "Session ended at low battery"
        case .taskFollowed: "Following \(detail ?? "a task")"
        case .taskUnfollowed: "No longer following \(detail ?? "the task")"
        case .taskExited: "\(detail ?? "Task") exited"
        case .taskOthersEnded: "Everything \(detail ?? "the task") had started has ended"
        case .powerConnected: "Power adapter connected"
        case .powerDisconnected: "Power adapter disconnected"
        case .batteryLow: "Battery low" + (detail.map { " (\($0))" } ?? "")
        case .other: "Other event"
        }
    }

    var symbol: String {
        switch kind {
        case .sleep: "moon.fill"
        case .wake: "sun.max"
        case .userAway, .userBack: "person.2"
        case .networkLost: "wifi.slash"
        case .networkBack, .networkChanged: "wifi"
        case .endpointLost: "xmark.octagon"
        case .httpErrors: "exclamationmark.triangle"
        case .endpointBack, .httpOK: "checkmark.circle"
        case .uploadStart, .uploadActive: "arrow.up"
        case .downloadStart, .downloadActive: "arrow.down"
        case .uploadLow, .downloadLow, .uploadStillLow, .downloadStillLow: "chart.line.downtrend.xyaxis"
        case .moduleOn, .moduleOff: "switch.2"
        case .clockChanged: "clock.arrow.2.circlepath"
        case .extended: "plus.circle"
        case .autoStopped: "stop.circle"
        case .taskFollowed: "scope"
        case .taskUnfollowed: "minus.circle"
        case .taskExited, .taskOthersEnded: "rectangle.portrait.and.arrow.right"
        case .batteryStopped, .batteryLow: "battery.25percent"
        case .powerConnected: "powerplug"
        case .powerDisconnected: "battery.75percent"
        case .other: "circle"
        }
    }
}
