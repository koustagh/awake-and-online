import Foundation

/// Posts local notifications. Injected; the live implementation lives in the app.
@MainActor
public protocol Notifying: AnyObject {
    /// Asks for permission. Called only when the user enables notifications.
    func requestAuthorization()
    func post(title: String, body: String)
}

/// Decides when connectivity notifications are due: one "lost" per outage and
/// one "restored" after it. Cancelled checks never change the state.
public struct ConnectivityAlerts: Equatable, Sendable {
    public enum Alert: Equatable, Sendable { case lost, restored }

    public private(set) var inOutage = false

    public init() {}

    public mutating func update(reachable: Bool) -> Alert? {
        if !reachable && !inOutage {
            inOutage = true
            return .lost
        }
        if reachable && inOutage {
            inOutage = false
            return .restored
        }
        return nil
    }
}

public enum ConnectivityStatus: Equatable, Sendable {
    case off, waiting, checking, reachable, unreachable

    public var title: String {
        switch self {
        case .off: "Off"
        case .waiting: "Waiting for first check"
        case .checking: "Checking…"
        case .reachable: "Reachable"
        case .unreachable: "Unreachable"
        }
    }
}
