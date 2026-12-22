import Darwin

public struct InterfaceFlags: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let up = InterfaceFlags(rawValue: UInt32(IFF_UP))
    public static let running = InterfaceFlags(rawValue: UInt32(IFF_RUNNING))
    public static let loopback = InterfaceFlags(rawValue: UInt32(IFF_LOOPBACK))
    public static let pointToPoint = InterfaceFlags(rawValue: UInt32(IFF_POINTOPOINT))
    public static let broadcast = InterfaceFlags(rawValue: UInt32(IFF_BROADCAST))
}

public enum InterfaceKind: String, Sendable {
    case loopback
    /// Looks like a tunnel (utun, ipsec, ppp, point-to-point, ...).
    /// This is NOT evidence of a VPN: macOS itself creates several utun
    /// interfaces for system services.
    case tunnel
    case standard
}

/// One address assigned to one local interface (from getifaddrs).
public struct InterfaceAddress: Hashable, Sendable {
    public let name: String
    public let address: IPAddress
    public let flags: InterfaceFlags

    public init(name: String, address: IPAddress, flags: InterfaceFlags) {
        self.name = name
        self.address = address
        self.flags = flags
    }

    public var kind: InterfaceKind { InterfaceInventory.kind(name: name, flags: flags) }
}

public enum InterfaceInventory {
    /// Name families (letters only, never numbers) commonly used by tunnels.
    static let tunnelNameFamilies: Set<String> = ["utun", "ipsec", "ppp", "tun", "tap", "wg", "gif"]

    public static func kind(name: String, flags: InterfaceFlags) -> InterfaceKind {
        if flags.contains(.loopback) { return .loopback }
        let family = String(name.prefix(while: \.isLetter))
        if tunnelNameFamilies.contains(family) { return .tunnel }
        if flags.contains(.pointToPoint) && !flags.contains(.broadcast) { return .tunnel }
        return .standard
    }

    /// Enumerates IPv4 and IPv6 addresses of all local interfaces. Read-only.
    public static func current() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var result: [InterfaceAddress] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = entry.pointee.ifa_addr,
                  let address = IPAddress(sockaddr: sa) else { continue }
            result.append(InterfaceAddress(
                name: String(cString: entry.pointee.ifa_name),
                address: address,
                flags: InterfaceFlags(rawValue: entry.pointee.ifa_flags)
            ))
        }
        return result
    }
}
