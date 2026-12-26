import CoreFoundation
import Foundation

/// A Mach port with a name (`CFMessagePort`): only programs in the login session of this user reach it.
/// It is no network socket and leaves no file. A message can start, stop or describe a session,
/// nothing else: it never makes the app run a command.
@MainActor
public final class ControlPort {
    private final class Handler {
        let answer: @MainActor (ControlRequest) -> ControlReply
        init(_ answer: @escaping @MainActor (ControlRequest) -> ControlReply) { self.answer = answer }
    }

    private let port: CFMessagePort
    private let source: CFRunLoopSource

    /// One name per bundle identifier, so a test copy never talks to the installed app.
    public nonisolated static var standardName: String { (Bundle.main.bundleIdentifier ?? "online.awakeand.app") + ".control" }

    /// nil when another copy already has the name.
    public init?(name: String = ControlPort.standardName, answer: @escaping @MainActor (ControlRequest) -> ControlReply) {
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passRetained(Handler(answer)).toOpaque(), retain: nil,
                                           release: { $0.map { Unmanaged<Handler>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: CFMessagePortCallBack = { _, _, data, info in
            guard let data = data as Data?, let info else { return nil }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            nonisolated(unsafe) let unsafeHandler = handler
            // The source is on the main run loop.
            let reply: Data? = MainActor.assumeIsolated {
                let reply = (try? JSONDecoder().decode(ControlRequest.self, from: data)).map(unsafeHandler.answer)
                    ?? ControlReply(isDone: false, message: "The app didn't understand the request. Is it another version?")
                return try? JSONEncoder().encode(reply)
            }
            return reply.map { Unmanaged.passRetained($0 as CFData) }
        }
        guard let port = CFMessagePortCreateLocal(nil, name as CFString, callback, &context, nil),
              let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else { return nil }
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    public func close() {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMessagePortInvalidate(port)
    }

    /// Asks the app that owns `name`; nil when there is none, or it doesn't answer in time.
    public nonisolated static func ask(_ request: ControlRequest, name: String = ControlPort.standardName, timeout: TimeInterval = 5) -> ControlReply? {
        guard let port = CFMessagePortCreateRemote(nil, name as CFString), let data = try? JSONEncoder().encode(request) else { return nil }
        var answer: Unmanaged<CFData>?
        guard CFMessagePortSendRequest(port, 1, data as CFData, timeout, timeout, CFRunLoopMode.defaultMode.rawValue, &answer) == kCFMessagePortSuccess,
              let reply = answer?.takeRetainedValue() else { return nil }
        return try? JSONDecoder().decode(ControlReply.self, from: reply as Data)
    }
}
