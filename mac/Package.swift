// swift-tools-version:5.9
import PackageDescription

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
            swiftSettings: [
                // The Command Line Tools toolchain ships Testing as a framework
                // (not a plain module), so it needs a framework search path (-F).
                .unsafeFlags(["-F",
                    "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"])
            ],
            linkerSettings: [
                // Link against the Testing framework binary and add rpaths so
                // dyld can find Testing.framework and lib_TestingInterop.dylib
                // at runtime (Command Line Tools layout).
                .unsafeFlags(["-F",
                    "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-framework", "Testing",
                    "-Xlinker", "-rpath",
                    "-Xlinker",
                    "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker",
                    "/Library/Developer/CommandLineTools/Library/Developer/usr/lib"])
            ]
        ),
    ]
)
