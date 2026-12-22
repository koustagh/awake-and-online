import Foundation
import IOKit.pwr_mgt

@MainActor
public protocol KeepAwakeControlling: AnyObject {
    var isActive: Bool { get }
    func activate() throws
    func deactivate()
    /// Whether the assertion should also keep the display awake. Applied at once if active.
    func setKeepDisplayAwake(_ keepDisplayAwake: Bool)
    var keepsDisplayAwake: Bool { get }
}

public extension KeepAwakeControlling {
    func setKeepDisplayAwake(_ keepDisplayAwake: Bool) {}
    var keepsDisplayAwake: Bool { false }
}

public struct PowerAssertionError: Error, CustomStringConvertible {
    public let code: IOReturn
    public var description: String { "Could not create power assertion (IOReturn \(code))." }
}

/// Prevents idle *system* sleep (`PreventUserIdleSystemSleep`) and, only when
/// enabled, idle display sleep (`PreventUserIdleDisplaySleep`). Deliberate
/// sleep (menu, lid, power button), screen lock and other security controls
/// are unaffected.
@MainActor
public final class PowerAssertion: KeepAwakeControlling {
    private var assertionID: IOPMAssertionID?
    public private(set) var keepsDisplayAwake = false

    public init() {}

    public var isActive: Bool { assertionID != nil }

    public func activate() throws {
        guard assertionID == nil else { return }
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            (keepsDisplayAwake ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                               : kIOPMAssertionTypePreventUserIdleSystemSleep) as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Awake & Online session" as CFString,
            &id
        )
        guard result == kIOReturnSuccess else { throw PowerAssertionError(code: result) }
        assertionID = id
    }

    public func setKeepDisplayAwake(_ keepDisplayAwake: Bool) {
        guard keepDisplayAwake != keepsDisplayAwake else { return }
        keepsDisplayAwake = keepDisplayAwake
        guard isActive else { return }
        deactivate()
        try? activate()  // replace the assertion with the new type
    }

    public func deactivate() {
        guard let id = assertionID else { return }
        IOPMAssertionRelease(id)
        assertionID = nil
    }
}
