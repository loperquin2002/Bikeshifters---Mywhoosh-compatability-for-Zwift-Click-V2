// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BikeShifters",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BikeShifters", targets: ["BikeShifters"]),
    ],
    targets: [
        // Pure logic: protocol decoding, key combos, mappings. No UI, no Bluetooth – fully unit-testable.
        .target(name: "BikeShiftersCore"),
        // The macOS app: CoreBluetooth, keystroke injection, SwiftUI.
        .executableTarget(
            name: "BikeShifters",
            dependencies: ["BikeShiftersCore"]
        ),
        .testTarget(
            name: "BikeShiftersCoreTests",
            dependencies: ["BikeShiftersCore"]
        ),
    ]
)
