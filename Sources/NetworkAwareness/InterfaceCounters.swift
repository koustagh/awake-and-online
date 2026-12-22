import Darwin

/// Cumulative byte counters of one network interface at one moment.
public struct InterfaceCounterSample: Equatable, Sendable {
    public let name: String
    /// Kernel interface index. A changed index for the same name means the
    /// interface was destroyed and recreated (its counters started over).
    public let index: Int
    public let flags: InterfaceFlags
    public let bytesIn: UInt64
    public let bytesOut: UInt64

    public init(name: String, index: Int, flags: InterfaceFlags, bytesIn: UInt64, bytesOut: UInt64) {
        self.name = name
        self.index = index
        self.flags = flags
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }

    public var kind: InterfaceKind { InterfaceInventory.kind(name: name, flags: flags) }
    public var isUp: Bool { flags.contains(.up) }
}

/// Reads interface counters. Injected so aggregation can be tested.
public protocol InterfaceCounterReading: Sendable {
    func read() -> [InterfaceCounterSample]
}

/// Reads the kernel's per-interface byte counters. `sysctl(CTL_NET, PF_ROUTE, …,
/// NET_RT_IFLIST2)` lists the interfaces, and `IFMIB_IFDATA` (net/if_mib.h, what
/// `netstat -ib` shows) gives the counters of each one. Passive: no traffic, no
/// packet capture, no privileges.
///
/// The list has counters too, in 64-bit fields, but macOS cuts them to 32 bits and
/// whole kilobytes (seen on 26.7): they start over after every 4.3 GB, which up to
/// 0.5.0 was counted as a reset. `getifaddrs` has the same limit.
public struct SystemInterfaceCounters: InterfaceCounterReading {
    public init() {}

    public func read() -> [InterfaceCounterSample] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var buffer: [UInt8] = []
        var length = 0
        // The list can grow between the size query and the read; retry a few times.
        for _ in 0..<3 {
            guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return [] }
            length += length / 8
            buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 { break }
            guard errno == ENOMEM else { return [] }
            buffer = []
        }
        guard !buffer.isEmpty else { return [] }

        var result: [InterfaceCounterSample] = []
        buffer.withUnsafeBytes { raw in
            var offset = 0
            let headerSize = MemoryLayout<if_msghdr>.size
            while offset + headerSize <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    // Without exact counters the interface is left out: unknown, not wrong.
                    if let name = Self.name(index: message.ifm_index), let exact = Self.counters(index: message.ifm_index) {
                        result.append(InterfaceCounterSample(
                            name: name,
                            index: Int(message.ifm_index),
                            flags: InterfaceFlags(rawValue: UInt32(bitPattern: message.ifm_flags)),
                            bytesIn: exact.bytesIn,
                            bytesOut: exact.bytesOut
                        ))
                    }
                }
                offset += messageLength
            }
        }
        return result
    }

    private static func counters(index: UInt16) -> (bytesIn: UInt64, bytesOut: UInt64)? {
        var data = ifmibdata()
        var length = MemoryLayout<ifmibdata>.size
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        guard sysctl(&mib, 6, &data, &length, nil, 0) == 0, length >= MemoryLayout<ifmibdata>.size else { return nil }
        return (data.ifmd_data.ifi_ibytes, data.ifmd_data.ifi_obytes)
    }

    private static func name(index: UInt16) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
        guard if_indextoname(UInt32(index), &buffer) != nil else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
