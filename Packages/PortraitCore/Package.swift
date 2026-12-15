// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PortraitCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "PortraitCore",
            targets: ["PortraitCore"]
        ),
        .executable(
            name: "PortraitSimCLI",
            targets: ["PortraitSimCLI"]
        )
    ],
    targets: [
        .systemLibrary(name: "CPortraitZlib"),
        .target(
            name: "PortraitCore",
            dependencies: ["CPortraitZlib"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .executableTarget(
            name: "PortraitSimCLI",
            dependencies: ["PortraitCore"],
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "PortraitCoreTests",
            dependencies: ["PortraitCore", "CPortraitZlib"]
        )
    ]
)
