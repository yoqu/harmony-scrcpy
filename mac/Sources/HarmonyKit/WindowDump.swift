import Foundation

/// Parsing helpers for `hidumper -s WindowManagerService -a '-a'` output.
public enum WindowDump {
    /// Whether an input-method window (`softKeyboard*`) is currently visible.
    ///
    /// The dump lists one window per line:
    ///   WindowName DisplayId Pid WinId Type Mode Flag ZOrd …
    /// A hidden window reports ZOrd -1; anything else is on screen.
    public static func softKeyboardVisible(_ dump: String) -> Bool {
        for line in dump.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let name = fields.first,
                  name.lowercased().hasPrefix("softkeyboard"),
                  fields.count > 7,
                  let zOrder = Int(fields[7]) else { continue }
            if zOrder != -1 { return true }
        }
        return false
    }
}

public extension HdcClient {
    /// Whether the device's soft keyboard (IME panel) is currently shown.
    func softKeyboardVisible(_ serial: String) async throws -> Bool {
        let r = try await shell(serial, "hidumper -s WindowManagerService -a '-a'", timeout: 10)
        return WindowDump.softKeyboardVisible(r.stdoutString)
    }
}
