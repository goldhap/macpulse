// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacPulse",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacPulse", targets: ["MacPulse"]),
        .executable(name: "MacPulseFanHelper", targets: ["MacPulseFanHelper"]),
        .library(name: "MacPulseCore", targets: ["MacPulseCore"]),
    ],
    targets: [
        .target(name: "MacPulseCore"),
        .executableTarget(name: "MacPulse", dependencies: ["MacPulseCore"]),
        .executableTarget(name: "MacPulseFanHelper", dependencies: ["MacPulseCore"]),
        .testTarget(name: "MacPulseTests", dependencies: ["MacPulse"]),
        .testTarget(name: "MacPulseCoreTests", dependencies: ["MacPulseCore"]),
    ]
)
