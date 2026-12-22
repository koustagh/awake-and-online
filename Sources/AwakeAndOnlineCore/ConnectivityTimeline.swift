import Foundation
import NetworkAwareness

/// Why no checks ran for a while. Every cause except `unknown` needs evidence:
/// a macOS notification, or the Connectivity switch itself.
public enum MonitoringGapCause: String, Codable, CaseIterable, Sendable {
    case systemSleep, sessionInactive, checksOff, unknown

    /// A cause written by a newer version reads as unknown, so it never makes the history unreadable.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// Checks in a row that got no HTTP response. Checks are samples: nothing is
/// known about the time between them, so every duration here is an estimate.
public struct ConnectivityInterruption: Codable, Equatable, Sendable {
    /// Last response before it; nil when it was the first check, or the first after a gap.
    public var lastResponseBefore: Date?
    /// Start of the first and end of the last failed check.
    public var firstFailure: Date
    public var lastFailure: Date
    /// First response after it; nil when none was seen before the checks stopped.
    public var nextResponse: Date?
    public var failedChecks: Int
    /// Failed checks while macOS reported no network / a network. The rest: not known.
    public var failedWithoutNetwork: Int
    public var failedWithNetwork: Int
    /// From the first failed check to the next response, or to the end of the
    /// last failed check. Measured with a clock that ignores clock changes.
    public var estimatedDuration: TimeInterval
    /// Since 0.6.0. `ProbeFailure` raw values and how often each was seen.
    public var failures: [String: Int]?
}

/// A period without checks. Never counted as a failure.
public struct MonitoringGap: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var cause: MonitoringGapCause
    public var duration: TimeInterval
}

/// What a session keeps about its checks: bounded, without addresses or content.
public struct ConnectivityLog: Codable, Equatable, Sendable {
    public static let maximumEntries = 20

    public var checkInterval: TimeInterval
    /// Failed checks without any HTTP response (the others got one, such as a 503).
    public var unansweredChecks = 0
    /// The longest ones, in order of time; the counts include all of them.
    public var interruptions: [ConnectivityInterruption] = []
    public var interruptionCount = 0
    public var gaps: [MonitoringGap] = []
    public var gapCount = 0
    /// Time without checks by `MonitoringGapCause`, over all gaps.
    public var unmonitoredByCause: [String: TimeInterval] = [:]

    public init(checkInterval: TimeInterval) { self.checkInterval = checkInterval }

    /// One failed check says nothing about a length, so any run of several ranks above it.
    public var longestInterruption: ConnectivityInterruption? {
        interruptions.max { Self.rank($0) < Self.rank($1) }
    }

    public var unmonitoredDuration: TimeInterval { unmonitoredByCause.values.reduce(0, +) }

    public func unmonitored(_ cause: MonitoringGapCause) -> TimeInterval { unmonitoredByCause[cause.rawValue] ?? 0 }

    private static func rank(_ i: ConnectivityInterruption) -> (Int, TimeInterval) {
        (i.failedChecks > 1 ? 1 : 0, i.estimatedDuration)
    }

    mutating func add(_ interruption: ConnectivityInterruption) {
        interruptionCount += 1
        interruptions.append(interruption)
        if interruptions.count > Self.maximumEntries,
           let shortest = interruptions.indices.min(by: { Self.rank(interruptions[$0]) < Self.rank(interruptions[$1]) }) {
            interruptions.remove(at: shortest)
        }
    }

    mutating func add(_ gap: MonitoringGap) {
        gapCount += 1
        unmonitoredByCause[gap.cause.rawValue, default: 0] += gap.duration
        gaps.append(gap)
        if gaps.count > Self.maximumEntries,
           let shortest = gaps.indices.min(by: { gaps[$0].duration < gaps[$1].duration }) {
            gaps.remove(at: shortest)
        }
    }
}

/// A point in time: the wall clock for display, and a clock that also runs
/// during sleep and ignores clock changes for measuring.
public struct Moment: Equatable, Sendable {
    public var date: Date
    public var uptime: TimeInterval

    public init(date: Date, uptime: TimeInterval) {
        self.date = date
        self.uptime = uptime
    }

    func earlier(by seconds: TimeInterval) -> Moment { Moment(date: date - seconds, uptime: uptime - seconds) }
}

/// Builds the `ConnectivityLog` from check results and pauses as they happen.
/// Pure and bounded: no timers, and no list of single checks.
public struct ConnectivityTimeline: Equatable, Sendable {
    private struct Failures: Equatable, Sendable {
        var before: Moment?
        var first: Moment
        var last: Moment
        var count = 0, withoutNetwork = 0, withNetwork = 0
        var kinds: [String: Int] = [:]

        func interruption(next: Moment?) -> ConnectivityInterruption {
            ConnectivityInterruption(lastResponseBefore: before?.date, firstFailure: first.date, lastFailure: last.date,
                                     nextResponse: next?.date, failedChecks: count, failedWithoutNetwork: withoutNetwork,
                                     failedWithNetwork: withNetwork,
                                     estimatedDuration: max(0, (next ?? last).uptime - first.uptime),
                                     failures: kinds.isEmpty ? nil : kinds)
        }
    }

    private struct Pause: Equatable, Sendable {
        var start: Moment
        var cause: MonitoringGapCause
    }

    private var log: ConnectivityLog?
    private var failures: Failures?
    private var pause: Pause?
    /// End of the last check, or the time checks (re)started.
    private var lastActivity: Moment?
    /// Last response, only while no gap has followed it.
    private var lastResponse: Moment?
    private var isFinished = false

    public init() {}

    /// First failed check of the interruption still going on, if any.
    public var ongoingSince: Date? { isFinished || pause != nil ? nil : failures?.first.date }

    /// Everything known at `moment`; nil when Connectivity was never on.
    public func log(at moment: Moment) -> ConnectivityLog? {
        var copy = self
        copy.finish(at: moment)
        return copy.log
    }

    public mutating func checksRunning(every interval: TimeInterval, at moment: Moment) {
        guard !isFinished else { return }
        guard log != nil else {
            log = ConnectivityLog(checkInterval: interval)
            lastActivity = moment
            return
        }
        guard pause != nil else { return }
        log?.checkInterval = interval
        endPause(at: moment)
    }

    public mutating func checksPaused(_ cause: MonitoringGapCause, at moment: Moment) {
        guard !isFinished, log != nil, pause?.cause != cause else { return }
        if pause != nil { endPause(at: moment) } else { noteMissingChecks(until: moment) }
        pause = Pause(start: moment, cause: cause)
    }

    /// Records one completed check that ended at `moment`. `hasNetwork` is what
    /// macOS reported then; a network is no proof of internet access.
    public mutating func record(reachable: Bool, hasNetwork: Bool?, failure: ProbeFailure? = nil, duration: TimeInterval, at moment: Moment) {
        guard !isFinished, pause == nil, let log else { return }
        if !reachable { self.log?.unansweredChecks += 1 }
        if duration > allowedSilence(log) {
            // The Mac or the app stood still during the check, so its failure
            // is no evidence for that time.
            noteMissingChecks(until: moment)
            lastActivity = moment
            lastResponse = reachable ? moment : nil
            return
        }
        let start = moment.earlier(by: max(0, duration))
        noteMissingChecks(until: start)
        lastActivity = moment
        if reachable {
            if let failures { self.log?.add(failures.interruption(next: moment)) }
            failures = nil
            lastResponse = moment
        } else {
            var run = failures ?? Failures(before: lastResponse, first: start, last: moment)
            run.last = moment
            run.count += 1
            if hasNetwork == false { run.withoutNetwork += 1 }
            if hasNetwork == true { run.withNetwork += 1 }
            if let failure { run.kinds[failure.rawValue, default: 0] += 1 }
            failures = run
        }
    }

    public mutating func finish(at moment: Moment) {
        guard !isFinished else { return }
        if pause != nil { endPause(at: moment) } else { noteMissingChecks(until: moment) }
        breakRun()
        isFinished = true
    }

    /// Two intervals: at least one expected check didn't happen.
    private func allowedSilence(_ log: ConnectivityLog) -> TimeInterval { 2 * log.checkInterval }

    /// Without a known reason, a silence is only that: a gap of unknown cause.
    private mutating func noteMissingChecks(until moment: Moment) {
        guard let log, let lastActivity, moment.uptime - lastActivity.uptime > allowedSilence(log) else { return }
        addGap(from: lastActivity, to: moment, cause: .unknown)
    }

    private mutating func endPause(at moment: Moment) {
        guard let pause else { return }
        self.pause = nil
        lastActivity = moment
        // Switching off and straight on again misses nothing.
        if moment.uptime - pause.start.uptime >= 1 { addGap(from: pause.start, to: moment, cause: pause.cause) }
    }

    private mutating func addGap(from start: Moment, to end: Moment, cause: MonitoringGapCause) {
        breakRun()
        log?.add(MonitoringGap(start: start.date, end: end.date, cause: cause, duration: end.uptime - start.uptime))
    }

    /// Failures before and after a gap are never joined.
    private mutating func breakRun() {
        if let failures { log?.add(failures.interruption(next: nil)) }
        failures = nil
        lastResponse = nil
    }
}
