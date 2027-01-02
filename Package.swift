// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NetMet",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "CNetCounters"),
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "CHIDSensors", linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]),
        .target(name: "CNVMeSMART", linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]),
        // In the code, because build.sh puts no resource bundle into the app.
        .target(name: "NetMetCore", dependencies: ["CNetCounters", "CSMC", "CHIDSensors", "CNVMeSMART"], resources: [.embedInCode("English.txt")]),
        .executableTarget(
            name: "NetMet",
            dependencies: ["NetMetCore", .product(name: "Sparkle", package: "Sparkle")],
            // build.sh puts Sparkle.framework into the app bundle.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "NetMetCoreTests", dependencies: ["NetMetCore"]),
        .testTarget(name: "NetMetTests", dependencies: ["NetMet", "NetMetCore"]),
    ]
)
