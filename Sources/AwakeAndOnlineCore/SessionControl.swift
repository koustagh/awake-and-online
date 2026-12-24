import Foundation

/// What the command line tool asks the running app. It travels over a `ControlPort`, on this Mac only.
public struct ControlRequest: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable { case start, status, stop, finished }

    public var action: Action
    public var name: String?
    /// For `run`: the command, by its file name only.
    public var command: String?
    public var process: ProcessIdentity?
    /// For `finished`.
    public var session: UUID?
    public var exitStatus: Int?
    public var signal: Int?

    public init(_ action: Action, name: String? = nil) { (self.action, self.name) = (action, name) }
}

public struct ControlReply: Codable, Equatable, Sendable {
    public var isDone: Bool
    public var message: String
    /// The running session, if there is one.
    public var session: UUID?

    public init(isDone: Bool, message: String, session: UUID? = nil) { (self.isDone, self.message, self.session) = (isDone, message, session) }
}

public extension SessionController {
    /// Answers one request. A running session is never replaced or changed by `start`.
    func handle(_ request: ControlRequest) -> ControlReply {
        switch request.action {
        case .status:
            return ControlReply(isDone: true, message: statusText, session: currentSession)
        case .stop:
            guard state != .stopped else { return ControlReply(isDone: true, message: "No session is running.") }
            let name = sessionName, running = task.flatMap { taskLog?.exitedAt == nil ? $0.name : nil }
            stop()
            return ControlReply(isDone: true, message: "Session stopped" + (name.map { ": \($0)" } ?? "") + "." + (running.map { " \($0) was left alone." } ?? ""))
        case .start:
            guard state == .stopped else {
                return ControlReply(isDone: false, message: "A session is already running" + (sessionName.map { ": \($0)" } ?? "") + ". It wasn't changed. Stop it first.", session: currentSession)
            }
            var command: SessionTask?
            if let process = request.process {
                command = SessionTask(process: process, name: SessionName.clean(request.command ?? "") ?? "Command", kind: .command, isSupervised: true)
            }
            guard start(name: request.name ?? command?.name, command: command) else {
                return ControlReply(isDone: false, message: lastError ?? "The session couldn't start.")
            }
            return ControlReply(isDone: true, message: statusText, session: currentSession)
        case .finished:
            let isDone = request.session.map { commandFinished(session: $0, status: request.exitStatus, signal: request.signal) } ?? false
            return ControlReply(isDone: isDone, message: "")
        }
    }

    /// The session in a few lines. It names no address.
    private var statusText: String {
        guard state != .stopped, let startedAt, let latest = latestSession?.summary else { return "No session is running." }
        let time = TransferWatchDisplay.clock
        var lines = [(state == .suspended ? "Paused" : "Running") + ": " + latest.title]
        lines.append("Started: \(time(startedAt)), \(StatFormat.compactDuration(latest.duration)) ago")
        if let taskLog { lines.append("Task: \(taskLog.name). \(TaskDisplay.status(taskLog, isRunning: true))") }
        var ends: [String] = []
        if let end = endsAt ?? scheduledEnd { ends.append("at " + SessionEnd.text(end, from: latest.end, calendar: calendar)) }
        if let task, task.isSupervised { ends.append("when \(task.name) exits") }
        if let rules = SessionRules.summary(settings, task: task) { ends.append(rules) }
        lines.append("Ends: " + (ends.isEmpty ? "when you stop it" : ends.joined(separator: ", or ")))
        lines.append("Keep Awake: " + (keepAwakeHeld != nil ? "on" : settings.keepAwakeEnabled ? "paused" : "off"))
        if settings.probeEnabled { lines.append("Connection: " + SessionDisplay.connectivityHeadline(connectivity, enabled: true)) }
        return lines.joined(separator: "\n")
    }
}
