import Foundation

/// Mirror transport selection (user intent).
public enum MirrorMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case realtime = "Real-time"
    case screenshot = "Screenshot"
    public var id: String { rawValue }
}

/// The video path actually carrying frames right now.
public enum ActiveVideoPath: Equatable, Sendable {
    case none
    case realtime
    case screenshot
}

/// What the single start/stop button should show and do.
public enum PrimaryAction: Equatable, Sendable {
    case start(enabled: Bool)
    case stop
    case busy

    /// Whether the primary button should be tappable.
    public var isEnabled: Bool {
        switch self {
        case .start(let enabled): return enabled
        case .stop: return true
        case .busy: return false
        }
    }
}

/// Pure decision logic for the minimal control bar.
public enum MirrorUIState {
    /// Single start/stop button: exactly one action exists at any time.
    public static func primaryAction(state: SourceState, hasDevice: Bool, isBusy: Bool) -> PrimaryAction {
        if isBusy { return .busy }
        switch state {
        case .idle, .stopped:
            return .start(enabled: hasDevice)
        case .connecting, .reconnecting, .streaming:
            return .stop
        }
    }

    /// SF Symbol for the connection-mode status icon. In Auto mode the icon
    /// reflects the path actually in use, badged as Auto.
    public static func modeGlyph(mode: MirrorMode, path: ActiveVideoPath)
        -> (systemName: String, isAutoBadged: Bool) {
        switch mode {
        case .realtime: return ("bolt.fill", false)
        case .screenshot: return ("camera.viewfinder", false)
        case .auto:
            switch path {
            case .realtime: return ("bolt.fill", true)
            case .screenshot: return ("camera.viewfinder", true)
            case .none: return ("bolt.badge.a", false)
            }
        }
    }
}

/// Locates the repository root (the directory containing scripts/install_and_run.sh)
/// so the app can run the one-click HAP installer.
public enum RepoLocator {
    public static func findRepoRoot(
        executablePath: String,
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        let marker = "scripts/install_and_run.sh"
        if let explicit = env["HM_REPO_ROOT"], !explicit.isEmpty, fileExists("\(explicit)/\(marker)") {
            return explicit
        }
        var dir = URL(fileURLWithPath: executablePath).deletingLastPathComponent()
        for _ in 0..<10 {
            if fileExists(dir.appendingPathComponent(marker).path) { return dir.path }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return nil
    }
}
