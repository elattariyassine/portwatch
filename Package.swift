// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Portwatch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PortwatchCore"),
        .executableTarget(name: "Portwatch", dependencies: ["PortwatchCore"]),
        .testTarget(name: "PortwatchCoreTests", dependencies: ["PortwatchCore"]),
        .testTarget(name: "PortwatchE2ETests", dependencies: ["Portwatch", "PortwatchCore"]),
    ]
)
