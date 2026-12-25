// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NetMet",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CNetCounters"),
        .target(name: "NetMetCore", dependencies: ["CNetCounters"]),
        .executableTarget(name: "NetMet", dependencies: ["NetMetCore"]),
        .testTarget(name: "NetMetCoreTests", dependencies: ["NetMetCore"]),
    ]
)
