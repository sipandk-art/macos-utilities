// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacOSUtilities",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ScreenSaverActivity", linkerSettings: [.linkedFramework("CoreServices")]),
        .executableTarget(name: "MacOSUtilities", dependencies: ["ScreenSaverActivity"], path: "Sources/MacOSUtilities"),
        .testTarget(name: "MacOSUtilitiesTests", dependencies: ["MacOSUtilities"])
    ]
)
