import Darwin

/// Destination-specific, read-only route lookup.
///
/// `connect()` on a UDP socket sends no packets; it only asks the kernel to
/// pick a route and source address for that destination, which `getsockname()`
/// then reports. Because it is per destination and per process, it respects
/// split tunneling and the same policies that apply to this app's traffic.
/// No privileges, no routing-table changes.
public enum RouteLookup {
    public static func sourceAddress(toward destination: IPAddress, port: UInt16 = 443) -> IPAddress? {
        let fd: Int32
        var result: IPAddress?

        switch destination {
        case .v4(let bytes):
            fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return nil }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            withUnsafeMutableBytes(of: &addr.sin_addr) { $0.copyBytes(from: bytes) }
            result = connectAndRead(fd, &addr)
        case .v6(let bytes):
            fd = socket(AF_INET6, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return nil }
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = port.bigEndian
            withUnsafeMutableBytes(of: &addr.sin6_addr) { $0.copyBytes(from: bytes) }
            result = connectAndRead(fd, &addr)
        }
        close(fd)
        return result
    }

    private static func connectAndRead<T>(_ fd: Int32, _ addr: inout T) -> IPAddress? {
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<T>.size))
            }
        }
        guard connected == 0 else { return nil }

        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        return withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getsockname(fd, sa, &length) == 0 ? IPAddress(sockaddr: sa) : nil
            }
        }
    }
}
