// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HarmonyMirror",
    platforms: [
        .macOS(.v13)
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
    ]
)
