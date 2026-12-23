import Foundation

public enum TransferDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case upload, download

    public var id: String { rawValue }
    public var title: String { self == .upload ? "Upload" : "Download" }

    func bytes(_ sample: TrafficSample) -> UInt64 { self == .upload ? sample.bytesOut : sample.bytesIn }
}

/// A stretch in which the whole Mac moved less than the threshold, after sustained activity.
/// It says nothing about a file, an app or the reason.
public struct LowActivityPeriod: Codable, Equatable, Sendable {
    public var direction: TransferDirection
    public var start: Date
    /// Last moment known to be low; still open while the session goes on.
    public var end: Date
    /// Measured with a clock that ignores clock changes.
    public var duration: TimeInterval
    /// Sustained activity followed. Otherwise the session or the measuring ended first.
    public var resumed = false
    /// Observed around the start of the period; not a cause.
    public var noNetwork = false
    public var endpointUnreachable = false
}

/// Activity that stayed low after the endpoint had been silent and answered again. Four things were
/// observed, in this order: sustained activity, a check without a response, a response, and an average
/// below the threshold for the whole inactivity time after it. It names no cause. Since 1.1.0.
public struct TransferRecovery: Codable, Equatable, Sendable {
    public var direction: TransferDirection
    public var firstFailure: Date
    public var response: Date
    /// Last moment known to be low, and the time since the response.
    public var end: Date
    public var duration: TimeInterval
    /// Sustained activity followed.
    public var resumed = false
}

/// What a session keeps about Transfer Watch: at most 20 periods, no addresses.
public struct TransferWatchLog: Codable, Equatable, Sendable {
    public static let maximumPeriods = 20
    public var thresholdKB: Int
    public var inactivityMinutes: Int
    public var directions: [TransferDirection]
    public var periods: [LowActivityPeriod] = []
    public var periodCount = 0
    /// Since 0.6.0. Directions with sustained activity at any time; nil in older sessions, where it isn't known.
    public var activeDirections: [TransferDirection]?
    /// Since 1.1.0; nil when there was none, and in older sessions. At most `maximumPeriods`.
    public var recoveries: [TransferRecovery]?

    init(thresholdKB: Int, inactivityMinutes: Int, directions: [TransferDirection]) {
        self.thresholdKB = thresholdKB
        self.inactivityMinutes = inactivityMinutes
        self.directions = directions
        activeDirections = []
    }

    /// Never fails: an unreadable part must not make the whole history unreadable.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        thresholdKB = (try? c?.decode(Int.self, forKey: .thresholdKB)) ?? 0
        inactivityMinutes = (try? c?.decode(Int.self, forKey: .inactivityMinutes)) ?? 0
        directions = (try? c?.decode([TransferDirection].self, forKey: .directions)) ?? []
        periods = (try? c?.decode([LowActivityPeriod].self, forKey: .periods)) ?? []
        activeDirections = try? c?.decodeIfPresent([TransferDirection].self, forKey: .activeDirections)
        recoveries = try? c?.decodeIfPresent([TransferRecovery].self, forKey: .recoveries)
        periodCount = max(periods.count, (try? c?.decode(Int.self, forKey: .periodCount)) ?? 0)
    }
}

/// Watches the Network Monitor's samples for activity that stops. Pure: no timer, no reads,
/// no traffic of its own. It never ends a session itself; `quiet` is what Auto-Stop decides on.
///
/// - Rates are judged over windows of about 10 s, so a short pause between two chunks is not low.
/// - A direction is armed only by sustained activity: 60 s above the threshold, where time
///   below it counts back.
/// - It is low after the whole inactivity time below the threshold without a break.
///   There is one alert, and the next only after sustained activity again.
/// - Time that wasn't measured is never low: it restarts the inactivity time.
/// - Auto-Stop is stricter than a notification. A direction is quiet while its average since it
///   became quiet stays below the threshold, so a transfer in chunks isn't, and a short burst of
///   another app doesn't start the time again.
public struct TransferWatch: Equatable, Sendable {
    public enum Alert: Equatable, Sendable {
        /// Sustained activity for the first time in the session.
        case started(TransferDirection, since: Date)
        case low(TransferDirection, since: Date)
        case resumed(TransferDirection)
        /// The endpoint responds again, and activity has stayed low since.
        case stillLow(TransferRecovery)
    }

    public enum Status: Equatable, Sendable {
        case waiting
        /// `since` is nil right after a pause.
        case active(since: Date?, resumed: Bool)
        /// Below the threshold, but not for long enough yet.
        case slowing(since: Date)
        case low(since: Date)
    }

    static let window: TimeInterval = 10
    static let sustained: TimeInterval = 60

    private struct Lane: Equatable, Sendable {
        var isArmed = false, isLow = false, hasResumed = false
        var activeSince: Date?
        /// Seconds of activity toward `sustained`.
        var activity: TimeInterval = 0
        var lowSince: Moment?
        var bytes: UInt64 = 0
        /// The one still going on.
        var period: LowActivityPeriod?
        var rate: Double?
        /// For Auto-Stop: since when the average has been below the threshold.
        var quietSince: Moment?
        var quietBytes: UInt64 = 0
        var lastActive: Moment?
        var recovery: Recovery?
    }

    /// A silent endpoint while this direction was active, and what followed.
    private struct Recovery: Equatable, Sendable {
        var failed: Moment
        var answered: Moment?
        /// Since the answer.
        var bytes: UInt64 = 0
        var activity: TimeInterval = 0
        /// Set once activity has stayed low for long enough.
        var result: TransferRecovery?
    }

    public let thresholdKB: Int
    public let inactivityMinutes: Int
    private var lanes: [TransferDirection: Lane]
    private var windowLength: TimeInterval = 0
    private var log: TransferWatchLog

    /// nil when no direction is watched.
    public init?(_ settings: AppSettings) {
        let directions = settings.watchedDirections
        guard !directions.isEmpty else { return nil }
        thresholdKB = settings.transferWatchThresholdKB
        inactivityMinutes = settings.transferWatchMinutes
        lanes = Dictionary(uniqueKeysWithValues: directions.map { ($0, Lane()) })
        log = TransferWatchLog(thresholdKB: thresholdKB, inactivityMinutes: inactivityMinutes, directions: directions)
    }

    private var threshold: Double { Double(thresholdKB) * 1_000 }
    private var inactivity: TimeInterval { Double(inactivityMinutes) * 60 }

    public var directions: [TransferDirection] { log.directions }

    /// Average rate of the last complete window, in bytes per second.
    public func rate(_ direction: TransferDirection) -> Double? { lanes[direction]?.rate }

    public func status(_ direction: TransferDirection) -> Status {
        guard let lane = lanes[direction] else { return .waiting }
        if lane.isLow { return lane.period.map { .low(since: $0.start) } ?? .waiting }
        if !lane.isArmed { return .waiting }
        return lane.lowSince.map { .slowing(since: $0.date) } ?? .active(since: lane.activeSince, resumed: lane.hasResumed)
    }

    /// Everything so far, including periods that are still going on.
    public var summary: TransferWatchLog {
        var copy = log
        for direction in directions { if let period = lanes[direction]?.period { Self.add(period, to: &copy) } }
        copy.periods.sort { $0.start < $1.start }
        for direction in directions { if let result = lanes[direction]?.recovery?.result { Self.add(result, to: &copy) } }
        return copy
    }

    public mutating func ingest(_ sample: TrafficSample, at moment: Moment) -> [Alert] {
        windowLength += sample.duration
        for direction in directions { lanes[direction]?.bytes += direction.bytes(sample) }
        guard windowLength >= Self.window else { return [] }
        let length = windowLength
        windowLength = 0
        return directions.flatMap { direction -> [Alert] in
            guard var lane = lanes[direction] else { return [] }
            defer { lanes[direction] = lane }
            let rate = Double(lane.bytes) / length
            lane.bytes = 0
            lane.rate = rate
            let bytes = UInt64((rate * length).rounded())
            noteQuiet(&lane, bytes: bytes, isActive: rate >= threshold, length: length, at: moment)
            let recovery = noteRecovery(&lane, direction, bytes: bytes, isActive: rate >= threshold, length: length, at: moment)
            // The more specific one first: it replaces the notification of the other.
            return [recovery, evaluate(&lane, direction, isActive: rate >= threshold, length: length, at: moment)].compactMap(\.self)
        }
    }

    /// A check that began at `moment` got no response. `lastAnswer` is the response before it.
    /// Only activity that was there until then counts: traffic that had already stopped while the
    /// endpoint still answered has nothing to do with it.
    public mutating func checkFailed(at moment: Moment, lastAnswer: Moment?) {
        for direction in directions {
            guard var lane = lanes[direction] else { continue }
            defer { lanes[direction] = lane }
            if let result = lane.recovery?.result {
                Self.add(result, to: &log)
                lane.recovery = nil
            }
            if lane.recovery != nil {
                lane.recovery?.answered = nil
                continue
            }
            guard let lastAnswer, lane.isArmed else { continue }
            let wasActive = lane.lowSince.map { $0.uptime >= lastAnswer.uptime - Self.window } ?? (lane.activeSince != nil)
            if wasActive { lane.recovery = Recovery(failed: moment) }
        }
    }

    public mutating func checkAnswered(at moment: Moment) {
        for direction in directions where lanes[direction]?.recovery?.answered == nil {
            lanes[direction]?.recovery?.answered = moment
            lanes[direction]?.recovery?.bytes = 0
            lanes[direction]?.recovery?.activity = 0
        }
    }

    /// The endpoint responds again, and it isn't clear yet whether activity follows.
    func isRecovering(_ direction: TransferDirection) -> Bool {
        lanes[direction]?.recovery.map { $0.answered != nil && $0.result == nil } ?? false
    }

    private mutating func noteRecovery(_ lane: inout Lane, _ direction: TransferDirection, bytes: UInt64, isActive: Bool,
                                       length: TimeInterval, at moment: Moment) -> Alert? {
        guard var recovery = lane.recovery, let answered = recovery.answered,
              moment.uptime - length >= answered.uptime - 1 else { return nil }
        recovery.bytes += bytes
        recovery.activity = isActive ? recovery.activity + length : max(0, recovery.activity - length)
        lane.recovery = recovery
        let elapsed = moment.uptime - answered.uptime
        if recovery.activity >= Self.sustained {
            if var result = recovery.result {
                result.resumed = true
                Self.add(result, to: &log)
            }
            lane.recovery = nil
            return nil
        }
        if recovery.result != nil {
            if !isActive {
                lane.recovery?.result?.end = moment.date
                lane.recovery?.result?.duration = elapsed
            }
            return nil
        }
        guard elapsed >= inactivity else { return nil }
        guard Double(recovery.bytes) < threshold * elapsed else {
            lane.recovery = nil
            return nil
        }
        let result = TransferRecovery(direction: direction, firstFailure: recovery.failed.date, response: answered.date, end: moment.date, duration: elapsed)
        lane.recovery?.result = result
        return .stillLow(result)
    }

    private func noteQuiet(_ lane: inout Lane, bytes: UInt64, isActive: Bool, length: TimeInterval, at moment: Moment) {
        if isActive { lane.lastActive = moment }
        if let since = lane.quietSince {
            lane.quietBytes += bytes
            if Double(lane.quietBytes) >= threshold * (moment.uptime - since.uptime) { lane.quietSince = nil }
        } else if !isActive {
            lane.quietSince = moment.earlier(by: length)
            lane.quietBytes = bytes
        }
    }

    /// Since when every watched direction has been quiet, after sustained activity in at least one
    /// of them. nil while there is nothing to say, and for a minute after any activity: something
    /// may just be starting again.
    public func quiet(at moment: Moment) -> Moment? {
        guard lanes.values.contains(where: \.isArmed) else { return nil }
        var latest: Moment?
        for lane in lanes.values {
            guard let since = lane.quietSince else { return nil }
            if let active = lane.lastActive, moment.uptime - active.uptime < Self.sustained { return nil }
            if since.uptime > latest?.uptime ?? -.infinity { latest = since }
        }
        return latest
    }

    /// Something else explains the silence, such as a lost network: the quiet time starts again.
    public mutating func restartQuiet() {
        for direction in directions { lanes[direction]?.quietSince = nil }
    }

    private mutating func evaluate(_ lane: inout Lane, _ direction: TransferDirection, isActive: Bool,
                                   length: TimeInterval, at moment: Moment) -> Alert? {
        let start = moment.earlier(by: length)
        if lane.isArmed && !lane.isLow {
            guard !isActive else {
                lane.lowSince = nil
                if lane.activeSince == nil { lane.activeSince = start.date }
                return nil
            }
            let since = lane.lowSince ?? start
            lane.lowSince = since
            guard moment.uptime - since.uptime >= inactivity else { return nil }
            lane.isLow = true
            lane.activeSince = nil
            lane.activity = 0
            lane.period = LowActivityPeriod(direction: direction, start: since.date, end: moment.date,
                                            duration: moment.uptime - since.uptime)
            return .low(direction, since: since.date)
        }
        // Waiting for sustained activity, at first or after a low period.
        lane.activity = isActive ? lane.activity + length : max(0, lane.activity - length)
        // Until activity is sustained, single bursts belong to the low period.
        if !isActive, let lowSince = lane.lowSince {
            lane.period?.end = moment.date
            lane.period?.duration = moment.uptime - lowSince.uptime
        }
        guard lane.activity >= Self.sustained else { return nil }
        lane.activity = 0
        lane.lowSince = nil
        let wasLow = lane.isLow
        lane.isLow = false
        lane.isArmed = true
        lane.hasResumed = wasLow
        let since = moment.earlier(by: Self.sustained).date
        lane.activeSince = since
        guard wasLow else {
            log.activeDirections?.append(direction)
            return .started(direction, since: since)
        }
        if var period = lane.period {
            period.resumed = true
            Self.add(period, to: &log)
            lane.period = nil
        }
        return .resumed(direction)
    }

    /// Notes what else was seen around the start of the period that has just been reported.
    mutating func note(_ direction: TransferDirection, noNetwork: Bool, endpointUnreachable: Bool) {
        lanes[direction]?.period?.noNetwork = noNetwork
        lanes[direction]?.period?.endpointUnreachable = endpointUnreachable
    }

    /// Measuring paused or missed samples. An open period ends at the last thing that was seen.
    public mutating func interrupt() {
        windowLength = 0
        restartQuiet()
        for direction in directions {
            lanes[direction]?.bytes = 0
            lanes[direction]?.rate = nil
            lanes[direction]?.lowSince = nil
            lanes[direction]?.activeSince = nil
            lanes[direction]?.activity = 0
            if let period = lanes[direction]?.period { Self.add(period, to: &log) }
            lanes[direction]?.period = nil
            if let result = lanes[direction]?.recovery?.result { Self.add(result, to: &log) }
            lanes[direction]?.recovery = nil
        }
    }

    private static func add(_ recovery: TransferRecovery, to log: inout TransferWatchLog) {
        log.recoveries = Array(((log.recoveries ?? []) + [recovery]).suffix(TransferWatchLog.maximumPeriods))
    }

    private static func add(_ period: LowActivityPeriod, to log: inout TransferWatchLog) {
        log.periodCount += 1
        log.periods.append(period)
        if log.periods.count > TransferWatchLog.maximumPeriods,
           let shortest = log.periods.indices.min(by: { log.periods[$0].duration < log.periods[$1].duration }) {
            log.periods.remove(at: shortest)
        }
    }
}

/// Wording for Transfer Watch. It always speaks of the Mac's activity, never of a file or an upload that failed.
public enum TransferWatchDisplay {
    public static let footnote = "Watches the total traffic of this Mac, all apps together, and sends nothing itself. Background traffic can hide a transfer that has stopped, and low activity doesn't show whether a transfer finished, paused or failed."

    public static func status(_ watch: TransferWatch, _ direction: TransferDirection, time: (Date) -> String = clock) -> String {
        let state = state(watch, direction, time: time)
        return state.detail.map { "\(state.title), \($0)" } ?? state.title
    }

    /// The state in a few words, and since when.
    public static func state(_ watch: TransferWatch, _ direction: TransferDirection, time: (Date) -> String = clock) -> (title: String, detail: String?) {
        let limit = "\(watch.thresholdKB) KB/s"
        return switch watch.status(direction) {
        case .waiting: ("Waiting for activity", "Watching starts after a minute above \(limit)")
        case .active(let since, let resumed): (resumed ? "Active again" : "Active", since.map { "since about \(time($0))" })
        case .slowing(let since): ("Below \(limit)", "since about \(time(since))")
        case .low(let since): ("Low activity", "below \(limit) since about \(time(since))")
        }
    }

    public enum ResultKind: Sendable { case low, notActive, steady, unknown }

    /// What a session, or the part of it so far, has shown. Says nothing about a file or an app.
    public static func result(_ log: TransferWatchLog, _ direction: TransferDirection, end: Date, isRunning: Bool = false,
                              time: (Date) -> String = clock) -> (kind: ResultKind, title: String, detail: String?) {
        let name = direction.title, periods = log.periods.filter { $0.direction == direction }
        let rule = "Below \(log.thresholdKB) KB/s for at least \(log.inactivityMinutes) min."
        if let last = periods.last {
            // Low until the session or the measuring ended. Only the first is "until the end".
            let open = !last.resumed && abs(end.timeIntervalSince(last.end)) < 60
            let length = "about " + ConnectivityDisplay.duration(last.duration)
            if periods.count == 1 {
                let after = open ? (isRunning ? "still low after \(length)" : "low until the end of the session, \(length)")
                    : last.resumed ? "resumed after \(length)" : "low for \(length) or longer"
                return (.low, "\(name) activity became low about \(time(last.start))", after.prefix(1).uppercased() + after.dropFirst() + ". " + rule)
            }
            let after = open ? (isRunning ? "Still low since about \(time(last.start))." : "Low from about \(time(last.start)) until the end of the session.")
                : "The last time from about \(time(last.start)), \(length)."
            return (.low, "\(name) activity became low \(periods.count) times", after + " " + rule)
        }
        guard let active = log.activeDirections else { return (.unknown, "\(name): no low activity observed", nil) }
        return active.contains(direction) ? (.steady, "\(name): no low activity observed", nil)
            : (.notActive, "No sustained \(name.lowercased()) activity", "This Mac wasn't above \(log.thresholdKB) KB/s for about a minute, so there was nothing to watch.")
    }

    public static func alert(_ period: LowActivityPeriod, thresholdKB: Int, time: (Date) -> String = clock) -> (title: String, body: String) {
        var body = "Since \(time(period.start)), about \(ConnectivityDisplay.duration(period.duration)). This is all traffic of this Mac, so it doesn't show whether a transfer finished or stopped."
        if let context = context(period) { body += " \(context)." }
        return ("\(period.direction.title) activity below \(thresholdKB) KB/s", body)
    }

    public static func stillLow(_ r: TransferRecovery, thresholdKB: Int, time: (Date) -> String = clock) -> (title: String, body: String) {
        ("\(r.direction.title) activity still low", sequence(r, time: time)
            + " Low is below \(thresholdKB) KB/s on average for the whole Mac, so it doesn't show whether a transfer failed or finished.")
    }

    /// "Endpoint responded again at 3:22. Upload activity remained low for the following 10 min."
    public static func sequence(_ r: TransferRecovery, time: (Date) -> String = clock) -> String {
        "Endpoint responded again at \(time(r.response)). \(r.direction.title) activity remained low for the following \(ConnectivityDisplay.duration(r.duration))"
            + (r.resumed ? ", then resumed." : ".")
    }

    public static func resumed(_ direction: TransferDirection, thresholdKB: Int) -> (title: String, body: String) {
        ("\(direction.title) activity resumed", "This Mac has been above \(thresholdKB) KB/s for about a minute.")
    }

    /// Observed at the same time, not necessarily the reason.
    public static func context(_ period: LowActivityPeriod) -> String? {
        if period.noNetwork { return "Around the start, macOS reported no network connection" }
        if period.endpointUnreachable { return "Around the start, the endpoint didn't respond" }
        return nil
    }

    /// "Upload: about 42 min, 3:01–3:43"
    public static func title(_ period: LowActivityPeriod, time: (Date) -> String = clock) -> String {
        let length = "\(period.direction.title): about \(ConnectivityDisplay.duration(period.duration))"
        return period.resumed ? "\(length), \(time(period.start))–\(time(period.end))" : "\(length) or longer, from \(time(period.start))"
    }

    public static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
