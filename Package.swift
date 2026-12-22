// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AwakeAndOnline",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "AwakeAndOnline", targets: ["AwakeAndOnline"]),
    ],
    targets: [
        // Vendor-independent network observation, HTTP probing and classification.
        .target(name: "NetworkAwareness"),
        // Session lifecycle, settings, Keep Awake, Mouse Jiggler, display strings. No UI.
        .target(name: "AwakeAndOnlineCore", dependencies: ["NetworkAwareness"]),
        // Quiet Signal design system and SwiftUI views (thin; logic lives in Core).
        .target(name: "AwakeAndOnlineUI", dependencies: ["AwakeAndOnlineCore", "NetworkAwareness"]),
        // App entry point: scenes and system event wiring.
        .executableTarget(name: "AwakeAndOnline", dependencies: ["AwakeAndOnlineUI", "AwakeAndOnlineCore", "NetworkAwareness"]),
        // Development tool, not shipped: renders the app icon, brand assets and
        // design review screenshots from fake data (no network, isolated defaults).
        .executableTarget(name: "DesignSnapshots", dependencies: ["AwakeAndOnlineUI", "AwakeAndOnlineCore", "NetworkAwareness"]),
        .testTarget(name: "NetworkAwarenessTests", dependencies: ["NetworkAwareness"]),
        .testTarget(name: "AwakeAndOnlineCoreTests", dependencies: ["AwakeAndOnlineCore", "AwakeAndOnlineUI", "NetworkAwareness"]),
    ]
)
