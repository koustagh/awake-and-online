import ApplicationServices
import CoreGraphics
import Foundation
import Observation

public enum JigglerStatus: Equatable, Sendable {
    case off
    case running
    case needsPermission
    case userActive
}

/// Result of one movement attempt. Every case except `moved` is a skipped attempt.
public enum JiggleAttempt: Equatable, Sendable {
    case moved, needsPermission, userActive, noTarget
    /// macOS accepted the event, but the pointer stayed where it was.
    case notMoved
}

@MainActor
public protocol JiggleControlling: AnyObject {
    var status: JigglerStatus { get }
    /// Accessibility authorization of this process.
    var hasPermission: Bool { get }
    /// Called after every attempt, completed or skipped.
    var onAttempt: (@MainActor (JiggleAttempt) -> Void)? { get set }
    func start(distance: Double, interval: TimeInterval)
    func stop()
    /// Re-reads the Accessibility authorization (e.g. after System Settings).
    func refreshPermission()
}

public extension JiggleControlling {
    var hasPermission: Bool { status != .needsPermission }
    func refreshPermission() {}
}

/// System access used by the jiggler, injectable for tests.
public struct CursorSystem: Sendable {
    public var isTrusted: @Sendable () -> Bool
    public var secondsSinceMouseInput: @Sendable () -> Double
    public var isButtonDown: @Sendable () -> Bool
    public var location: @Sendable () -> CGPoint?
    public var displayBounds: @Sendable () -> [CGRect]
    public var post: @Sendable (CGPoint) -> Void

    public static let live = CursorSystem(
        isTrusted: { AXIsProcessTrusted() },
        secondsSinceMouseInput: {
            let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
            return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? .infinity
        },
        isButtonDown: {
            [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
        },
        location: { CGEvent(source: nil)?.location },
        displayBounds: {
            var count: UInt32 = 0
            guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
            guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
            return ids.prefix(Int(count)).map(CGDisplayBounds)
        },
        post: { point in
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    )
}

public enum JiggleGeometry {
    /// A point `distance` away horizontally that stays on the same display
    /// as `origin` (never crosses to another display or off-screen).
    public static func target(from origin: CGPoint, distance: Double, displays: [CGRect]) -> CGPoint? {
        guard let display = displays.first(where: { $0.contains(origin) }) else { return nil }
        for dx in [distance, -distance] {
            let candidate = CGPoint(x: origin.x + dx, y: origin.y)
            if display.contains(candidate) { return candidate }
        }
        return nil
    }
}

/// Periodically nudges the cursor by a few points and immediately back,
/// which resets the user-idle timer. Posts mouse-move events only: never
/// clicks or keystrokes. Requires Accessibility permission.
@MainActor
@Observable
public final class MouseJiggler: JiggleControlling {
    public private(set) var status: JigglerStatus = .off

    /// Skip a cycle if the user used the mouse within this window.
    public static let userActivityWindow: TimeInterval = 2
    static let returnDelay: Duration = .milliseconds(40)

    @ObservationIgnored public var onAttempt: (@MainActor (JiggleAttempt) -> Void)?
    @ObservationIgnored private let system: CursorSystem
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// Last observed Accessibility authorization of *this* process. AXIsProcessTrusted
    /// is per code signature: an ad hoc rebuild or another copy of the app is a
    /// different identity even when System Settings shows a switch that is on.
    public private(set) var hasPermission: Bool

    public init(system: CursorSystem = .live) {
        self.system = system
        hasPermission = system.isTrusted()
    }

    /// Cheap (no prompt). Called when the app becomes active or a window opens,
    /// so a permission granted in System Settings shows up without waiting a cycle.
    public func refreshPermission() {
        hasPermission = system.isTrusted()
        if status == .needsPermission, hasPermission { status = .running }
        if status == .running, !hasPermission { status = .needsPermission }
    }

    /// Shows the system prompt that points the user to Accessibility settings.
    public static func requestPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public func start(distance: Double, interval: TimeInterval) {
        guard loop == nil else { return }
        hasPermission = system.isTrusted()
        status = hasPermission ? .running : .needsPermission
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                let attempt = await self.jiggleOnce(distance: distance)
                guard !Task.isCancelled else { return }
                self.onAttempt?(attempt)
                self.status = switch attempt {
                case .needsPermission: .needsPermission
                case .userActive: .userActive
                case .moved, .noTarget, .notMoved: .running
                }
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        status = .off
    }

    func jiggleOnce(distance: Double) async -> JiggleAttempt {
        hasPermission = system.isTrusted()
        guard hasPermission else { return .needsPermission }
        guard !system.isButtonDown(), system.secondsSinceMouseInput() >= Self.userActivityWindow else { return .userActive }
        guard let origin = system.location(),
              let target = JiggleGeometry.target(from: origin, distance: distance, displays: system.displayBounds())
        else { return .noTarget }

        system.post(target)
        try? await Task.sleep(for: Self.returnDelay)  // also returns immediately when stopped
        guard let now = system.location(), now != origin else { return .notMoved }
        // Return to the origin (no cumulative drift) unless the user moved the cursor meanwhile.
        if abs(now.x - target.x) < 1, abs(now.y - target.y) < 1 { system.post(origin) }
        return .moved
    }
}
