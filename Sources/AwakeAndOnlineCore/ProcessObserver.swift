import AppKit
import Darwin

/// What the session needs to know about processes. Injected, so tests decide what exits and when.
@MainActor
public protocol ProcessObserving: AnyObject {
    /// Apps and commands to choose from. Read only when the user opens the list.
    func candidates() -> [SessionTask]
    /// This very process still runs.
    func isRunning(_ process: ProcessIdentity) -> Bool
    /// Processes still in the group that `pid` led.
    func group(of pid: Int32) -> [ProcessIdentity]
    /// Calls back once when the process ends, at once if it already has.
    func watch(_ process: ProcessIdentity, onExit: @escaping @MainActor () -> Void)
    func stopWatching()
}

/// Reads the process table (`sysctl`) and lets the kernel report an exit (`DispatchSourceProcess`).
/// There is no polling, no permission and no signal to any process.
@MainActor
public final class SystemProcesses: ProcessObserving {
    private var sources: [ProcessIdentity: any DispatchSourceProcess] = [:]

    public init() {}

    public func isRunning(_ process: ProcessIdentity) -> Bool { Self.identity(of: process.pid) == process }

    public func group(of pid: Int32) -> [ProcessIdentity] {
        Self.table(KERN_PROC_PGRP, pid).filter { !$0.isZombie }.map(\.identity)
    }

    public func watch(_ process: ProcessIdentity, onExit: @escaping @MainActor () -> Void) {
        guard sources[process] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: .main)
        let finish = { @MainActor [weak self] in
            guard let self, let source = sources.removeValue(forKey: process) else { return }
            source.cancel()
            onExit()
        }
        source.setEventHandler { MainActor.assumeIsolated(finish) }
        // The number may have gone to another process just before the kernel began to watch it.
        source.setRegistrationHandler { MainActor.assumeIsolated { if Self.identity(of: process.pid) != process { finish() } } }
        sources[process] = source
        source.activate()
    }

    public func stopWatching() {
        for source in sources.values { source.cancel() }
        sources = [:]
    }

    /// nil when there is no such process, or only its remains.
    public nonisolated static func identity(of pid: Int32) -> ProcessIdentity? {
        table(KERN_PROC_PID, pid).first { $0.identity.pid == pid && !$0.isZombie }?.identity
    }

    // MARK: List

    private nonisolated static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "pwsh"]
    nonisolated static let maximumCommands = 40

    public func candidates() -> [SessionTask] {
        let own = getpid()
        let running = NSWorkspace.shared.runningApplications
        let apps = running.filter { $0.activationPolicy == .regular && $0.processIdentifier != own }
        let table = Dictionary(Self.table(KERN_PROC_ALL, 0).map { ($0.identity.pid, $0) }) { a, _ in a }
        let names = Dictionary(running.compactMap { app in app.localizedName.map { (app.processIdentifier, $0) } }) { a, _ in a }
        let list = apps.compactMap { app -> SessionTask? in
            guard let entry = table[app.processIdentifier], !entry.isZombie, let name = app.localizedName else { return nil }
            return SessionTask(process: entry.identity, name: name, kind: .app)
        }
        return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } + Self.commands(table, apps: names, uid: getuid(), own: own)
    }

    /// Commands of this user that belong to a terminal: not the shells waiting for input. What was
    /// typed there comes before what it started, the latest first.
    nonisolated static func commands(_ table: [Int32: Entry], apps: [Int32: String], uid: uid_t, own: Int32) -> [SessionTask] {
        var found: [(task: SessionTask, depth: Int)] = []
        for entry in table.values where entry.uid == uid && !entry.isZombie && entry.identity.pid != own && apps[entry.identity.pid] == nil {
            if shells.contains(entry.name), !shells.contains(table[entry.parent]?.name ?? "") { continue }
            var next: Int32? = entry.identity.pid, depth = 0, hasTerminal = false, app: String?
            while let pid = next, pid > 1, depth < 40, app == nil, let ancestor = table[pid] {
                if ancestor.hasTerminal { hasTerminal = true }
                app = apps[pid]
                next = ancestor.parent
                depth += 1
            }
            guard hasTerminal else { continue }
            found.append((SessionTask(process: entry.identity, name: entry.name, kind: .command, context: app, leadsGroup: entry.group == entry.identity.pid), depth))
        }
        return found.sorted { ($0.depth, $1.task.process.startedAt, $0.task.process.pid) < ($1.depth, $0.task.process.startedAt, $1.task.process.pid) }
            .prefix(maximumCommands).map(\.task)
    }

    // MARK: Process table

    struct Entry {
        var identity: ProcessIdentity
        var name: String
        var parent: Int32, group: Int32
        var uid: uid_t
        var hasTerminal: Bool, isZombie: Bool
    }

    /// Without arguments, environment and paths: those are other calls, which the app never makes.
    nonisolated static func table(_ kind: Int32, _ value: Int32) -> [Entry] {
        var mib = [CTL_KERN, KERN_PROC, kind, value]
        let stride = MemoryLayout<kinfo_proc>.stride
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return [] }
            // Processes may start between the two calls.
            var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 16)
            size = list.count * stride
            if sysctl(&mib, 4, &list, &size, nil, 0) == 0 { return list.prefix(size / stride).map(entry) }
            if errno != ENOMEM { return [] }
        }
        return []
    }

    private nonisolated static func entry(_ info: kinfo_proc) -> Entry {
        let start = info.kp_proc.p_un.__p_starttime, pid = info.kp_proc.p_pid
        var buffer = [UInt8](repeating: 0, count: 64)
        let length = proc_name(pid, &buffer, 64)
        var name = String(decoding: buffer.prefix(Int(max(0, length))), as: UTF8.self)
        if name.isEmpty { name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        return Entry(identity: ProcessIdentity(pid: pid, startSeconds: Int(start.tv_sec), startMicroseconds: start.tv_usec), name: name,
                     parent: info.kp_eproc.e_ppid, group: info.kp_eproc.e_pgid, uid: info.kp_eproc.e_ucred.cr_uid,
                     hasTerminal: info.kp_eproc.e_tdev != -1, isZombie: Int32(info.kp_proc.p_stat) == SZOMB)
    }
}
