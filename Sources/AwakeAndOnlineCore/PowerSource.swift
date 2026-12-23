import Foundation
import IOKit.ps

/// What macOS says about the power supply. nil values are unknown, never zero.
public struct PowerStatus: Equatable, Sendable {
    public var isOnBattery: Bool
    /// Charge of the built-in battery; nil on a desktop Mac.
    public var percent: Int?

    public init(isOnBattery: Bool, percent: Int?) {
        self.isOnBattery = isOnBattery
        self.percent = percent
    }
}

/// Tells about changes through the notification macOS sends for them. There is no timer.
@MainActor
public final class PowerObserver {
    private var source: CFRunLoopSource?
    private var handler: ((PowerStatus?) -> Void)?

    public init() {}

    /// Calls `handler` at once and after every change.
    public func start(_ handler: @escaping (PowerStatus?) -> Void) {
        guard source == nil else { return }
        self.handler = handler
        handler(Self.current())
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            // The source is on the main run loop.
            MainActor.assumeIsolated {
                Unmanaged<PowerObserver>.fromOpaque(context).takeUnretainedValue().handler?(PowerObserver.current())
            }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    /// Has to be called before the observer goes away.
    public func cancel() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        handler = nil
    }

    /// nil when macOS gives no answer.
    public static func current() -> PowerStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let providing = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return nil }
        let list = (IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]) ?? []
        let sources = list.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
        return status(providing: providing, sources: sources)
    }

    /// Only the built-in battery counts. A UPS or the battery of a mouse says nothing about this Mac.
    static func status(providing: String, sources: [[String: Any]]) -> PowerStatus {
        let battery = sources.first {
            $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType && $0[kIOPSIsPresentKey] as? Bool != false
        }
        var percent: Int?
        if let now = battery?[kIOPSCurrentCapacityKey] as? Int, let full = battery?[kIOPSMaxCapacityKey] as? Int, full > 0 {
            percent = min(100, max(0, Int((Double(now) / Double(full) * 100).rounded())))
        }
        return PowerStatus(isOnBattery: battery != nil && providing == kIOPSBatteryPowerValue, percent: percent)
    }
}

/// What a session keeps about the battery. Since 1.1.0; nil on a Mac without one.
public struct PowerLog: Codable, Equatable, Sendable {
    public var startedOnBattery: Bool
    public var startPercent: Int
    public var endPercent: Int
    public var lowestPercent: Int
    /// How often the power adapter was disconnected during the session.
    public var disconnections = 0

    /// "82% to 34%, on battery at the start"
    public var text: String {
        var parts = ["\(startPercent)% to \(endPercent)%"]
        if lowestPercent < min(startPercent, endPercent) { parts.append("lowest \(lowestPercent)%") }
        parts.append(startedOnBattery ? "on battery at the start" : "on power adapter at the start")
        return parts.joined(separator: ", ")
    }
}

/// Follows the battery during one session. Pure: it gets every status from outside.
struct PowerRecorder: Equatable, Sendable {
    /// Charges worth an event, once per discharge.
    static let marks = [20, 10]

    private(set) var log: PowerLog?
    private var isOnBattery: Bool?
    private var pending: [Int] = []

    /// The events that `status` stands for, with the charge as detail.
    mutating func ingest(_ status: PowerStatus?) -> [(kind: TimelineEvent.Kind, detail: String?)] {
        guard let status, let percent = status.percent else { return [] }
        let detail = "\(percent)%"
        guard var log, let wasOnBattery = isOnBattery else {
            log = PowerLog(startedOnBattery: status.isOnBattery, startPercent: percent, endPercent: percent, lowestPercent: percent)
            isOnBattery = status.isOnBattery
            pending = Self.marks.filter { $0 < percent }
            return []
        }
        var events: [(kind: TimelineEvent.Kind, detail: String?)] = []
        if status.isOnBattery != wasOnBattery {
            events.append((status.isOnBattery ? .powerDisconnected : .powerConnected, detail))
            if status.isOnBattery { log.disconnections += 1 }
        }
        if status.isOnBattery {
            // One event for the lowest mark, also when several were passed during a sleep.
            if pending.contains(where: { percent <= $0 }) { events.append((.batteryLow, detail)) }
            pending.removeAll { percent <= $0 }
        } else {
            pending = Self.marks.filter { $0 < percent }
        }
        log.endPercent = percent
        log.lowestPercent = min(log.lowestPercent, percent)
        isOnBattery = status.isOnBattery
        self.log = log
        return events
    }
}
