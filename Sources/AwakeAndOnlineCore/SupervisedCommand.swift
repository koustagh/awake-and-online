import Darwin

/// Runs one command for `awake-and-online run` as if the shell had started it: the same arguments byte
/// for byte, folder, environment, terminal, input and output. Nothing of that is read or stored.
public enum SupervisedCommand {
    public enum Result: Equatable, Sendable { case exited(Int32), signalled(Int32) }

    public struct Failure: Error { public let code: Int32 }

    /// For the signal handler, which can use nothing else.
    nonisolated(unsafe) private static var child: pid_t = 0

    /// The command exists, but doesn't run before `resume`: the session starts first.
    public static func launch(_ arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws(Failure) -> pid_t {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_START_SUSPENDED))
        var pid: pid_t = 0
        let code = posix_spawnp(&pid, arguments[0]!, nil, &attributes, arguments, environ)
        guard code == 0 else { throw Failure(code: code) }
        return pid
    }

    /// Lets it run and waits. Control-C and Control-\ reach the command directly, from the terminal;
    /// this process only outlives them, to report the result. A termination request is passed on.
    public static func resume(_ pid: pid_t) -> Result {
        child = pid
        for number in [SIGINT, SIGQUIT, SIGHUP] { signal(number, SIG_IGN) }
        signal(SIGTERM) { _ in kill(SupervisedCommand.child, SIGTERM) }
        kill(pid, SIGCONT)
        return wait(pid)
    }

    /// Only for a command that hasn't run yet.
    public static func discard(_ pid: pid_t) {
        kill(pid, SIGKILL)
        _ = wait(pid)
    }

    private static func wait(_ pid: pid_t) -> Result {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        let signal = status & 0x7f
        return signal == 0 ? .exited((status >> 8) & 0xff) : .signalled(signal)
    }
}
