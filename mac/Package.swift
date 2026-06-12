// swift-tools-version:5.9
import Foundation
import PackageDescription

// The Command Line Tools toolchain ships Swift Testing as a framework (not a
// plain module), so the test target needs explicit -F/-framework/rpath flags.
// With full Xcode installed, Testing is auto-linked and these must be omitted.
let cltFrameworks = "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
let usesCLTTesting = FileManager.default.fileExists(atPath: "\(cltFrameworks)/Testing.framework")

let testSwiftSettings: [SwiftSetting] = usesCLTTesting
    ? [.unsafeFlags(["-F", cltFrameworks])]
    : []
let testLinkerSettings: [LinkerSetting] = usesCLTTesting
    ? [.unsafeFlags([
        "-F", cltFrameworks,
        "-framework", "Testing",
        "-Xlinker", "-rpath", "-Xlinker", cltFrameworks,
        "-Xlinker", "-rpath", "-Xlinker",
        "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"])]
    : []

let package = Package(
    name: "HarmonyMirror",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "HarmonyKit", targets: ["HarmonyKit"]),
        .executable(name: "hmctl", targets: ["hmctl"]),
        .executable(name: "HarmonyMirror", targets: ["HarmonyMirror"]),
        .executable(name: "hmtest", targets: ["hmtest"]),
        .executable(name: "hmrt", targets: ["hmrt"]),
    ],
    targets: [
        .target(
            name: "HarmonyKit"
        ),
        .executableTarget(
            name: "hmctl",
            dependencies: ["HarmonyKit"]
        ),
        .executableTarget(
            name: "HarmonyMirror",
            dependencies: ["HarmonyKit"]
        ),
        .executableTarget(
            name: "hmtest",
            dependencies: ["HarmonyKit"]
        ),
        .executableTarget(
            name: "hmrt",
            dependencies: ["HarmonyKit"]
        ),
        .testTarget(
            name: "HarmonyKitTests",
            dependencies: ["HarmonyKit"],
            swiftSettings: testSwiftSettings,
            linkerSettings: testLinkerSettings
        ),
    ]
)
