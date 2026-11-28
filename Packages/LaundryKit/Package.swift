// swift-tools-version: 6.0
// Shared code for the Laundry Hub app, its widget extension and its tests.
// No third-party dependencies (see DECISIONS.md).
import PackageDescription

let strict: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("ExistentialAny"),
]

let package = Package(
    name: "LaundryKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "LaundryAPI", targets: ["LaundryAPI"]),
        .library(name: "HAClient", targets: ["HAClient"]),
        .library(name: "Store", targets: ["Store"]),
        .library(name: "NFC", targets: ["NFC"]),
        .library(name: "LaundryUI", targets: ["LaundryUI"]),
        .library(name: "FakeHA", targets: ["FakeHA"]),
    ],
    targets: [
        // Typed models and commands from the server API contract (pure Swift).
        .target(name: "LaundryAPI", swiftSettings: strict),
        // Connection, auth, websocket request/response, subscriptions, reconnect.
        .target(name: "HAClient", dependencies: ["LaundryAPI"], swiftSettings: strict),
        // SwiftData cache, outbox, sync engine, photo cache, widget summary.
        .target(name: "Store", dependencies: ["LaundryAPI", "HAClient"], swiftSettings: strict),
        // Tag UID formatting (pure) and the Core NFC reader (iOS only).
        .target(name: "NFC", swiftSettings: strict),
        // Design tokens and small views shared by the app and the widgets.
        .target(name: "LaundryUI", dependencies: ["LaundryAPI"], swiftSettings: strict),
        // In-memory Home Assistant + Laundry Hub v0.2.3 used by tests and demo mode.
        .target(name: "FakeHA", dependencies: ["LaundryAPI", "HAClient"], swiftSettings: strict),

        .testTarget(
            name: "LaundryAPITests",
            dependencies: ["LaundryAPI"],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
        .testTarget(name: "HAClientTests", dependencies: ["HAClient", "FakeHA"], swiftSettings: strict),
        .testTarget(name: "StoreTests", dependencies: ["Store", "FakeHA"], swiftSettings: strict),
        .testTarget(name: "NFCTests", dependencies: ["NFC"], swiftSettings: strict),
        .testTarget(
            name: "IntegrationTests",
            dependencies: ["Store", "HAClient", "FakeHA", "LaundryAPI"],
            swiftSettings: strict
        ),
    ]
)
