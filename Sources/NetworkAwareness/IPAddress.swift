import Darwin

/// A normalized IPv4 or IPv6 address.
///
/// Normalization makes addresses from different sources comparable:
/// - IPv6 zone identifiers (`fe80::1%en0`) and URL brackets are stripped.
/// - IPv4-mapped IPv6 addresses (`::ffff:192.0.2.1`) become plain IPv4.
/// - Textual forms are canonicalized (`2001:DB8:0::1` == `2001:db8::1`).
public enum IPAddress: Hashable, Sendable, CustomStringConvertible {
    case v4([UInt8])  // exactly 4 bytes, network order
    case v6([UInt8])  // exactly 16 bytes, network order

    public init?(string raw: String) {
        var text = raw.trimmingCharacters(in: " \t\n[]")
        if let zone = text.firstIndex(of: "%") { text = String(text[..<zone]) }
        guard !text.isEmpty else { return nil }

        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            self = .v4(withUnsafeBytes(of: &v4) { Array($0) })
            return
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, text, &v6) == 1 {
            self = IPAddress.fromV6(withUnsafeBytes(of: &v6) { Array($0) })
            return
        }
        return nil
    }

    /// Reads an AF_INET / AF_INET6 socket address. Other families return nil.
    public init?(sockaddr pointer: UnsafePointer<sockaddr>) {
        switch Int32(pointer.pointee.sa_family) {
        case AF_INET:
            let bytes = pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                var addr = sin.pointee.sin_addr
                return withUnsafeBytes(of: &addr) { Array($0) }
            }
            self = .v4(bytes)
        case AF_INET6:
            let bytes = pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { sin6 in
                var addr = sin6.pointee.sin6_addr
                return withUnsafeBytes(of: &addr) { Array($0) }
            }
            self = IPAddress.fromV6(bytes)
        default:
            return nil
        }
    }

    private static func fromV6(_ bytes: [UInt8]) -> IPAddress {
        let mappedPrefix: [UInt8] = Array(repeating: 0, count: 10) + [0xFF, 0xFF]
        if Array(bytes[0..<12]) == mappedPrefix {
            return .v4(Array(bytes[12..<16]))
        }
        return .v6(bytes)
    }

    public var isIPv4: Bool { if case .v4 = self { true } else { false } }

    public var isLoopback: Bool {
        switch self {
        case .v4(let b): return b[0] == 127
        case .v6(let b): return b == Array(repeating: 0, count: 15) + [1]
        }
    }

    public var isLinkLocal: Bool {
        switch self {
        case .v4(let b): return b[0] == 169 && b[1] == 254
        case .v6(let b): return b[0] == 0xFE && (b[1] & 0xC0) == 0x80
        }
    }

    public var description: String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        switch self {
        case .v4(let b):
            var addr = in_addr()
            withUnsafeMutableBytes(of: &addr) { $0.copyBytes(from: b) }
            inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count))
        case .v6(let b):
            var addr = in6_addr()
            withUnsafeMutableBytes(of: &addr) { $0.copyBytes(from: b) }
            inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count))
        }
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

private extension String {
    func trimmingCharacters(in set: String) -> String {
        let chars = Set(set)
        var slice = Substring(self)
        while let first = slice.first, chars.contains(first) { slice.removeFirst() }
        while let last = slice.last, chars.contains(last) { slice.removeLast() }
        return String(slice)
    }
}
