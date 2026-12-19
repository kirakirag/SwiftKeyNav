// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftKeyNav",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SwiftKeyNavCore", targets: ["SwiftKeyNavCore"]),
        .library(name: "SwiftKeyNav", targets: ["SwiftKeyNav"]),
    ],
    targets: [
        .target(
            name: "SwiftKeyNavCore"
        ),
        .target(
            name: "SwiftKeyNav",
            dependencies: ["SwiftKeyNavCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "SwiftKeyNavCoreTests",
            dependencies: ["SwiftKeyNavCore"]
        ),
        .testTarget(
            name: "SwiftKeyNavTests",
            dependencies: ["SwiftKeyNav"]
        ),
    ]
)
