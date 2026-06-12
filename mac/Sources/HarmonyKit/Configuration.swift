import Foundation

/// Global configuration for locating the HarmonyOS command-line toolchain.
///
/// Resolution order for the `hdc` binary:
///   1. Explicit `hdcPath` passed to the initializer
///   2. `HDC` environment variable
///   3. `HM_TOOLCHAINS` / `HM_SDK` / `HM_CLT` environment variables
///   4. The known default install location
public struct HarmonyConfig: Sendable {
    public var hdcPath: String

    public static let defaultCLT = "/Users/yoqu/Downloads/command-line-tools"

    public init(hdcPath: String) {
        self.hdcPath = hdcPath
    }

    public static func resolve(env: [String: String] = ProcessInfo.processInfo.environment) -> HarmonyConfig {
        if let explicit = env["HDC"], !explicit.isEmpty {
            return HarmonyConfig(hdcPath: explicit)
        }
        let toolchains: String
        if let tc = env["HM_TOOLCHAINS"], !tc.isEmpty {
            toolchains = tc
        } else if let sdk = env["HM_SDK"], !sdk.isEmpty {
            toolchains = "\(sdk)/toolchains"
        } else {
            let clt = env["HM_CLT"].flatMap { $0.isEmpty ? nil : $0 } ?? defaultCLT
            toolchains = "\(clt)/sdk/default/openharmony/toolchains"
        }
        return HarmonyConfig(hdcPath: "\(toolchains)/hdc")
    }

    /// Whether the resolved hdc binary actually exists and is executable.
    public var hdcExists: Bool {
        FileManager.default.isExecutableFile(atPath: hdcPath)
    }
}
