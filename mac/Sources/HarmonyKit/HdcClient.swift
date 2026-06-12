import Foundation

/// High-level async interface to the `hdc` command-line tool.
///
/// Every method targets a specific device serial (when given) using `hdc -t <serial>`.
public struct HdcClient: Sendable {
    public let config: HarmonyConfig

    public init(config: HarmonyConfig = .resolve()) {
        self.config = config
    }

    // MARK: - Raw invocation

    @discardableResult
    public func run(_ args: [String], timeout: TimeInterval? = 30) async throws -> ProcessResult {
        try await ProcessRunner.run(config.hdcPath, args, timeout: timeout)
    }

    /// Run a shell command on the device, returning its combined result.
    @discardableResult
    public func shell(_ serial: String?, _ command: String, timeout: TimeInterval? = 30) async throws -> ProcessResult {
        var args: [String] = []
        if let serial { args += ["-t", serial] }
        args += ["shell", command]
        return try await run(args, timeout: timeout)
    }

    // MARK: - Device discovery

    /// Return the serials of all connected devices (`hdc list targets`).
    public func listTargets() async throws -> [String] {
        let result = try await run(["list", "targets"], timeout: 10)
        return result.stdoutString
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.lowercased() != "[empty]" }
    }

    /// Query a system parameter via `param get`.
    public func param(_ serial: String?, _ key: String) async throws -> String? {
        let r = try await shell(serial, "param get \(key)", timeout: 10)
        let out = r.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty || out.lowercased().contains("fail") { return nil }
        return out
    }

    /// Build a fully-populated `Device` (model/brand/display size) for a serial.
    public func describe(_ serial: String) async throws -> Device {
        async let model = param(serial, "const.product.model")
        async let brand = param(serial, "const.product.brand")
        let size = try? await displaySize(serial)
        return Device(serial: serial,
                      model: try await model,
                      brand: try await brand,
                      displaySize: size)
    }

    /// Determine the native display pixel size by parsing `snapshot_display` metadata.
    public func displaySize(_ serial: String) async throws -> DisplaySize {
        // snapshot_display prints e.g. "process: display 0, file type: png, width: 1260, height: 2720"
        let r = try await shell(serial, "snapshot_display -f /data/local/tmp/.hm_probe.jpeg -t jpeg", timeout: 15)
        let text = r.stdoutString + "\n" + r.stderrString
        if let size = Self.parseDisplaySize(text) { return size }
        throw HdcError.message("Unable to determine display size from: \(text.prefix(200))")
    }

    /// Parse a "width: W, height: H" pair from snapshot_display output. Pure for testing.
    public static func parseDisplaySize(_ text: String) -> DisplaySize? {
        func value(_ key: String) -> Int? {
            // Match the LAST occurrence so the native-size line wins over any header.
            guard let range = text.range(of: "\(key):", options: [.backwards]) else { return nil }
            let tail = text[range.upperBound...]
            let digits = tail.drop(while: { $0 == " " }).prefix(while: { $0.isNumber })
            return Int(digits)
        }
        guard let w = value("width"), let h = value("height"), w > 0, h > 0 else { return nil }
        return DisplaySize(width: w, height: h)
    }

    // MARK: - Screenshot

    private static let remoteCapPath = "/data/local/tmp/.hm_frame.jpeg"

    /// Capture a single JPEG screenshot, optionally downscaled to `maxWidth`.
    /// Returns the JPEG bytes.
    public func screenshot(_ serial: String, maxWidth: Int? = nil, device: DisplaySize? = nil) async throws -> Data {
        var cmd = "snapshot_display -f \(Self.remoteCapPath) -t jpeg"
        if let maxWidth, let device, device.width > 0 {
            let scale = Double(maxWidth) / Double(device.width)
            let w = maxWidth
            let h = max(1, Int((Double(device.height) * scale).rounded()))
            cmd += " -w \(w) -h \(h)"
        }
        cmd += " >/dev/null 2>&1"
        _ = try await shell(serial, cmd, timeout: 15)

        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("hm_frame_\(serial.hashValue).jpeg")
        try await fileRecv(serial, remote: Self.remoteCapPath, local: local.path)
        defer { try? FileManager.default.removeItem(at: local) }
        let data = try Data(contentsOf: local)
        guard data.count > 256 else { throw HdcError.message("Screenshot too small (\(data.count) bytes)") }
        return data
    }

    // MARK: - File transfer

    public func fileRecv(_ serial: String, remote: String, local: String) async throws {
        var args: [String] = []
        if !serial.isEmpty { args += ["-t", serial] }
        args += ["file", "recv", remote, local]
        let r = try await run(args, timeout: 30)
        guard r.succeeded else {
            throw HdcError.message("file recv failed: \(r.stderrString)\(r.stdoutString)")
        }
    }

    public func fileSend(_ serial: String, local: String, remote: String) async throws {
        var args: [String] = []
        if !serial.isEmpty { args += ["-t", serial] }
        args += ["file", "send", local, remote]
        let r = try await run(args, timeout: 120)
        guard r.succeeded else {
            throw HdcError.message("file send failed: \(r.stderrString)\(r.stdoutString)")
        }
    }

    // MARK: - Port forwarding

    /// Forward a Mac-side local TCP port to a device-side TCP port.
    /// After this, connecting to 127.0.0.1:`localPort` on the Mac reaches `remotePort` on the device.
    public func forwardPort(_ serial: String, localPort: Int, remotePort: Int) async throws {
        var args: [String] = []
        if !serial.isEmpty { args += ["-t", serial] }
        args += ["fport", "tcp:\(localPort)", "tcp:\(remotePort)"]
        let r = try await run(args, timeout: 10)
        guard r.succeeded, !r.stdoutString.lowercased().contains("fail") else {
            throw HdcError.message("fport failed: \(r.stdoutString)\(r.stderrString)")
        }
    }

    public func removeForward(_ serial: String, localPort: Int, remotePort: Int) async throws {
        var args: [String] = []
        if !serial.isEmpty { args += ["-t", serial] }
        args += ["fport", "rm", "tcp:\(localPort)", "tcp:\(remotePort)"]
        _ = try? await run(args, timeout: 10)
    }

    // MARK: - App install

    /// Whether a bundle is installed on the device.
    public func isInstalled(_ serial: String, bundle: String) async throws -> Bool {
        let r = try await shell(serial, "bm dump -n \(bundle)", timeout: 15)
        let out = r.stdoutString
        return out.contains(bundle) && !out.lowercased().contains("not find")
    }

    /// Launch an ability (brings the app to the foreground — required for capture consent).
    public func launchAbility(_ serial: String, bundle: String, ability: String) async throws {
        let r = try await shell(serial, "aa start -b \(bundle) -a \(ability)", timeout: 15)
        let combined = (r.stdoutString + r.stderrString).lowercased()
        if combined.contains("error") && !combined.contains("start ability successfully") {
            throw HdcError.message("aa start failed: \(r.stdoutString)\(r.stderrString)")
        }
    }

    public func install(_ serial: String, hapPath: String) async throws {
        var args: [String] = []
        if !serial.isEmpty { args += ["-t", serial] }
        args += ["install", "-r", hapPath]
        let r = try await run(args, timeout: 180)
        let combined = r.stdoutString + r.stderrString
        guard combined.lowercased().contains("success") else {
            throw HdcError.message("install failed: \(combined)")
        }
    }
}

public enum HdcError: Error, CustomStringConvertible {
    case message(String)
    public var description: String {
        switch self { case .message(let m): return m }
    }
}
