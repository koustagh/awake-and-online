import Foundation
import NetworkAwareness

/// Wording for interruptions and gaps, shared by Statistics, History and the
/// report. Checks are samples, so lengths are "about", and "unreachable" is
/// said of the endpoint, never of the internet.
public struct ConnectivityDisplay {
    private let time: (Date, _ precise: Bool) -> String

    public init(time: @escaping (Date, _ precise: Bool) -> String) { self.time = time }

    /// Local times. A session of a day or more also needs the weekday.
    public init(sessionLength: TimeInterval) {
        self.init { date, precise in
            let clock = date.formatted(date: .omitted, time: precise ? .standard : .shortened)
            return sessionLength < 86_400 ? clock : date.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
        }
    }

    func precise(_ date: Date) -> String { time(date, true) }

    /// "About 8 min, 2:14–2:22", or "1 failed check, 2:14": one check has no length.
    public func title(_ i: ConnectivityInterruption, ongoing: Bool = false) -> String {
        let precise = i.estimatedDuration < 120
        let start = time(i.firstFailure, precise)
        if i.failedChecks == 1 { return "1 check \(Self.verb(i)), \(start)" }
        let length = "About " + Self.duration(i.estimatedDuration)
        if let next = i.nextResponse { return "\(length), \(start)–\(time(next, precise))" }
        return ongoing ? "\(length) so far, since \(start)" : "\(length) or longer, from \(start)"
    }

    /// "timed out" when that is what macOS reported for every check, otherwise "got no response".
    static func verb(_ i: ConnectivityInterruption) -> String {
        i.failures?.count == 1 && i.failures?[ProbeFailure.timedOut.rawValue] == i.failedChecks ? "timed out" : "got no response"
    }

    /// The responses around it, which bound when it can have started and ended.
    public func detail(_ i: ConnectivityInterruption, ongoing: Bool = false) -> String {
        let precise = i.estimatedDuration < 120
        let before = i.lastResponseBefore.map { "last response \(time($0, precise))" } ?? "start not observed"
        let after = i.nextResponse.map { "next response \(time($0, precise))" }
            ?? (ongoing ? "no response yet" : "end not observed")
        let checks = i.failedChecks == 1 ? "" : "\(i.failedChecks) failed checks in a row · "
        let text = checks + before + " · " + after
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// What macOS reported about the network during the failed checks.
    public static func network(_ i: ConnectivityInterruption) -> String {
        if i.failedWithoutNetwork == i.failedChecks { return "macOS reported no network connection" }
        if i.failedWithNetwork == i.failedChecks { return "macOS reported a network, but the endpoint didn't respond" }
        if i.failedWithoutNetwork > 0 { return "macOS reported no network connection at \(i.failedWithoutNetwork) of \(i.failedChecks) failed checks" }
        return "Network state not known"
    }

    /// What the system said about most of the failed checks; nil when it isn't known or adds nothing.
    /// Without a network every check fails, so its error says no more.
    public static func failure(_ i: ConnectivityInterruption) -> String? {
        guard i.failedWithoutNetwork < i.failedChecks, let failures = i.failures,
              let most = failures.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }
        let text: String? = switch ProbeFailure(rawValue: most.key) {
        case .timedOut: "No answer in time"
        case .nameLookup: "The name of the endpoint couldn't be looked up (DNS)"
        case .notConnected: "macOS had no internet connection for the check"
        case .connectionRefused: "No connection to the endpoint could be made"
        case .connectionLost: "The connection broke during the check"
        case .secureConnection: "No secure connection could be made (TLS)"
        case .other, nil: nil
        }
        return text.map { failures.count > 1 ? $0 + " (\(most.value) of \(i.failedChecks) checks)" : $0 }
    }

    /// "3:05–5:40, 2 h 35 min"
    public func range(_ gap: MonitoringGap) -> String {
        let precise = gap.duration < 120
        return "\(time(gap.start, precise))–\(time(gap.end, precise)), \(Self.duration(gap.duration))"
    }

    /// Value of "Longest unreachable period". nil (—) when nothing was checked
    /// or recorded; "None observed" only when checks did run.
    public func longest(_ log: ConnectivityLog?, completedChecks: Int, ongoingSince: Date? = nil) -> String? {
        guard let log, completedChecks > 0 else { return nil }
        guard let longest = log.longestInterruption else { return "None observed" }
        return title(longest, ongoing: longest.firstFailure == ongoingSince)
    }

    /// For sentences: "40 s", "8 min", "2 h 35 min". Same rounding as `compactDuration`.
    public static func duration(_ seconds: TimeInterval) -> String {
        let l = StatFormat.length(seconds)
        if let s = l.seconds { return "\(s) s" }
        return [l.hours > 0 ? "\(l.hours) h" : nil, l.minutes > 0 ? "\(l.minutes) min" : nil].compactMap(\.self).joined(separator: " ")
    }

    public static let footnote = "Checks are samples: times are approximate, a drop between two checks can be missed, and a short recovery can be too. A check without a response doesn't show whether the internet was down."
    public static let availabilityNote = "Availability is the share of checks with a successful response (HTTP 2xx). An HTTP error, such as 503, lowers it although the endpoint was reachable."
}

public extension MonitoringGapCause {
    var title: String {
        switch self {
        case .systemSleep: "Mac asleep"
        case .sessionInactive: "Another user active"
        case .checksOff: "Checks switched off"
        case .unknown: "Reason unknown"
        }
    }
}
