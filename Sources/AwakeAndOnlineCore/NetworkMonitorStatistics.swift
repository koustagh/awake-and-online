import Foundation
import NetworkAwareness

/// Transfer seen on one interface during the session (deltas of the kernel
/// counters, never the raw since-boot values).
public struct InterfaceTraffic: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public var kind: InterfaceKind
    public var isUp: Bool
    /// False once the interface has disappeared; its totals are kept.
    public var isPresent = true
    public var bytesIn: UInt64 = 0
    public var bytesOut: UInt64 = 0
    public var inRate: Double?
    public var outRate: Double?
    public var peakInRate: Double?
    public var peakOutRate: Double?
    public var counterResets = 0

    public var countsTowardTotal: Bool { NetworkMonitorStatistics.countsTowardTotal(name: name, kind: kind) }
}

/// What moved between two counter samples, on the interfaces that count toward the totals.
public struct TrafficSample: Equatable, Sendable {
    public var bytesIn: UInt64
    public var bytesOut: UInt64
    public var duration: TimeInterval

    public init(bytesIn: UInt64, bytesOut: UInt64, duration: TimeInterval) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.duration = duration
    }

    /// False when it took much longer than planned: samples are missing, so the bytes
    /// are real but it isn't known when they moved.
    public func isTimely(every interval: TimeInterval) -> Bool { duration <= max(3 * interval, 15) }
}

/// Passive, system-wide interface traffic for one session, aggregated from
/// periodic counter samples. Pure and incremental; separate from the app's
/// own HTTP statistics.
///
/// Counting rules (documented limitations):
/// - Totals add only standard interfaces (Wi-Fi, Ethernet, …). Loopback is
///   excluded (it never leaves the Mac). Tunnel-like interfaces (utun, ipsec,
///   ppp, …) and bridges are excluded because their traffic is normally also
///   carried by a physical interface, so adding both would double-count. They
///   are still listed per interface.
/// - A new interface's first sample is only a baseline; traffic before it is unknown.
/// - A counter that goes backwards, or a name whose kernel index changed,
///   is treated as a reset: that interval counts 0 and a new baseline starts.
/// - Nothing is counted while monitoring is off or paused (`interrupt()`).
/// - Counters include all processes and protocol overhead, not HTTP alone.
public struct NetworkMonitorStatistics: Equatable, Sendable {
    public private(set) var interfaces: [String: InterfaceTraffic] = [:]
    public private(set) var bytesIn: UInt64 = 0
    public private(set) var bytesOut: UInt64 = 0
    public private(set) var currentInRate: Double?
    public private(set) var currentOutRate: Double?
    public private(set) var peakInRate: Double?
    public private(set) var peakOutRate: Double?
    /// Sum of the intervals between consecutive samples that were counted.
    public private(set) var measuredTime: TimeInterval = 0
    public private(set) var sampleCount = 0
    public private(set) var counterResets = 0
    public private(set) var lastSampleAt: Date?
    /// The interval that ended with the last sample; nil after a baseline.
    public private(set) var lastSample: TrafficSample?
    private var lastUptime: TimeInterval?

    private struct Baseline: Equatable, Sendable {
        let index: Int
        let bytesIn: UInt64
        let bytesOut: UInt64
    }
    private var baselines: [String: Baseline] = [:]

    public init() {}

    static let excludedNameFamilies: Set<String> = ["bridge"]

    public static func countsTowardTotal(name: String, kind: InterfaceKind) -> Bool {
        kind == .standard && !excludedNameFamilies.contains(String(name.prefix(while: \.isLetter)))
    }

    public var sortedInterfaces: [InterfaceTraffic] {
        interfaces.values.sorted { ($0.isPresent ? 0 : 1, $0.name) < ($1.isPresent ? 0 : 1, $1.name) }
    }

    public var averageInRate: Double? { measuredTime >= 1 ? Double(bytesIn) / measuredTime : nil }
    public var averageOutRate: Double? { measuredTime >= 1 ? Double(bytesOut) / measuredTime : nil }

    /// `uptime` is a clock that ignores clock changes; without it the dates measure the interval.
    public mutating func ingest(_ samples: [InterfaceCounterSample], at date: Date, uptime: TimeInterval? = nil) {
        // There is always at least the loopback interface: an empty list is a failed read, not silence.
        guard !samples.isEmpty else { return interrupt() }
        let uptime = uptime ?? date.timeIntervalSinceReferenceDate
        let elapsed = lastUptime.map { uptime - $0 }
        let interval = elapsed.flatMap { $0 > 0 ? $0 : nil }
        lastUptime = uptime
        lastSampleAt = date
        sampleCount += 1

        var sumIn: UInt64 = 0, sumOut: UInt64 = 0
        var seen = Set<String>()
        for sample in samples where seen.insert(sample.name).inserted {
            var entry = interfaces[sample.name]
                ?? InterfaceTraffic(name: sample.name, kind: sample.kind, isUp: sample.isUp)
            entry.kind = sample.kind
            entry.isUp = sample.isUp
            entry.isPresent = true
            entry.inRate = nil
            entry.outRate = nil

            if let base = baselines[sample.name] {
                let continuous = base.index == sample.index
                    && sample.bytesIn >= base.bytesIn && sample.bytesOut >= base.bytesOut
                if !continuous {
                    entry.counterResets += 1
                    counterResets += 1
                } else if let interval {
                    let dIn = sample.bytesIn - base.bytesIn, dOut = sample.bytesOut - base.bytesOut
                    entry.bytesIn += dIn
                    entry.bytesOut += dOut
                    entry.inRate = Double(dIn) / interval
                    entry.outRate = Double(dOut) / interval
                    entry.peakInRate = max(entry.peakInRate ?? 0, entry.inRate!)
                    entry.peakOutRate = max(entry.peakOutRate ?? 0, entry.outRate!)
                    if entry.countsTowardTotal {
                        sumIn += dIn
                        sumOut += dOut
                    }
                }
            }
            baselines[sample.name] = Baseline(index: sample.index, bytesIn: sample.bytesIn, bytesOut: sample.bytesOut)
            interfaces[sample.name] = entry
        }

        // Disappeared interfaces keep their totals; a return starts a new baseline.
        for name in interfaces.keys where !seen.contains(name) {
            interfaces[name]?.isPresent = false
            interfaces[name]?.inRate = nil
            interfaces[name]?.outRate = nil
            baselines[name] = nil
        }

        if let interval {
            bytesIn += sumIn
            bytesOut += sumOut
            measuredTime += interval
            currentInRate = Double(sumIn) / interval
            currentOutRate = Double(sumOut) / interval
            peakInRate = max(peakInRate ?? 0, currentInRate!)
            peakOutRate = max(peakOutRate ?? 0, currentOutRate!)
            lastSample = TrafficSample(bytesIn: sumIn, bytesOut: sumOut, duration: interval)
        } else {
            lastSample = nil
            currentInRate = nil
            currentOutRate = nil
        }
    }

    /// Monitoring stopped or paused: the next sample is only a new baseline,
    /// so the gap is never counted.
    public mutating func interrupt() {
        baselines = [:]
        lastSampleAt = nil
        lastUptime = nil
        lastSample = nil
        currentInRate = nil
        currentOutRate = nil
        for name in interfaces.keys {
            interfaces[name]?.inRate = nil
            interfaces[name]?.outRate = nil
        }
    }
}
