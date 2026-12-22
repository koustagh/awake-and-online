import Foundation

/// Two sessions side by side. A value that wasn't recorded stays nil, and everything that
/// makes the sessions hard to compare is said.
public struct SessionComparison: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var title: String
        public var first: String?
        public var second: String?
        public var id: String { title }
    }

    public let rows: [Row]
    public let caveats: [String]
    /// Length of the shared axis when both start at zero.
    public let span: TimeInterval

    public init(_ a: SessionSummary, _ b: SessionSummary) {
        func row(_ title: String, _ value: (SessionSummary) -> String?) -> Row { Row(title: title, first: value(a), second: value(b)) }
        rows = [
            row("Active time") { StatFormat.compactDuration(min($0.duration, $0.activeDuration)) },
            row("Mac asleep") { s in
                (s.timeline.map { $0.buckets.reduce(0) { $0 + Double($1.asleep) } } ?? s.connectivityLog?.unmonitored(.systemSleep)).map {
                    $0 < 1 ? "Not observed" : StatFormat.compactDuration($0)
                }
            },
            row("Successful checks") { s in
                let all = s.checksSucceeded + s.checksFailed
                return all > 0 ? "\(s.checksSucceeded) of \(all)" + (s.availability.map { " (\(StatFormat.percent($0)))" } ?? "") : nil
            },
            row("Unanswered checks") { s in s.connectivityLog.map { "\($0.unansweredChecks)" } },
            row("Longest observed interruption") { s in
                guard let log = s.connectivityLog, s.checksSucceeded + s.checksFailed > 0 else { return nil }
                guard let longest = log.longestInterruption else { return "None observed" }
                return longest.failedChecks == 1 ? "Single check, length unknown" : "About " + ConnectivityDisplay.duration(longest.estimatedDuration)
            },
            row("Uploaded, whole Mac") { $0.macTransfer.map { StatFormat.bytes($0.up) } },
            row("Downloaded, whole Mac") { $0.macTransfer.map { StatFormat.bytes($0.down) } },
            row("Low-transfer periods") { s in
                s.transferWatch.map { watch in
                    guard watch.periodCount > 0 else { return "None observed" }
                    let total = StatFormat.compactDuration(watch.periods.reduce(0) { $0 + $1.duration })
                    return "\(watch.periodCount), " + (watch.periodCount > watch.periods.count ? "at least " : "") + total
                }
            },
        ]
        span = max(a.timeline?.length ?? 0, b.timeline?.length ?? 0, 1)

        var text: [String] = []
        func missing(_ what: String, _ has: (SessionSummary) -> Bool) {
            switch (has(a), has(b)) {
            case (false, false): text.append("\(what) in either session.")
            case (false, true): text.append("\(what) in A.")
            case (true, false): text.append("\(what) in B.")
            case (true, true): break
            }
        }
        missing("The course of the session wasn't recorded") { $0.timeline != nil }
        missing("The endpoint wasn't checked") { $0.checksSucceeded + $0.checksFailed > 0 }
        missing("Traffic wasn't measured") { $0.macTransfer != nil }
        if let x = a.connectivityLog?.checkInterval, let y = b.connectivityLog?.checkInterval {
            if x != y { text.append("Checks ran every \(StatFormat.seconds(x)) in A and every \(StatFormat.seconds(y)) in B. More frequent checks notice more short drops.") }
            text.append("Which endpoint was checked isn't stored, so it may differ.")
        }
        if let x = a.transferWatch, let y = b.transferWatch, (x.thresholdKB, x.inactivityMinutes) != (y.thresholdKB, y.inactivityMinutes) || x.directions != y.directions {
            func rule(_ w: TransferWatchLog) -> String { "\(w.directions.map { $0.title.lowercased() }.joined(separator: " and ")) below \(w.thresholdKB) KB/s for \(w.inactivityMinutes) min" }
            text.append("Low transfer means \(rule(x)) in A and \(rule(y)) in B.")
        }
        if let x = a.timeline?.bucketLength, let y = b.timeline?.bucketLength, x != y {
            text.append("Each step of the chart covers \(StatFormat.compactDuration(x)) in A and \(StatFormat.compactDuration(y)) in B; longer steps flatten short peaks.")
        }
        let short = min(a.duration, b.duration), long = max(a.duration, b.duration)
        if short > 0, long / short >= 1.5 { text.append("The lengths differ a lot, so compare shares and rates rather than totals.") }
        caveats = text
    }
}
