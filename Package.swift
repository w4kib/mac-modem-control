// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MacModemControl",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Test-only: inspects SwiftUI view hierarchies in XCTest.
        .package(url: "https://github.com/nalexn/ViewInspector", exact: "0.10.3"),
    ],
    targets: [
        .target(name: "ModemControlCore"),
        .target(name: "ModemControlUI", dependencies: ["ModemControlCore"]),
        .executableTarget(name: "MacModemControl", dependencies: ["ModemControlCore", "ModemControlUI"]),
        .testTarget(name: "ModemControlCoreTests", dependencies: ["ModemControlCore"]),
        .testTarget(name: "ModemControlUITests", dependencies: [
            "ModemControlUI", "ModemControlCore",
            .product(name: "ViewInspector", package: "ViewInspector"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
