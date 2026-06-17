import Foundation

/// Hardware-style keys that map to `uitest uiInput keyEvent` named events.
public enum NamedKey: String, Sendable {
    case back = "Back"
    case home = "Home"
    case power = "Power"
    case menu = "Menu"
    case volumeUp = "VolumeUp"
    case volumeDown = "VolumeDown"

    /// uitest only understands Back/Home/Power by name; the rest are sent as
    /// raw ohos.multimodalInput keycodes.
    var fallbackKeyCode: Int? {
        switch self {
        case .menu: return 2067       // KEYCODE_MENU — recent tasks / menu
        case .volumeUp: return 16     // KEYCODE_VOLUME_UP
        case .volumeDown: return 17   // KEYCODE_VOLUME_DOWN
        case .back, .home, .power: return nil
        }
    }
}

/// Translates high-level gestures into `uitest uiInput` shell commands and runs them.
///
/// Coordinates are device pixels in the current display orientation. Use a
/// `CoordinateMapper` to convert from view points first.
public actor InputController {
    private let hdc: HdcClient
    private let serial: String
    public private(set) var device: DisplaySize

    public init(hdc: HdcClient, serial: String, device: DisplaySize) {
        self.hdc = hdc
        self.serial = serial
        self.device = device
    }

    public func updateDisplay(_ size: DisplaySize) {
        self.device = size
    }

    // MARK: - Gestures

    public func tap(x: Int, y: Int) async throws {
        try await uiInput("click \(x) \(y)")
    }

    public func doubleTap(x: Int, y: Int) async throws {
        try await uiInput("doubleClick \(x) \(y)")
    }

    public func longPress(x: Int, y: Int) async throws {
        try await uiInput("longClick \(x) \(y)")
    }

    /// Swipe/drag. `velocity` 200...40000 (default 600). Use `drag` for slow press-move.
    public func swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, velocity: Int? = nil, isDrag: Bool = false) async throws {
        let verb = isDrag ? "drag" : "swipe"
        var cmd = "\(verb) \(fromX) \(fromY) \(toX) \(toY)"
        if let velocity { cmd += " \(velocity)" }
        try await uiInput(cmd)
    }

    /// Fling gesture in a direction (0:left 1:right 2:up 3:down).
    public func directionalFling(direction: Int, velocity: Int? = nil) async throws {
        var cmd = "dircFling \(direction)"
        if let velocity { cmd += " \(velocity)" }
        try await uiInput(cmd)
    }

    /// Positional fling (momentum scroll) from one point to another.
    public func fling(fromX: Int, fromY: Int, toX: Int, toY: Int, velocity: Int) async throws {
        try await uiInput("fling \(fromX) \(fromY) \(toX) \(toY) \(velocity)")
    }

    // MARK: - Keys & text

    public func key(_ named: NamedKey) async throws {
        if let code = named.fallbackKeyCode {
            try await keyCode(code)
        } else {
            try await uiInput("keyEvent \(named.rawValue)")
        }
    }

    public func keyCode(_ code: Int) async throws {
        try await uiInput("keyEvent \(code)")
    }

    /// Inject text at the currently focused field.
    public func inputText(_ text: String) async throws {
        guard !text.isEmpty else { return }
        try await uiInput("text \(Self.shellQuote(text))")
    }

    /// Inject text by first tapping a coordinate to focus it.
    public func inputText(_ text: String, atX x: Int, y: Int) async throws {
        guard !text.isEmpty else { return }
        try await uiInput("inputText \(x) \(y) \(Self.shellQuote(text))")
    }

    // MARK: - Internals

    private func uiInput(_ subcommand: String) async throws {
        let r = try await hdc.shell(serial, "uitest uiInput \(subcommand)", timeout: 10)
        // uitest prints "No Error" / "No Error\n" on success.
        let combined = (r.stdoutString + r.stderrString)
        if combined.lowercased().contains("error") && !combined.lowercased().contains("no error") {
            throw HdcError.message("uiInput failed (\(subcommand)): \(combined.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    /// Single-quote a string for safe POSIX shell embedding.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
