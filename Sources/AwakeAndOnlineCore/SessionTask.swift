import Foundation

/// One particular process. macOS reuses process numbers, so the number counts only together with
/// the time at which the process started. Changing the clock doesn't change that time.
public struct ProcessIdentity: Hashable, Codable, Sendable {
    public var pid: Int32
    public var startSeconds: Int
    public var startMicroseconds: Int32

    public init(pid: Int32, startSeconds: Int, startMicroseconds: Int32) {
        (self.pid, self.startSeconds, self.startMicroseconds) = (pid, startSeconds, startMicroseconds)
    }

    public var startedAt: Date { Date(timeIntervalSince1970: Double(startSeconds) + Double(startMicroseconds) / 1_000_000) }
}

/// The app or command a session follows. Never its arguments, path, folder or environment.
public struct SessionTask: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case app, command }

    public var process: ProcessIdentity
    public var name: String
    public var kind: Kind
    /// Only to tell two commands apart in the list: the app they run in. Not stored.
    public var context: String?
    /// The process began its own process group, so what it leaves behind can be recognized.
    public var leadsGroup: Bool
    /// Started by `awake-and-online run`, which reports the exit status.
    public var isSupervised: Bool

    public var id: ProcessIdentity { process }

    public init(process: ProcessIdentity, name: String, kind: Kind, context: String? = nil, leadsGroup: Bool = false, isSupervised: Bool = false) {
        (self.process, self.name, self.kind) = (process, name, kind)
        (self.context, self.leadsGroup, self.isSupervised) = (context, leadsGroup, isSupervised)
    }
}

/// What a session keeps about its task: a name and what was seen. Since 1.2.0.
public struct TaskLog: Codable, Equatable, Sendable {
    public var name: String
    public var followedAt: Date
    /// When macOS said that the process had ended; nil when that wasn't seen.
    public var exitedAt: Date?
    /// Processes of its group that went on after it, and when the last of them ended.
    public var othersLeft: Int?
    public var othersEndedAt: Date?
    /// Only from `awake-and-online run`: the real exit status, or the signal that ended the command.
    public var exitStatus: Int?
    public var signal: Int?
    /// The user stopped following it during the session.
    public var unfollowedAt: Date?

    init(name: String, followedAt: Date) { (self.name, self.followedAt) = (name, followedAt) }

    /// Never fails: an unreadable part must not make the whole history unreadable.
    public init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        name = (try? c?.decode(String.self, forKey: .name)) ?? "Task"
        followedAt = (try? c?.decode(Date.self, forKey: .followedAt)) ?? .distantPast
        exitedAt = try? c?.decodeIfPresent(Date.self, forKey: .exitedAt)
        othersLeft = try? c?.decodeIfPresent(Int.self, forKey: .othersLeft)
        othersEndedAt = try? c?.decodeIfPresent(Date.self, forKey: .othersEndedAt)
        exitStatus = try? c?.decodeIfPresent(Int.self, forKey: .exitStatus)
        signal = try? c?.decodeIfPresent(Int.self, forKey: .signal)
        unfollowedAt = try? c?.decodeIfPresent(Date.self, forKey: .unfollowedAt)
    }

    /// The process, and everything it left in its group, has ended.
    public var isOver: Bool { exitedAt != nil && ((othersLeft ?? 0) == 0 || othersEndedAt != nil) }
    /// An exit status other than 0, or a signal: worth a look. Only known for `run`.
    public var endedBadly: Bool { signal != nil || (exitStatus ?? 0) != 0 }
}

/// All wording about tasks. An exit is an exit: it never says that the work succeeded.
public enum TaskDisplay {
    static let caveat = "The app sees that a process ended, not whether its work succeeded."

    /// "Exit status 2", "Ended by signal 15 (SIGTERM)"; nil when it isn't known.
    public static func result(_ log: TaskLog) -> String? {
        if let signal = log.signal { return "Ended by signal \(signal)" + (names[signal].map { " (\($0))" } ?? "") }
        return log.exitStatus.map { "Exit status \($0)" }
    }

    /// The task in one line, for the menu and Details.
    public static func status(_ log: TaskLog, isRunning: Bool, time: (Date) -> String = TransferWatchDisplay.clock) -> String {
        if let exited = log.exitedAt {
            let left = log.othersLeft ?? 0
            if left > 0, log.othersEndedAt == nil {
                return "Exited at \(time(exited)), but \(processes(left)) it started \(left == 1 ? "was" : "were") still running"
            }
            return "Exited at \(time(log.othersEndedAt ?? exited))" + (result(log).map { ". \($0)" } ?? "")
        }
        if let date = log.unfollowedAt { return "Not followed since \(time(date))" }
        return isRunning ? "Running" : "No exit was seen during the session"
    }

    /// Tells two processes with the same name apart: "Terminal, since 22:14".
    public static func detail(_ task: SessionTask, time: (Date) -> String = TransferWatchDisplay.clock) -> String? {
        task.kind == .app ? nil : [task.context, "since " + time(task.process.startedAt)].compactMap(\.self).joined(separator: ", ")
    }

    static func processes(_ n: Int) -> String { n == 1 ? "1 process" : "\(n) processes" }

    private static let names = [1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL",
                                10: "SIGBUS", 11: "SIGSEGV", 13: "SIGPIPE", 14: "SIGALRM", 15: "SIGTERM"]
}
