// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapCursor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SnapCore", targets: ["SnapCore"]),
        .executable(name: "SnapCursor", targets: ["SnapCursor"]),
        .executable(name: "SnapCursorMCP", targets: ["SnapCursorMCP"]),
    ],
    targets: [
        .target(
            name: "SnapCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SnapCursor",
            dependencies: ["SnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SnapCursorMCP",
            dependencies: ["SnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SnapCoreTests",
            dependencies: ["SnapCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
