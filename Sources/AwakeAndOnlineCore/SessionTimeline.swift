import Foundation

/// What was observed in one stretch of time. Every value is a sum, so two stretches can be
/// merged by adding them. Time that nothing accounts for is unknown: it is never stored as zero traffic.
public struct TimelineBucket: Equatable, Sendable {
    /// Seconds in each state. `offline` is the part of `running` in which macOS reported no network.
    public var running: Float = 0, asleep: Float = 0, inactive: Float = 0, offline: Float = 0
    /// Seconds covered by counter samples; without any, the bytes mean nothing.
    public var measured: Float = 0
    public var bytesIn: Int64 = 0, bytesOut: Int64 = 0
    /// Completed checks: successful (HTTP 2xx), other HTTP responses, no response.
    public var succeeded: Int32 = 0, httpErrors: Int32 = 0, unanswered: Int32 = 0

    static func + (a: Self, b: Self) -> Self {
        var c = a
        c.running += b.running; c.asleep += b.asleep; c.inactive += b.inactive; c.offline += b.offline
        c.measured += b.measured; c.bytesIn += b.bytesIn; c.bytesOut += b.bytesOut
        c.succeeded += b.succeeded; c.httpErrors += b.httpErrors; c.unanswered += b.unanswered
        return c
    }
}

public struct TimelineEvent: Equatable, Sendable {
    /// Raw values are stored; `other` stands for kinds of a newer version.
    public enum Kind: String, Sendable, CaseIterable {
        case sleep, wake, userAway, userBack
        case networkLost, networkBack, networkChanged
        case endpointLost, endpointBack
        case uploadLow, uploadActive, downloadLow, downloadActive
        case moduleOn, moduleOff, clockChanged, other
        /// Since 0.6.0; 0.5.0 reads them as `other`.
        case httpErrors, httpOK, uploadStart, downloadStart
        /// Since 1.0.0; the detail says by how much.
        case extended
        /// Since 1.1.0. The first two mean that Auto-Stop or battery protection ended the session.
        case autoStopped, batteryStopped, powerConnected, powerDisconnected, batteryLow
        /// Since 1.1.0. Activity stayed low after the endpoint responded again; the detail says for how long.
        case uploadStillLow, downloadStillLow
        /// Since 1.2.0; the detail is the name of the app or command the user chose to follow.
        case taskFollowed, taskUnfollowed, taskExited, taskOthersEnded

        /// Found at the next check or from an average, so the time is approximate.
        /// The rest are times at which macOS or the user told the app.
        public var isEstimated: Bool {
            switch self {
            case .endpointLost, .endpointBack, .httpErrors, .httpOK, .uploadStart, .uploadLow, .uploadActive,
                 .downloadStart, .downloadLow, .downloadActive, .uploadStillLow, .downloadStillLow: true
            default: false
            }
        }
    }

    /// Seconds since the start of the session, sleep included.
    public var offset: TimeInterval
    public var kind: Kind
    /// A module name, an interface type such as "Wi-Fi" or the name of the followed task. Never an address.
    public var detail: String?
}

/// One completed check, since 1.0.0. Older sessions only have counts per bucket.
public struct TimelineCheck: Equatable, Sendable {
    /// Start of the check, in seconds since the start of the session.
    public var offset: TimeInterval
    /// HTTP status; nil without a response.
    public var status: Int?
    /// Time until the response, or until the check gave up.
    public var duration: TimeInterval

    public var isSuccess: Bool { status.map { (200..<300).contains($0) } ?? false }
}

/// The course of one session on a single time axis: bounded, and without addresses,
/// URLs or content. The only app it names is the one the user chose to follow.
///
/// Retention: at most 360 buckets while recording. They start at 10 s and double in length
/// whenever the session outgrows them (1 h at 10 s, 8 h at 80 s, 16 h at 160 s). The history
/// keeps the same number since 1.0.0 (before: 180). Merging keeps every total; only the resolution drops.
public struct SessionTimeline: Equatable, Sendable {
    public static let maximumBuckets = 360, storedBuckets = 360, maximumEvents = 60, maximumChecks = 480
    static let firstLength: TimeInterval = 10

    public internal(set) var start: Date
    public internal(set) var bucketLength = Self.firstLength
    /// Observed length; the last bucket is usually only partly covered.
    public internal(set) var length: TimeInterval = 0
    public internal(set) var buckets: [TimelineBucket] = []
    public internal(set) var events: [TimelineEvent] = []
    public internal(set) var droppedEvents = 0
    /// At most `maximumChecks`: ordinary successes are thinned out first, failures and their neighbours last.
    public internal(set) var checks: [TimelineCheck] = []
    public internal(set) var droppedChecks = 0
    /// nil when Connectivity was never on.
    public internal(set) var checkInterval: TimeInterval?

    init(start: Date) { self.start = start }

    public var hasTraffic: Bool { buckets.contains { $0.measured > 0 } }
    public var hasChecks: Bool { checkInterval != nil }

    /// Seconds of bucket `index` that belong to the session.
    public func covered(_ index: Int) -> TimeInterval {
        min(bucketLength, max(0, length - Double(index) * bucketLength))
    }

    public func date(_ offset: TimeInterval) -> Date { start + offset }

    func compacted(to maximum: Int = Self.storedBuckets) -> Self {
        var copy = self
        while copy.buckets.count > maximum { copy.halve() }
        return copy
    }

    mutating func halve() {
        buckets = stride(from: 0, to: buckets.count, by: 2).map {
            $0 + 1 < buckets.count ? buckets[$0] + buckets[$0 + 1] : buckets[$0]
        }
        bucketLength *= 2
    }

    /// Everything observed from `offset` on, to the precision of one bucket.
    func total(from offset: TimeInterval) -> TimelineBucket {
        buckets.dropFirst(Int(max(0, offset) / bucketLength)).reduce(TimelineBucket(), +)
    }

    /// Distributes a stretch of time over the buckets it touches. `body` gets the seconds
    /// in the bucket and the fractions of the stretch before and after them.
    mutating func fill(from a: TimeInterval, to b: TimeInterval,
                       _ body: (inout TimelineBucket, _ seconds: Double, _ before: Double, _ after: Double) -> Void) {
        let a = max(0, a)
        guard b > a else { return }
        reach(b, ending: true)
        var index = min(Int(a / bucketLength), buckets.count - 1)
        var from = a
        while from < b, index < buckets.count {
            let to = min(b, Double(index + 1) * bucketLength)
            if to > from { body(&buckets[index], to - from, (from - a) / (b - a), (to - a) / (b - a)) }
            from = max(from, to)
            index += 1
        }
    }

    /// Makes sure that there is a bucket for `offset`, and returns its index. A stretch that
    /// ends exactly between two buckets needs only the first.
    @discardableResult
    mutating func reach(_ offset: TimeInterval, ending: Bool = false) -> Int {
        length = max(length, offset)
        while offset > bucketLength * Double(Self.maximumBuckets) { halve() }
        let position = max(0, offset) / bucketLength
        let index = min(ending ? max(0, Int(position.rounded(.up)) - 1) : Int(position), Self.maximumBuckets - 1)
        if index >= buckets.count { buckets += Array(repeating: TimelineBucket(), count: index + 1 - buckets.count) }
        return index
    }

    mutating func add(_ check: TimelineCheck) {
        checks.append(check)
        guard checks.count > Self.maximumChecks else { return }
        let all = checks
        func thinned(_ list: [TimelineCheck], _ removable: (Int) -> Bool) -> [TimelineCheck] {
            var keep = false
            return list.indices.filter { i in
                guard removable(i) else { return true }
                keep.toggle()
                return keep
            }.map { list[$0] }
        }
        checks = thinned(all) { i in
            all[i].isSuccess && i + 1 < all.count && all[i + 1].isSuccess && (i == 0 || all[i - 1].isSuccess)
        }
        if checks.count > Self.maximumChecks * 3 / 4 { checks = thinned(checks) { _ in true } }
        droppedChecks += all.count - checks.count
    }

    mutating func add(_ event: TimelineEvent) {
        // Some are noticed late, such as the start of low activity.
        events.insert(event, at: (events.lastIndex { $0.offset <= event.offset }).map { $0 + 1 } ?? 0)
        guard events.count > Self.maximumEvents else { return }
        // Network changes come in bursts and say the least.
        events.remove(at: events.firstIndex { $0.kind == .networkChanged } ?? 0)
        droppedEvents += 1
    }
}

/// Stored as one array per value, without those that are all zero: about 40 bytes for a
/// busy bucket. Reading never fails, because a failure would make the whole history unreadable.
extension SessionTimeline: Codable {
    private enum Key: String, CodingKey { case start, bucketLength, length, checkInterval, columns, events, droppedEvents, checks, droppedChecks }
    private struct StoredChecks: Codable { var t: [Int]; var s: [Int]; var ms: [Int] }
    private struct StoredEvent: Codable { var t: Double; var k: String; var d: String? }

    private static let seconds: [(String, WritableKeyPath<TimelineBucket, Float> & Sendable)] = [
        ("running", \.running), ("asleep", \.asleep), ("inactive", \.inactive), ("offline", \.offline), ("measured", \.measured)]
    private static let bytes: [(String, WritableKeyPath<TimelineBucket, Int64> & Sendable)] = [("in", \.bytesIn), ("out", \.bytesOut)]
    private static let counts: [(String, WritableKeyPath<TimelineBucket, Int32> & Sendable)] = [
        ("ok", \.succeeded), ("httpErrors", \.httpErrors), ("unanswered", \.unanswered)]

    public func encode(to encoder: Encoder) throws {
        var columns: [String: [Int64]] = [:]
        for (name, path) in Self.seconds { columns[name] = buckets.map { Int64($0[keyPath: path].rounded()) } }
        for (name, path) in Self.bytes { columns[name] = buckets.map { $0[keyPath: path] } }
        for (name, path) in Self.counts { columns[name] = buckets.map { Int64($0[keyPath: path]) } }
        // A few bytes in under half a second would lose their measured time, and with it their meaning.
        columns["measured"] = buckets.map { $0.measured > 0 ? max(1, Int64($0.measured.rounded())) : 0 }
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(start, forKey: .start)
        try c.encode(bucketLength, forKey: .bucketLength)
        try c.encode(length.rounded(), forKey: .length)
        try c.encodeIfPresent(checkInterval, forKey: .checkInterval)
        try c.encode(columns.filter { $0.value.contains { $0 != 0 } }, forKey: .columns)
        try c.encode(events.map { StoredEvent(t: $0.offset.rounded(), k: $0.kind.rawValue, d: $0.detail) }, forKey: .events)
        if !checks.isEmpty {
            try c.encode(StoredChecks(t: checks.map { Int($0.offset.rounded()) }, s: checks.map { $0.status ?? 0 },
                                      ms: checks.map { Int(($0.duration * 1000).rounded()) }), forKey: .checks)
        }
        if droppedChecks > 0 { try c.encode(droppedChecks, forKey: .droppedChecks) }
        if droppedEvents > 0 { try c.encode(droppedEvents, forKey: .droppedEvents) }
    }

    public init(from decoder: Decoder) throws {
        self.init(start: Date(timeIntervalSinceReferenceDate: 0))
        guard let c = try? decoder.container(keyedBy: Key.self),
              let start = try? c.decode(Date.self, forKey: .start),
              let bucketLength = try? c.decode(Double.self, forKey: .bucketLength), bucketLength > 0,
              let length = try? c.decode(Double.self, forKey: .length), length >= 0,
              length <= bucketLength * Double(Self.maximumBuckets) + 1,
              let columns = try? c.decode([String: [Int64]].self, forKey: .columns) else { return }
        self.start = start
        self.bucketLength = bucketLength
        self.length = length
        checkInterval = try? c.decodeIfPresent(Double.self, forKey: .checkInterval)
        let count = min(Self.maximumBuckets, max(Int((length / bucketLength).rounded(.up)), columns.values.map(\.count).max() ?? 0))
        buckets = Array(repeating: TimelineBucket(), count: count)
        func read(_ name: String, _ set: (inout TimelineBucket, Int64) -> Void) {
            for (i, value) in (columns[name] ?? []).prefix(count).enumerated() { set(&buckets[i], max(0, value)) }
        }
        for (name, path) in Self.seconds { read(name) { $0[keyPath: path] = Float($1) } }
        for (name, path) in Self.bytes { read(name) { $0[keyPath: path] = $1 } }
        for (name, path) in Self.counts { read(name) { $0[keyPath: path] = Int32(clamping: $1) } }
        events = ((try? c.decode([StoredEvent].self, forKey: .events)) ?? []).prefix(Self.maximumEvents).map {
            TimelineEvent(offset: $0.t, kind: .init(rawValue: $0.k) ?? .other, detail: $0.d)
        }
        if let stored = try? c.decode(StoredChecks.self, forKey: .checks), stored.t.count == stored.s.count, stored.t.count == stored.ms.count {
            checks = stored.t.indices.prefix(Self.maximumChecks).map {
                TimelineCheck(offset: Double(max(0, stored.t[$0])), status: stored.s[$0] > 0 ? stored.s[$0] : nil, duration: Double(max(0, stored.ms[$0])) / 1000)
            }
        }
        droppedChecks = (try? c.decode(Int.self, forKey: .droppedChecks)) ?? 0
        droppedEvents = (try? c.decode(Int.self, forKey: .droppedEvents)) ?? 0
    }
}

/// Fills a `SessionTimeline` from what the session already does: state changes, checks,
/// counter samples and a heartbeat once a minute. It has no timer and reads nothing itself.
public struct TimelineRecorder: Equatable, Sendable {
    public enum State: Equatable, Sendable { case running, asleep, inactive }

    /// Without a sign of life for this long, the app may have stood still: unknown, not awake.
    static let allowedSilence: TimeInterval = 150

    private var timeline: SessionTimeline
    private let origin: TimeInterval
    /// Everything before this uptime is accounted for.
    private var mark: TimeInterval
    private var state: State
    private var hasNetwork: Bool?
    /// The endpoint answers, but not with a success.
    private var inHTTPErrors = false
    /// Wall clock minus uptime; it jumps when somebody changes the clock.
    private var clockOffset: TimeInterval
    private var isFinished = false

    public init(at moment: Moment, state: State, hasNetwork: Bool?) {
        timeline = SessionTimeline(start: moment.date)
        origin = moment.uptime
        mark = moment.uptime
        self.state = state
        self.hasNetwork = hasNetwork
        clockOffset = moment.date.timeIntervalSinceReferenceDate - moment.uptime
    }

    public func snapshot(at moment: Moment) -> SessionTimeline {
        var copy = self
        copy.advance(to: moment)
        return copy.timeline
    }

    public mutating func finish(at moment: Moment) {
        advance(to: moment)
        isFinished = true
    }

    /// The app is alive in the current state.
    public mutating func advance(to moment: Moment) {
        guard !isFinished, moment.uptime > mark else { return }
        let state = state, offline = hasNetwork == false
        // During sleep silence is expected; while running it means that nothing was seen.
        let known = state != .running || moment.uptime - mark <= Self.allowedSilence
        timeline.fill(from: mark - origin, to: moment.uptime - origin) { bucket, seconds, _, _ in
            guard known else { return }
            switch state {
            case .running:
                bucket.running += Float(seconds)
                if offline { bucket.offline += Float(seconds) }
            case .asleep: bucket.asleep += Float(seconds)
            case .inactive: bucket.inactive += Float(seconds)
            }
        }
        mark = moment.uptime
    }

    public mutating func set(_ state: State, at moment: Moment) {
        advance(to: moment)
        guard !isFinished, state != self.state else { return }
        switch (self.state, state) {
        case (_, .asleep): event(.sleep, at: moment)
        case (.asleep, .inactive): event(.wake, at: moment)
        case (_, .inactive): event(.userAway, at: moment)
        case (.asleep, .running): event(.wake, at: moment)
        case (_, .running): event(.userBack, at: moment)
        }
        self.state = state
    }

    public mutating func set(hasNetwork: Bool?, at moment: Moment) {
        advance(to: moment)
        self.hasNetwork = hasNetwork
    }

    public mutating func event(_ kind: TimelineEvent.Kind, detail: String? = nil, at moment: Moment) {
        guard !isFinished else { return }
        advance(to: moment)
        let offset = max(0, moment.uptime - origin)
        // Off and straight on again misses nothing.
        if kind == .moduleOn, let last = timeline.events.last, last.kind == .moduleOff, last.detail == detail, offset - last.offset < 1 {
            timeline.events.removeLast()
            return
        }
        timeline.add(TimelineEvent(offset: offset, kind: kind, detail: detail))
    }

    public mutating func checksEnabled(every interval: TimeInterval) {
        if !isFinished { timeline.checkInterval = interval }
    }

    /// `duration` is nil only where a single check can't be described.
    public mutating func check(reachable: Bool, succeeded: Bool, status: Int? = nil, duration: TimeInterval? = nil, at moment: Moment) {
        guard !isFinished else { return }
        advance(to: moment)
        let index = timeline.reach(max(0, moment.uptime - origin))
        if succeeded { timeline.buckets[index].succeeded += 1 }
        else if reachable { timeline.buckets[index].httpErrors += 1 }
        else { timeline.buckets[index].unanswered += 1 }
        if let duration {
            timeline.add(TimelineCheck(offset: max(0, moment.uptime - origin - max(0, duration)), status: reachable ? status : nil, duration: max(0, duration)))
        }
        // One event for a row of errors. No response in between says nothing about it.
        if reachable, succeeded == inHTTPErrors {
            inHTTPErrors = !succeeded
            event(succeeded ? .httpOK : .httpErrors, at: moment)
        }
    }

    /// One counter interval that ended at `moment`. A much longer one than expected means that
    /// samples are missing: the bytes are real, but not when they moved, so nothing is drawn.
    public mutating func traffic(_ sample: TrafficSample, every interval: TimeInterval, at moment: Moment) {
        guard !isFinished else { return }
        advance(to: moment)
        guard sample.isTimely(every: interval) else { return }
        let end = moment.uptime - origin
        timeline.fill(from: end - sample.duration, to: end) { bucket, seconds, before, after in
            func share(_ total: UInt64) -> Int64 { Int64(Double(total) * after) - Int64(Double(total) * before) }
            bucket.measured += Float(seconds)
            bucket.bytesIn += share(sample.bytesIn)
            bucket.bytesOut += share(sample.bytesOut)
        }
    }

    /// Notes a changed clock: later times on the axis still count from the start of the session.
    public mutating func clockChecked(at moment: Moment) {
        let offset = moment.date.timeIntervalSinceReferenceDate - moment.uptime
        guard abs(offset - clockOffset) > 30 else { return }
        clockOffset = offset
        event(.clockChanged, at: moment)
    }
}
