import AwakeAndOnlineCore
import Darwin
import Foundation

/// `awake-and-online start | status | stop | run`: the same executable as the app. It never becomes an
/// app itself; it asks the running one, and `start` and `run` open that first.
enum CommandLineTool {
    static let help = """
    Usage: awake-and-online                             opens the app
           awake-and-online start [--name NAME]         starts a session with the settings of the app
           awake-and-online status                      describes the running session
           awake-and-online stop                        ends the session, never a command
           awake-and-online run [--name NAME] [--] COMMAND [ARGUMENT …]
                                                        runs a command in a session of its own

    run keeps a session until the command exits and records its exit status. Of the duration and the
    session rules in Settings only the battery limit applies. The command gets the terminal, the
    folder and the environment as they are. Its arguments and output are not stored.

    A session that is already running is never replaced: start and run then fail, and the command
    doesn't run.

    Exit status: 0 done, 1 failed, 2 wrong usage; status: 3 when no session is running;
    run: that of the command, or 125 when there was no session, 126 when it can't be run,
    127 when it wasn't found.
    """

    private static let commands: Set<String> = ["start", "status", "stop", "run", "help", "--help", "-h", "--version"]

    /// nil when this launch is for the app.
    static func run() -> Int32? {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else { return nil }
        // macOS and Xcode pass options of their own, such as -NSDocumentRevisionsDebugMode.
        guard commands.contains(arguments[1]) else {
            if arguments[1].hasPrefix("-") { return nil }
            return fail("Unknown command: \(arguments[1])\n\n\(help)", 2)
        }
        switch arguments[1] {
        case "help", "--help", "-h":
            print(help)
            return 0
        case "--version":
            print(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "development build")
            return 0
        case "status":
            guard arguments.count == 2 else { return fail(help, 2) }
            let reply = ControlPort.ask(ControlRequest(.status))
            print(reply?.message ?? "No session is running: the app isn't open, or it is an older version.")
            return reply?.session == nil ? 3 : 0
        case "stop":
            guard arguments.count == 2 else { return fail(help, 2) }
            guard let reply = ControlPort.ask(ControlRequest(.stop)) else { return fail("The app isn't open, or it is an older version.", 1) }
            print(reply.message)
            return reply.isDone ? 0 : 1
        default:
            guard let (name, rest) = options(arguments) else { return fail(help, 2) }
            if arguments[1] == "run" { return rest < arguments.count ? supervise(name: name, at: rest) : fail(help, 2) }
            guard rest == arguments.count, arguments.last != "--" else { return fail(help, 2) }
            guard openApp() else { return fail(noAnswer, 1) }
            guard let reply = ControlPort.ask(ControlRequest(.start, name: name)) else { return fail(noAnswer, 1) }
            guard reply.isDone else { return fail(reply.message, 1) }
            print(reply.message)
            return 0
        }
    }

    /// The name, and the index of the first argument after the options.
    private static func options(_ arguments: [String]) -> (name: String?, rest: Int)? {
        var name: String?, index = 2
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" { return (name, index + 1) }
            if argument == "--name" {
                guard index + 1 < arguments.count else { return nil }
                name = arguments[index + 1]
                index += 2
            } else if argument.hasPrefix("--name=") {
                name = String(argument.dropFirst(7))
                index += 1
            } else if argument.hasPrefix("-") {
                return nil
            } else { break }
        }
        return (name, index)
    }

    private static func supervise(name: String?, at index: Int) -> Int32 {
        guard openApp() else { return fail(noAnswer + " The command wasn't run.", 125) }
        // The original bytes: a decoded copy could differ.
        let arguments = CommandLine.unsafeArgv + index
        let title = String(CommandLine.arguments[index].split(separator: "/").last ?? "Command")
        let pid: pid_t
        do { pid = try SupervisedCommand.launch(arguments) } catch {
            return fail("\(CommandLine.arguments[index]): \(String(cString: strerror(error.code)))", error.code == ENOENT ? 127 : 126)
        }
        var request = ControlRequest(.start, name: name)
        request.command = title
        request.process = SystemProcesses.identity(of: pid)
        let reply = request.process == nil ? nil : ControlPort.ask(request)
        guard let reply, reply.isDone, let session = reply.session else {
            SupervisedCommand.discard(pid)
            return fail((reply?.message ?? noAnswer) + " The command wasn't run.", 125)
        }
        let result = SupervisedCommand.resume(pid)
        var finished = ControlRequest(.finished)
        finished.session = session
        switch result {
        case .exited(let status): finished.exitStatus = Int(status)
        case .signalled(let number): finished.signal = Int(number)
        }
        _ = ControlPort.ask(finished, timeout: 2)  // the session may be over, or the app closed
        guard case .signalled(let number) = result else {
            if case .exited(let status) = result { return status }
            return 1
        }
        // End the same way, so that a shell script around it stops as well. No second crash report.
        var limit = rlimit(rlim_cur: 0, rlim_max: 0)
        setrlimit(RLIMIT_CORE, &limit)
        signal(number, SIG_DFL)
        kill(getpid(), number)
        return 128 + number
    }

    // MARK: App

    private static let noAnswer = "Awake & Online didn't answer. If you have just updated it, quit the app and open it again."

    /// Opens the app of this executable in the background, and waits until it answers.
    private static func openApp() -> Bool {
        if ControlPort.ask(ControlRequest(.status)) != nil { return true }
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-g", Bundle.main.bundlePath]
        guard (try? open.run()) != nil else { return false }
        open.waitUntilExit()
        for _ in 0..<100 {
            if ControlPort.ask(ControlRequest(.status), timeout: 1) != nil { return true }
            usleep(100_000)
        }
        return false
    }

    private static func fail(_ message: String, _ code: Int32) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return code
    }
}
