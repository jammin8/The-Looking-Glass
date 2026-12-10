// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PortraitMotion",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "PortraitMotion",
            targets: ["PortraitMotion"]
        )
    ],
    targets: [
        .target(
            name: "PortraitMotion",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny")
            ]
        ),
        .testTarget(
            name: "PortraitMotionTests",
            dependencies: ["PortraitMotion"]
        )
    ]
)
