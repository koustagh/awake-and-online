import Foundation
import Network

/// Sendable summary of an NWPath. Used to detect network changes and as a
/// hint only: the system default path says nothing about where traffic to a
/// specific destination goes under split tunneling.
public struct PathSummary: Equatable, Sendable {
    public struct Interface: Equatable, Sendable {
        public let name: String
        public let type: String
    }

    public let status: String
    public let interfaces: [Interface]  // in system preference order
    public let isExpensive: Bool
    public let isConstrained: Bool
    public let supportsIPv4: Bool
    public let supportsIPv6: Bool

    /// nil when macOS doesn't say clearly. A network is no proof of internet access.
    public var hasNetwork: Bool? {
        switch status {
        case "online": true
        case "offline": false
        default: nil
        }
    }

    public init(status: String, interfaces: [Interface], isExpensive: Bool = false, isConstrained: Bool = false,
         supportsIPv4: Bool = true, supportsIPv6: Bool = true) {
        self.status = status
        self.interfaces = interfaces
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.supportsIPv4 = supportsIPv4
        self.supportsIPv6 = supportsIPv6
    }

    init(_ path: NWPath) {
        switch path.status {
        case .satisfied: status = "online"
        case .unsatisfied: status = "offline"
        case .requiresConnection: status = "requires connection"
        @unknown default: status = "unknown"
        }
        interfaces = path.availableInterfaces.map { Interface(name: $0.name, type: Self.describe($0.type)) }
        isExpensive = path.isExpensive
        isConstrained = path.isConstrained
        supportsIPv4 = path.supportsIPv4
        supportsIPv6 = path.supportsIPv6
    }

    private static func describe(_ type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: "Wi-Fi"
        case .wiredEthernet: "wired"
        case .cellular: "cellular"
        case .loopback: "loopback"
        case .other: "other"
        @unknown default: "unknown"
        }
    }
}

public final class PathObserver: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "online.awakeand.path-observer")

    public init() {}

    public func start(onChange: @escaping @Sendable (PathSummary) -> Void) {
        monitor.pathUpdateHandler = { path in onChange(PathSummary(path)) }
        monitor.start(queue: queue)
    }

    public func cancel() { monitor.cancel() }
}
