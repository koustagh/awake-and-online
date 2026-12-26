import Foundation

/// What happened in one session, in plain words: the answer to "how did the night go?".
///
/// Pure, and made only from what the session recorded. Something that wasn't watched or stored is
/// said to be unknown; it never reads as "nothing happened". No cause and no finished transfer is claimed.
public struct SessionReport: Equatable, Sendable {
    public enum Tone: Int, Sendable { case good, neutral, attention, problem }

    public enum Kind: String, Sendable {
        case endedUnexpectedly, endedAutomatically, noNetwork, unreachable, httpErrors, slept, otherUser, notRecorded, checksOff
        case lowActivity, noActivity, mouseStill, nothingUnusual, totalsOnly, task
    }

    /// One observation.
    public struct Finding: Equatable, Sendable, Identifiable {
        public var kind: Kind
        public var tone: Tone
        public var title: String
        public var detail: String?
        public var id: String { kind.rawValue + title }
    }

    /// One question that the report always answers, or says that it can't.
    public struct Fact: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case mac = "Mac", connection = "Connection", traffic = "Traffic", power = "Power", task = "Task", end = "End" }
        public var kind: Kind
        public var value: String
        public var detail: String?
        public var tone: Tone
        public var id: Kind { kind }
        /// It wasn't watched. That is never the same as "nothing happened".
        public var isMissing = false
    }

    /// One line of the course of the session.
    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: Int
        /// Seconds since the start, for the timeline; nil for the start and the end.
        public var offset: TimeInterval?
        public var time: String
        public var title: String
        public var detail: String?
        public var symbol: String
        public var tone: Tone
    }

    public static let maximumEntries = 40

    public let title: String
    /// "Mon, 21 Dec, 23:10 – 07:02". Lengths are in `duration`.
    public let period: String
    /// One or two sentences: the answer.
    public let headline: String
    /// What supports it; nil when there is nothing to add.
    public let detail: String?
    /// The short form for lists: "1 timeout", "2 events to review".
    public let status: String
    public let issues: [SessionIssue]
    public let tone: Tone
    public let isRunning: Bool
    public let findings: [Finding]
    public let facts: [Fact]
    public let entries: [Entry]
    /// Less important ones that are only in the timeline.
    public let hiddenEntries: Int
    /// What wasn't watched, and what the figures can't show.
    public let limits: [String]

    public let duration: TimeInterval
    public let active: TimeInterval
    public var paused: TimeInterval { max(0, duration - active) }
    public let availability: Double?
    public let checks: Int
    public let answeredWell: Int
    public let transfer: TransferPair?

    public init(_ s: SessionSummary, isRunning: Bool = false, time: ((Date) -> String)? = nil) {
        let display = time.map { time in ConnectivityDisplay { date, _ in time(date) } } ?? ConnectivityDisplay(sessionLength: s.duration)
        let time = time ?? Self.clock(sessionLength: s.duration)
        title = s.title
        self.isRunning = isRunning
        period = s.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", " + time(s.start)
            + (isRunning ? " – now" : " – " + time(s.end))
        duration = s.duration
        active = min(s.duration, s.activeDuration)
        availability = s.availability
        checks = s.checksSucceeded + s.checksFailed
        answeredWell = s.checksSucceeded
        transfer = s.macTransfer

        findings = Self.findings(s, isRunning: isRunning, time: time, display: display)
        facts = Self.facts(s, isRunning: isRunning, time: time)
        limits = Self.limits(s)
        (entries, hiddenEntries) = Self.entries(s, isRunning: isRunning, time: time)
        issues = SessionIssue.find(in: s)
        (headline, detail, tone) = Self.outcome(s, findings, isRunning: isRunning, time: time, display: display)
        status = Self.status(findings, issues, s)
    }

    /// The headline alone, for lists.
    public static func headline(_ s: SessionSummary) -> (text: String, tone: Tone) {
        let time = clock(sessionLength: s.duration), display = ConnectivityDisplay(sessionLength: s.duration)
        let result = outcome(s, findings(s, isRunning: false, time: time, display: display), isRunning: false, time: time, display: display)
        return (result.headline, result.tone)
    }

    /// The status alone, for lists.
    public static func status(_ s: SessionSummary, isRunning: Bool = false) -> (text: String, tone: Tone) {
        let found = findings(s, isRunning: isRunning, time: clock(sessionLength: s.duration), display: ConnectivityDisplay(sessionLength: s.duration))
        return (status(found, SessionIssue.find(in: s), s), found.map(\.tone).max { $0.rawValue < $1.rawValue } ?? .neutral)
    }

    private static func status(_ findings: [Finding], _ issues: [SessionIssue], _ s: SessionSummary) -> String {
        let serious = findings.filter { $0.tone.rawValue >= Tone.attention.rawValue }
        guard let first = serious.first else {
            if findings.contains(where: { $0.kind == .totalsOnly }) { return "Only totals recorded" }
            return findings.contains { $0.title == Self.stayedAwakeTitle } ? "Stayed awake" : "No issues detected"
        }
        if first.kind == .endedUnexpectedly { return first.title }
        if serious.count == 1, first.kind == .unreachable, let log = s.connectivityLog, !log.interruptions.contains(where: { $0.failedChecks > 1 }) {
            let timedOut = log.interruptions.allSatisfy { ConnectivityDisplay.verb($0) == "timed out" }, n = log.interruptionCount
            return timedOut ? (n == 1 ? "1 timeout" : "\(n) timeouts") : (n == 1 ? "1 unanswered check" : "\(n) unanswered checks")
        }
        let count = max(serious.count, issues.reduce(0) { $0 + $1.observations.count })
        return count == 1 ? "1 event to review" : "\(count) events to review"
    }

    /// "One" to "Ten", then digits: for the start of a sentence.
    private static func word(_ n: Int) -> String {
        let words = ["One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten"]
        return words.indices.contains(n - 1) ? words[n - 1] : "\(n)"
    }

    /// The answer in one or two sentences, and what supports it. It gives no length for a single
    /// failed check, because nothing was seen between two checks.
    private static func outcome(_ s: SessionSummary, _ findings: [Finding], isRunning: Bool, time: (Date) -> String,
                                display: ConnectivityDisplay) -> (headline: String, detail: String?, tone: Tone) {
        let short = headline(findings), log = s.connectivityLog
        let stayedAwake = !isRunning && Self.stayedAwake(s)
        let displayOff = s.displayOffDuration.flatMap { off in s.displayOffAt.flatMap { off >= 1 ? " Its display turned off at \(time($0)) and was off for \(ConnectivityDisplay.duration(off))." : nil } }
        let isHeadline = short.0 == Self.stayedAwakeTitle
        let stayed = stayedAwake ? ((isHeadline ? "" : "The Mac stayed awake.") + (displayOff ?? "")).trimmingCharacters(in: .whitespaces).nonEmpty : nil
        // Something else may be the headline: why the session ended still belongs here.
        let ending = s.endedWithTask && short.1 != .neutral && s.task?.endedBadly != true ? "The session ended when \(s.task?.name ?? "the task") exited." : nil
        let awake = [stayed, ending].compactMap(\.self).isEmpty ? nil : [stayed, ending].compactMap(\.self).joined(separator: " ")
        func join(_ parts: String?...) -> String? {
            let text = parts.compactMap(\.self).joined(separator: " ")
            return text.isEmpty ? nil : text
        }
        let serious = findings.filter { $0.tone.rawValue >= Tone.attention.rawValue }.map(\.kind)
        if let r = s.transferWatch?.recoveries?.last, Set(serious).isSubset(of: [.unreachable, .lowActivity]) {
            let unanswered = findings.first { $0.kind == .unreachable }.map { "\($0.title)." }
            return (TransferWatchDisplay.sequence(r, time: time), join(awake, unanswered), short.1)
        }
        if let log, log.interruptionCount == 1, let i = log.interruptions.first {
            if i.failedChecks == 1, serious == [.unreachable] {
                let ok = s.checksSucceeded, isFirst = i.lastResponseBefore == nil && log.gapCount == 0
                let rest = ok == 0 ? "" : ok == 1 ? " The \(isFirst ? "next" : "other") check succeeded." : " The \(isFirst ? "next" : "other") \(ok) checks succeeded."
                let when = "The \(isFirst ? "first check" : "check") at \(display.precise(i.firstFailure)) got no answer" + (ConnectivityDisplay.verb(i) == "timed out" ? " in time" : "")
                    + (i.nextResponse.map { "; the endpoint responded at \(display.precise($0))." } ?? ".")
                return ("One check \(ConnectivityDisplay.verb(i)).\(rest)", join(awake, when), short.1)
            }
            if i.failedChecks > 1, let back = i.nextResponse, Set(serious).isSubset(of: [.unreachable, .lowActivity]) {
                var text = "The endpoint responded again at \(time(back))."
                if let low = s.transferWatch?.periods.last, serious.contains(.lowActivity) {
                    let name = "\(low.direction.title) activity"
                    text += low.resumed ? " \(name) resumed around \(time(low.end))." : " \(name) didn't resume while it was measured."
                }
                return (text, join(awake, "\(word(i.failedChecks)) checks went unanswered between \(time(i.firstFailure)) and \(time(back))."), short.1)
            }
        }
        // One finding: its explanation. Several: the event list has them all.
        let first = findings.first { $0.tone == short.1 }
        // Mouse Jiggler has no line in the event list, so it is always explained here.
        let mouse = serious.count > 1 ? findings.first { $0.kind == .mouseStill }.map { "\($0.title). \($0.detail ?? "")" } : nil
        return (short.0 + ".", join(awake, serious.count > 1 ? mouse : first?.detail), short.1)
    }

    private static func headline(_ findings: [Finding]) -> (String, Tone) {
        guard let first = findings.max(by: { $0.tone.rawValue < $1.tone.rawValue }) else { return ("Nothing recorded", .neutral) }
        // The first one of the most serious kind; `max` returns the last.
        let top = findings.first { $0.tone == first.tone } ?? first
        let more = findings.filter { $0.tone.rawValue >= Tone.attention.rawValue }.count - 1
        return (more > 0 ? "\(top.title), and \(more) more to review" : top.title, top.tone)
    }

    /// Local time as the user's settings show it. A session of a day or more also needs the weekday.
    static func clock(sessionLength: TimeInterval) -> (Date) -> String {
        { date in
            let clock = date.formatted(date: .omitted, time: .shortened)
            return sessionLength < 86_400 ? clock : date.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
        }
    }

    // MARK: Findings

    private static func findings(_ s: SessionSummary, isRunning: Bool, time: (Date) -> String, display: ConnectivityDisplay) -> [Finding] {
        var found: [Finding] = []
        func add(_ kind: Kind, _ tone: Tone, _ title: String, _ detail: String? = nil) {
            found.append(Finding(kind: kind, tone: tone, title: title, detail: detail))
        }
        func length(_ seconds: TimeInterval) -> String { ConnectivityDisplay.duration(seconds) }
        let timeline = s.timeline.flatMap { $0.length >= 1 ? $0 : nil }, log = s.connectivityLog
        let total = timeline?.buckets.reduce(TimelineBucket(), +)

        if s.isIncomplete == true {
            add(.endedUnexpectedly, .problem, "Ended unexpectedly",
                "The app closed without stopping this session, for example after a crash, a restart or an empty battery. What happened after \(time(s.end)) is not known.")
        }
        if let task = s.task { add(.task, task.endedBadly ? .attention : .neutral, Self.title(task), Self.explanation(task, s, isRunning: isRunning, time: time)) }
        // With a task, its finding already says why the session ended.
        if let end = s.automaticEnd, !s.endedWithTask { add(.endedAutomatically, end.kind == .lowBattery ? .attention : .neutral, end.title, end.explanation) }
        if let offline = total?.offline, offline >= 1 {
            add(.noNetwork, .problem, "No network connection for \(length(Double(offline)))",
                "macOS reported that this Mac had no network, such as Wi-Fi or a cable.")
        }
        if let log, let longest = log.longestInterruption {
            let several = log.interruptions.contains { $0.failedChecks > 1 }
            let title = !several ? (log.interruptionCount == 1 ? "1 check \(ConnectivityDisplay.verb(longest))" : "\(log.interruptionCount) single checks got no response")
                : log.interruptionCount == 1 ? "\(longest.failedChecks) checks in a row got no response"
                : "\(log.unansweredChecks) checks got no response, in \(log.interruptionCount) periods"
            let ongoing = isRunning && longest.nextResponse == nil && s.end.timeIntervalSince(longest.lastFailure) < 2 * log.checkInterval
            let parts = [(log.interruptionCount > 1 ? "Longest: " : "") + display.title(longest, ongoing: ongoing),
                         ConnectivityDisplay.network(longest), ConnectivityDisplay.failure(longest)]
            add(.unreachable, several ? .problem : .attention, title, parts.compactMap(\.self).joined(separator: ". ") + ".")
        }
        if let log, s.checksFailed > log.unansweredChecks {
            let count = s.checksFailed - log.unansweredChecks
            add(.httpErrors, .attention, "\(count) \(count == 1 ? "check" : "checks") answered with an error",
                "The endpoint responded, so the connection worked, but not with a success (HTTP 2xx).")
        }
        let asleep = total.map { Double($0.asleep) } ?? log?.unmonitored(.systemSleep) ?? 0
        if asleep >= 1 {
            let keptAwake = s.modules.contains("Keep Awake")
            add(.slept, keptAwake ? .attention : .neutral, "Mac asleep for \(length(asleep))",
                keptAwake ? "Keep Awake prevents idle sleep only. Closing the lid, choosing Sleep or a low battery still puts the Mac to sleep. Nothing was monitored meanwhile."
                    : "Nothing was monitored meanwhile.")
        }
        let inactive = total.map { Double($0.inactive) } ?? log?.unmonitored(.sessionInactive) ?? 0
        if inactive >= 1 { add(.otherUser, .neutral, "Paused for \(length(inactive)) while another user was active") }
        let unseen = timeline.map { t in max(0, t.length - Double(total!.running + total!.asleep + total!.inactive)) } ?? 0
        let unknown = max(unseen > 2 ? unseen : 0, log?.unmonitored(.unknown) ?? 0)
        if unknown >= 1 {
            add(.notRecorded, .attention, "Monitoring gap of \(length(unknown)), cause unknown",
                "The app recorded nothing in that time, so it says neither that the connection was up nor that it was down.")
        }
        if let off = log?.unmonitored(.checksOff), off >= 60 { add(.checksOff, .neutral, "Connectivity was switched off for \(length(off))") }
        // Skips while the mouse was in use are normal. A single failed move among good ones is, too.
        if let mouse = s.mouse, mouse.withoutPermission > 0 || (mouse.moved == 0 && mouse.failed > 0) {
            add(.mouseStill, .attention, mouse.moved == 0 ? "Mouse Jiggler didn't move the pointer" : "Mouse Jiggler didn't work for part of the session",
                (mouse.withoutPermission > 0 ? "This copy of the app had no Accessibility permission." : "The pointer stayed where it was.")
                    + " Without movement macOS can turn the display off and lock the Mac.")
        }
        for direction in s.transferWatch?.directions ?? [] {
            guard let watch = s.transferWatch else { break }
            if let r = watch.recoveries?.last(where: { $0.direction == direction }) {
                add(.lowActivity, .attention, "\(direction.title) activity stayed low after the endpoint responded again",
                    TransferWatchDisplay.sequence(r, time: time) + " The first check without a response was at \(time(r.firstFailure)). Low is below \(watch.thresholdKB) KB/s on average for the whole Mac.")
                continue
            }
            let result = TransferWatchDisplay.result(watch, direction, end: s.end, isRunning: isRunning, time: time)
            switch result.kind {
            // The reason why the session ended isn't a second thing to look at.
            case .low where s.endedBecauseOfLowActivity && watch.periods.filter { $0.direction == direction }.count == 1: break
            case .low: add(.lowActivity, .attention, result.title, result.detail)
            case .notActive: add(.noActivity, .neutral, result.title, result.detail)
            case .steady, .unknown: break
            }
        }

        if !found.contains(where: { $0.tone.rawValue >= Tone.attention.rawValue }) {
            let checks = s.checksSucceeded + s.checksFailed
            let answered = checks == 0 ? nil : checks == 1 ? "The check was answered." : "All \(checks) checks were answered."
            if timeline != nil {
                let missing = AppSettings.missing(connection: !s.modules.contains("Connectivity"), traffic: !s.modules.contains("Network Monitor"))
                let unseen = missing.map { "\($0.text) \($0.isPlural ? "weren't" : "wasn't") recorded." }
                let detail = [answered, unseen].compactMap(\.self).joined(separator: " ").nonEmpty
                // Only sleep was watched, so that is all it says.
                let onlySleep = !isRunning && missing?.isPlural == true && Self.stayedAwake(s)
                found.insert(Finding(kind: .nothingUnusual, tone: .good,
                                     title: onlySleep ? Self.stayedAwakeTitle : isRunning ? "Nothing unusual so far" : "Nothing unusual was observed", detail: detail), at: 0)
            } else if log != nil {
                found.insert(Finding(kind: .nothingUnusual, tone: .good, title: "Every check got a response", detail: answered), at: 0)
            } else {
                found.insert(Finding(kind: .totalsOnly, tone: .neutral, title: "Only totals were recorded",
                                     detail: s.checksFailed > 0 ? "\(s.checksFailed) of \(checks) checks failed. When and why wasn't recorded." : nil), at: 0)
            }
        }
        return found
    }

    private static let stayedAwakeTitle = "The Mac stayed awake"

    /// Seen awake for the whole session, not only "no sleep noticed".
    private static func stayedAwake(_ s: SessionSummary) -> Bool {
        guard let timeline = s.timeline, timeline.length >= 1 else { return false }
        let total = timeline.buckets.reduce(TimelineBucket(), +)
        return total.asleep < 1 && total.running >= Float(timeline.length) * 0.99 - 2
    }

    // MARK: Facts

    /// The same questions in the same order for every session.
    private static func facts(_ s: SessionSummary, isRunning: Bool, time: (Date) -> String) -> [Fact] {
        func length(_ seconds: some BinaryFloatingPoint) -> String { ConnectivityDisplay.duration(Double(seconds)) }
        var facts: [Fact] = []
        let timeline = s.timeline.flatMap { $0.length >= 1 ? $0 : nil }, total = timeline?.buckets.reduce(TimelineBucket(), +), log = s.connectivityLog

        if let timeline, let total {
            let gap = max(0, timeline.length - Double(total.running + total.asleep + total.inactive))
            let notes = [gap > 2 ? "Nothing recorded for \(length(gap))" : nil, total.inactive >= 1 ? "Paused for \(length(total.inactive)) while another user was active" : nil]
                .compactMap(\.self).joined(separator: ". ").nonEmpty
            if total.asleep >= 1 {
                facts.append(Fact(kind: .mac, value: "Asleep for \(length(total.asleep))", detail: notes, tone: s.modules.contains("Keep Awake") ? .attention : .neutral))
            } else {
                facts.append(Fact(kind: .mac, value: stayedAwake(s) ? (isRunning ? "Awake so far" : "Stayed awake") : "No sleep seen", detail: notes, tone: gap > 2 ? .attention : notes == nil ? .good : .neutral))
            }
        } else if let asleep = log?.unmonitored(.systemSleep), asleep >= 1 {
            facts.append(Fact(kind: .mac, value: "Asleep for \(length(asleep))", tone: .attention))
        } else {
            facts.append(Fact(kind: .mac, value: "Not recorded", tone: .neutral, isMissing: true))
        }

        let checks = s.checksSucceeded + s.checksFailed, offline = Double(total?.offline ?? 0)
        if checks > 0 {
            let silent = log?.unansweredChecks ?? s.checksFailed, errors = s.checksFailed - silent
            let notes = [offline >= 1 ? "No network for \(length(offline))" : nil, errors > 0 ? "\(errors) answered with an error" : nil].compactMap(\.self).joined(separator: ". ").nonEmpty
            // Before 0.5.0 nothing told a silent address from one that answered with an error.
            let value = silent > 0 ? "\(silent) of \(checks) checks " + (log == nil ? "failed" : "got no answer") : checks == 1 ? "The check was answered" : "All \(checks) checks were answered"
            facts.append(Fact(kind: .connection, value: value, detail: notes, tone: silent > 0 || notes != nil ? .attention : .good))
        } else {
            let wasOn = s.modules.contains("Connectivity")
            facts.append(Fact(kind: .connection, value: wasOn ? "No check finished" : "Not recorded", detail: offline >= 1 ? "No network for \(length(offline))" : nil, tone: .neutral, isMissing: true))
        }

        if let transfer = s.macTransfer {
            facts.append(Fact(kind: .traffic, value: "\(StatFormat.bytes(transfer.up)) up, \(StatFormat.bytes(transfer.down)) down", detail: "All apps together", tone: .neutral))
        } else {
            facts.append(Fact(kind: .traffic, value: s.modules.contains("Network Monitor") ? "Not measured" : "Not recorded", tone: .neutral, isMissing: true))
        }

        // A Mac without a battery and an older session have nothing to say here.
        if let power = s.power {
            let n = power.disconnections, range = "Battery \(power.startPercent)% to \(power.endPercent)%" + (power.lowestPercent < min(power.startPercent, power.endPercent) ? ", lowest \(power.lowestPercent)%" : "")
            let value = n > 0 ? "Adapter disconnected " + (n == 1 ? "once" : "\(n) times") : power.startedOnBattery ? "On battery at the start" : "On the power adapter"
            facts.append(Fact(kind: .power, value: value, detail: range, tone: .neutral))
        }

        if let task = s.task {
            let isKnown = task.exitedAt != nil
            facts.append(Fact(kind: .task, value: "\(task.name): " + TaskDisplay.status(task, isRunning: isRunning, time: time).lowercasedFirst,
                              detail: isKnown && TaskDisplay.result(task) == nil ? "Exit status not known" : nil, tone: task.endedBadly ? .attention : .neutral))
        }

        if !isRunning {
            facts.append(Fact(kind: .end, value: s.endTitle, detail: s.isIncomplete == true ? "Last saved at \(time(s.end))" : nil,
                              tone: s.isIncomplete == true ? .problem : s.automaticEnd?.kind == .lowBattery ? .attention : .neutral))
        }
        return facts
    }

    /// "make exited with status 2", "ffmpeg exited", "Xcode didn't exit during the session"
    private static func title(_ task: TaskLog) -> String {
        if task.exitedAt == nil { return task.unfollowedAt == nil ? "\(task.name) wasn't seen to exit" : "\(task.name) was followed for part of the session" }
        if let signal = task.signal { return "\(task.name) was ended by signal \(signal)" }
        return task.exitStatus.map { "\(task.name) exited with status \($0)" } ?? "\(task.name) exited"
    }

    private static func explanation(_ task: TaskLog, _ s: SessionSummary, isRunning: Bool, time: (Date) -> String) -> String {
        guard let exited = task.exitedAt else {
            if let date = task.unfollowedAt { return "You stopped following \(task.name) at \(time(date)). What it did after that wasn't recorded." }
            if isRunning { return "It is still running." }
            return s.isIncomplete == true ? "The app closed first, so it isn't known what became of it." : "It was still running when the session ended. The app doesn't stop it."
        }
        var text = "\(task.name) ended at \(time(exited))" + (s.endedWithTask && task.othersLeft ?? 0 == 0 ? ", and that ended the session." : ".")
        if let n = task.othersLeft, n > 0 {
            text += " \(n == 1 ? "1 process" : "\(n) processes") it had started went on"
                + (task.othersEndedAt.map { " until \(time($0))" + (s.endedWithTask ? ", and then the session ended." : ".") } ?? ", and no end was seen.")
        }
        if task.exitStatus == 0 { return text + " By convention 0 means success. The app didn't look at the result." }
        if task.endedBadly { return text + (task.signal == nil ? " By convention anything but 0 means a problem. The output of the command explains it." : " A signal can come from Control-C, from another program or from a crash.") }
        return text + " " + TaskDisplay.caveat
    }

    private static func limits(_ s: SessionSummary) -> [String] {
        var text: [String] = []
        if s.timeline == nil { text.append("This session is from an older version, which didn't record its course: sleep, lost networks and monitoring gaps may be missing.") }
        if !s.modules.contains("Connectivity") {
            text.append("Connectivity was off, so it isn't known whether anything could be reached.")
        } else if let log = s.connectivityLog {
            text.append("One endpoint was checked every \(StatFormat.seconds(log.checkInterval)). A short drop between two checks isn't seen, and a check without a response doesn't mean that the internet was down.")
        } else if s.checksSucceeded + s.checksFailed > 0 {
            text.append("When checks failed wasn't recorded.")
        }
        if !s.modules.contains("Network Monitor") {
            text.append("Network Monitor was off, so traffic wasn't measured.")
        } else if s.macTransfer != nil {
            text.append("Traffic is the total of this Mac, all apps together. It doesn't show whether a particular upload or download finished.")
        }
        return text
    }

    // MARK: Entries

    /// Kinds that end the state another one began. The first line gets the length.
    static let ends: [TimelineEvent.Kind: TimelineEvent.Kind] = [
        .sleep: .wake, .userAway: .userBack, .networkLost: .networkBack, .endpointLost: .endpointBack, .httpErrors: .httpOK]

    private static func entries(_ s: SessionSummary, isRunning: Bool, time: (Date) -> String) -> ([Entry], Int) {
        guard let timeline = s.timeline, timeline.length >= 1 else { return ([], 0) }
        var lines: [(entry: Entry, weight: Int)] = []
        func add(_ offset: TimeInterval?, _ when: String, _ title: String, _ detail: String?, _ symbol: String, _ tone: Tone, _ weight: Int) {
            lines.append((Entry(id: 0, offset: offset, time: when, title: title, detail: detail, symbol: symbol, tone: tone), weight))
        }
        let events = timeline.events, periods = s.connectivityLog?.interruptions ?? []

        // Checks: from the log, which knows how many failed in a row and when the first one began.
        for i in periods {
            let start = timeline.offset(of: i.firstFailure), single = i.failedChecks == 1
            add(start, time(i.firstFailure), single ? "Check \(ConnectivityDisplay.verb(i))" : "First unanswered check",
                single ? "1 of \(s.checksSucceeded + s.checksFailed) checks" : "\(i.failedChecks) unanswered checks" + (i.nextResponse == nil ? ", no end observed" : ""), "exclamationmark.circle", .attention, 4)
            if let next = i.nextResponse {
                let offset = timeline.offset(of: next), check = timeline.check(endingAt: offset)
                add(offset, time(next), single ? "Next check got a response" : "Endpoint responded again",
                    check?.status.map { "HTTP \($0)" } ?? "\(ConnectivityDisplay.duration(i.estimatedDuration)) after the \(single ? "failed" : "first failed") check",
                    "checkmark.circle", .good, 3)
            }
        }
        func isListed(_ event: TimelineEvent) -> Bool {
            // The last line says it, with the reason.
            event.kind == .autoStopped || event.kind == .batteryStopped || periods.contains { i in
                event.kind == .endpointLost ? (timeline.offset(of: i.firstFailure) - 1...timeline.offset(of: i.lastFailure) + 1).contains(event.offset)
                    : event.kind == .endpointBack && i.nextResponse.map { abs(timeline.offset(of: $0) - event.offset) < 2 } == true
            }
        }
        var used = Set<Int>()
        for (n, event) in events.enumerated() where !isListed(event) {
            var detail = event.kind == .powerConnected || event.kind == .powerDisconnected ? event.detail.map { "Battery at " + $0 } : nil
            if event.kind == .taskExited, let task = s.task {
                detail = TaskDisplay.result(task) ?? task.othersLeft.flatMap { $0 > 0 ? "\(TaskDisplay.processes($0)) it had started went on" : nil }
            }
            if let end = ends[event.kind] {
                if let m = events.indices.first(where: { $0 > n && events[$0].kind == end && !used.contains($0) }) {
                    used.insert(m)
                    detail = (event.kind.isEstimated ? "About " : "For ") + ConnectivityDisplay.duration(events[m].offset - event.offset)
                } else {
                    detail = isRunning ? "Still going on, or the end wasn't seen" : "No end was observed"
                }
            } else if event.kind == .uploadLow || event.kind == .downloadLow, let watch = s.transferWatch {
                let direction: TransferDirection = event.kind == .uploadLow ? .upload : .download
                if let period = watch.periods.first(where: { $0.direction == direction && abs(timeline.offset(of: $0.start) - event.offset) < 5 }) {
                    detail = ConnectivityDisplay.duration(period.duration) + " of low traffic" + (period.resumed ? "" : " or longer")
                }
            } else if event.kind == .uploadActive || event.kind == .downloadActive,
                      let back = periods.compactMap(\.nextResponse).map(timeline.offset(of:)).last(where: { $0 <= event.offset }),
                      event.offset - back <= 3_600 {
                detail = ConnectivityDisplay.duration(event.offset - back) + " after the endpoint responded"
            }
            let (tone, weight) = importance(event.kind)
            add(event.offset, (event.kind.isEstimated ? "≈ " : "") + time(timeline.date(event.offset)), event.title, detail, event.symbol, tone, weight)
        }
        for gap in s.connectivityLog?.gaps ?? [] where gap.cause == .unknown {
            add(timeline.offset(of: gap.start), "≈ " + time(gap.start), "Monitoring gap, cause unknown",
                "Nothing was recorded for about " + ConnectivityDisplay.duration(gap.duration), "questionmark.circle", .attention, 3)
        }
        // The least important ones go first when there are too many, network changes before the rest.
        let room = maximumEntries - 2
        var hidden = 0
        while lines.count > room, let least = lines.indices.min(by: { lines[$0].weight < lines[$1].weight }) {
            lines.remove(at: least)
            hidden += 1
        }
        lines.sort { ($0.entry.offset ?? 0) < ($1.entry.offset ?? 0) }
        lines.insert((Entry(id: 0, time: time(s.start), title: s.origin == .scheduled ? "Session started by the schedule" : "Session started",
                            symbol: "play.circle", tone: .neutral), 9), at: 0)
        if !isRunning {
            let lost = s.isIncomplete == true
            add(nil, time(s.end), lost ? "Last saved state" : s.automaticEnd?.title ?? "Session ended",
                lost ? "What happened after it is not known" : s.automaticEnd?.explanation ?? s.endReason.title,
                lost ? "exclamationmark.triangle" : "stop.circle", lost ? .problem : .neutral, 9)
        }
        let entries = lines.enumerated().map { n, line in
            var entry = line.entry
            entry.id = n
            return entry
        }
        return (entries, hidden + timeline.droppedEvents)
    }

    private static func importance(_ kind: TimelineEvent.Kind) -> (Tone, weight: Int) {
        switch kind {
        case .networkLost, .endpointLost: (.attention, 4)
        case .sleep, .httpErrors: (.attention, 3)
        case .uploadLow, .downloadLow, .uploadStillLow, .downloadStillLow: (.attention, 3)
        case .uploadActive, .downloadActive, .networkBack, .endpointBack, .httpOK, .wake: (.good, 2)
        case .batteryLow: (.attention, 3)
        case .taskExited: (.neutral, 5)
        case .taskFollowed, .taskUnfollowed, .taskOthersEnded: (.neutral, 3)
        case .uploadStart, .downloadStart, .userAway, .powerConnected, .powerDisconnected: (.neutral, 2)
        case .moduleOn, .moduleOff, .clockChanged, .userBack, .extended, .autoStopped, .batteryStopped: (.neutral, 1)
        case .networkChanged, .other: (.neutral, 0)
        }
    }

    // MARK: Text

    /// For a message: the answer and the main figures. It holds no address and no endpoint.
    public var summaryText: String {
        var lines = [title, "\(period) · \(StatFormat.compactDuration(duration))" + (paused >= 1 ? " (\(StatFormat.compactDuration(paused)) paused)" : ""), "", headline]
        if let detail { lines.append(detail) }
        lines.append("")
        lines += facts.map { "\($0.kind.rawValue): \($0.value)" + ($0.detail.map { " (\($0.lowercasedFirst))" } ?? "") }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// Everything, for copying. It holds no address and no endpoint.
    public var text: String {
        var lines = [summaryText.trimmingCharacters(in: .newlines)]
        // A single finding is what the summary already says.
        if findings.count > 1 { lines += [""] + findings.map { "• " + $0.title + ($0.detail.map { ". " + $0 } ?? "") } }
        if !entries.isEmpty {
            lines += ["", "What happened"]
            lines += entries.map { "\($0.time)  \($0.title)" + ($0.detail.map { " (\($0))" } ?? "") }
            if hiddenEntries > 0 { lines.append("\(hiddenEntries) less important events are not listed.") }
        }
        if !limits.isEmpty { lines += ["", "About these measurements"] + limits.map { "• " + $0 } }
        return lines.joined(separator: "\n") + "\n"
    }
}
