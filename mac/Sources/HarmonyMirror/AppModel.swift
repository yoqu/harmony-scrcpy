import Foundation
import SwiftUI
import HarmonyKit

/// Top-level observable state for the app. Owns device discovery, the active
/// video source, and the input controller, and exposes high-level actions the
/// mirror surface calls in response to user input.
enum MirrorMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case realtime = "Real-time"
    case screenshot = "Screenshot"
    var id: String { rawValue }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selectedSerial: String?
    @Published var state: SourceState = .idle
    @Published var deviceSize: DisplaySize?
    @Published var statusText: String = "Ready"
    @Published var isBusy = false
    @Published var mode: MirrorMode = .auto

    // Device-app coordinates.
    static let bundleName = "com.harmonymirror.stream"
    static let abilityName = "EntryAbility"
    static let devicePort = 8642
    static let localPort = 18642

    /// Bumped each time a new source is created so the surface re-subscribes.
    @Published private(set) var sourceGeneration = 0
    private(set) var activeSource: VideoSource?

    let hdc = HdcClient()
    private var input: InputController?
    private var mapper: CoordinateMapper?
    private var stateTask: Task<Void, Never>?
    private var fallbackTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var connectedSerial: String?
    private var realtimeActive = false
    /// Encoded video frame size/rotation from the stream header (diagnostics only;
    /// input mapping always uses the native display resolution).
    private var streamSize: DisplaySize?
    private var streamRotation = 0

    var hdcAvailable: Bool { hdc.config.hdcExists }

    // MARK: - Device discovery

    func refreshDevices() async {
        guard hdcAvailable else {
            statusText = "hdc not found at \(hdc.config.hdcPath)"
            return
        }
        do {
            let serials = try await hdc.listTargets()
            var described: [Device] = []
            for s in serials {
                if let d = try? await hdc.describe(s) {
                    described.append(d)
                } else {
                    described.append(Device(serial: s))
                }
            }
            self.devices = described
            if selectedSerial == nil { selectedSerial = described.first?.serial }
            statusText = described.isEmpty ? "No devices connected" : "\(described.count) device(s)"
        } catch {
            statusText = "Failed to list devices: \(error)"
        }
    }

    // MARK: - Connection

    func connect() async {
        guard let serial = selectedSerial else { return }
        await connect(serial)
    }

    func connect(_ serial: String) async {
        disconnect()
        isBusy = true
        statusText = "Connecting to \(serial)…"
        defer { isBusy = false }
        do {
            let size = try await hdc.displaySize(serial)
            self.connectedSerial = serial
            self.deviceSize = size
            self.mapper = CoordinateMapper(device: size)
            self.input = InputController(hdc: hdc, serial: serial, device: size)

            switch mode {
            case .screenshot:
                startScreenshot(serial: serial, size: size)
            case .realtime:
                await startRealtime(serial: serial, size: size, allowFallback: false)
            case .auto:
                await startRealtime(serial: serial, size: size, allowFallback: true)
            }
        } catch {
            statusText = "Connect failed: \(error)"
            state = .stopped(reason: "\(error)")
        }
    }

    /// Real-time path: ensure the app is installed+foregrounded, forward the port,
    /// and connect the H.264 stream. Falls back to screenshots if requested.
    private func startRealtime(serial: String, size: DisplaySize, allowFallback: Bool) async {
        let installed = (try? await hdc.isInstalled(serial, bundle: Self.bundleName)) ?? false
        guard installed else {
            if allowFallback {
                statusText = "Device app not installed — using screenshot mode. Install the HAP for real-time."
                startScreenshot(serial: serial, size: size)
            } else {
                statusText = "Device app (\(Self.bundleName)) not installed. Sign & install the HAP first."
                state = .stopped(reason: "app not installed")
            }
            return
        }

        try? await hdc.launchAbility(serial, bundle: Self.bundleName, ability: Self.abilityName)
        try? await hdc.removeForward(serial, localPort: Self.localPort, remotePort: Self.devicePort)
        do {
            try await hdc.forwardPort(serial, localPort: Self.localPort, remotePort: Self.devicePort)
        } catch {
            statusText = "Port forward failed: \(error)"
            if allowFallback { startScreenshot(serial: serial, size: size) }
            return
        }

        realtimeActive = true
        attachRealtimeSource(serial: serial, size: size)
        statusText = "Connecting real-time stream… tap “Start Mirroring” on the device and allow capture."

        if allowFallback {
            // If the device never starts streaming, fall back to screenshots.
            scheduleRealtimeFallback(serial: serial, size: size)
        }
    }

    /// Create and start a RealtimeVideoSource, wiring header + state handling with
    /// automatic reconnection on unexpected drops.
    private func attachRealtimeSource(serial: String, size: DisplaySize) {
        let source = RealtimeVideoSource(port: UInt16(Self.localPort))
        source.onHeader = { [weak self] header in
            Task { @MainActor in
                guard let self else { return }
                // IMPORTANT: input goes through `uitest`, which expects coordinates in
                // the device's NATIVE display resolution — NOT the (downscaled) video
                // stream resolution carried in the header. The mapper/input therefore
                // stay at `nativeSize` (from hdc.displaySize); the header size only
                // tells us the encoded frame dimensions (same aspect ratio), which the
                // surface renders aspect-fit. We just note rotation for the status line.
                self.streamSize = header.displaySize
                self.streamRotation = header.rotation
            }
        }
        self.activeSource = source
        self.sourceGeneration += 1

        stateTask?.cancel()
        stateTask = Task { [weak self] in
            for await s in source.states {
                guard let self else { return }
                await MainActor.run {
                    self.state = s
                    switch s {
                    case .streaming:
                        self.statusText = "Real-time mirroring \(self.deviceSize.map { "\($0.width)×\($0.height)" } ?? "")"
                    case .stopped, .reconnecting:
                        self.scheduleRealtimeReconnect(serial: serial, size: size)
                    default:
                        break
                    }
                }
            }
        }
        source.start()
    }

    /// Reconnect a dropped real-time stream after a short backoff (while the user
    /// still wants real-time on this device).
    private func scheduleRealtimeReconnect(serial: String, size: DisplaySize) {
        guard realtimeActive, connectedSerial == serial, activeSource is RealtimeVideoSource else { return }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                guard self.realtimeActive, self.connectedSerial == serial else { return }
                self.activeSource?.stop()
                self.statusText = "Reconnecting real-time stream…"
                self.attachRealtimeSource(serial: serial, size: size)
            }
        }
    }

    private func startScreenshot(serial: String, size: DisplaySize) {
        realtimeActive = false
        reconnectTask?.cancel(); reconnectTask = nil
        let source = ScreenshotVideoSource(hdc: hdc, serial: serial, device: size, maxWidth: 720)
        self.activeSource = source
        self.sourceGeneration += 1
        observeState(of: source)
        source.start()
        statusText = "Mirroring \(serial) (\(size.width)×\(size.height)) — screenshot mode"
    }

    private func scheduleRealtimeFallback(serial: String, size: DisplaySize) {
        fallbackTask?.cancel()
        fallbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled else { return }
            await MainActor.run {
                if case .streaming = self.state { return }
                guard self.activeSource is RealtimeVideoSource else { return }
                self.statusText = "Real-time stream not started — falling back to screenshot mode."
                self.activeSource?.stop()
                self.startScreenshot(serial: serial, size: size)
            }
        }
    }

    func disconnect() {
        realtimeActive = false
        stateTask?.cancel(); stateTask = nil
        fallbackTask?.cancel(); fallbackTask = nil
        reconnectTask?.cancel(); reconnectTask = nil
        activeSource?.stop()
        activeSource = nil
        input = nil
        mapper = nil
        if let serial = connectedSerial {
            Task { try? await hdc.removeForward(serial, localPort: Self.localPort, remotePort: Self.devicePort) }
        }
        connectedSerial = nil
        state = .idle
    }

    private func observeState(of source: VideoSource) {
        stateTask = Task { [weak self] in
            for await s in source.states {
                await MainActor.run { self?.state = s }
            }
        }
    }

    // MARK: - Input forwarding (called by the mirror surface)

    func tap(at viewPoint: CGPoint, in viewSize: CGSize) {
        guard let mapper, let input else { return }
        let (x, y) = mapper.devicePoint(forViewPoint: viewPoint, in: viewSize)
        Task { try? await input.tap(x: x, y: y) }
    }

    func longPress(at viewPoint: CGPoint, in viewSize: CGSize) {
        guard let mapper, let input else { return }
        let (x, y) = mapper.devicePoint(forViewPoint: viewPoint, in: viewSize)
        Task { try? await input.longPress(x: x, y: y) }
    }

    /// A drag/swipe released after `duration` seconds. We send one fast on-device
    /// gesture (uitest has no held-touch state, so live finger-tracking isn't
    /// possible — but high velocity makes it complete in ~0.1–0.3s instead of
    /// the multi-second crawl of uitest's default velocity).
    func swipe(from: CGPoint, to: CGPoint, in viewSize: CGSize, isDrag: Bool, duration: TimeInterval = 0) {
        guard let mapper, let input else { return }
        let a = mapper.devicePoint(forViewPoint: from, in: viewSize)
        let b = mapper.devicePoint(forViewPoint: to, in: viewSize)
        let dist = hypot(Double(b.x - a.x), Double(b.y - a.y))
        if isDrag {
            // Object drag-and-drop: moderate speed so the press registers as a drag.
            let velocity = Int(min(12000, max(2500, dist / 0.30)))
            Task { try? await input.swipe(fromX: a.x, fromY: a.y, toX: b.x, toY: b.y, velocity: velocity, isDrag: true) }
        } else {
            // Flick/scroll: complete in ~0.1s.
            let velocity = Int(min(40000, max(6000, dist / 0.08)))
            Task { try? await input.swipe(fromX: a.x, fromY: a.y, toX: b.x, toY: b.y, velocity: velocity) }
        }
    }

    func scroll(at viewPoint: CGPoint, in viewSize: CGSize, deltaY: CGFloat) {
        guard let mapper, let input, let dev = deviceSize else { return }
        let (x, y) = mapper.devicePoint(forViewPoint: viewPoint, in: viewSize)
        // Map wheel delta to a momentum fling centered at the pointer.
        let amount = Int(max(200, min(1100, abs(deltaY) * 26)))
        let dir = deltaY < 0 ? 1 : -1 // natural scrolling: content follows the wheel
        let toY = clampInt(y + dir * amount, 1, dev.height - 1)
        Task { try? await input.fling(fromX: x, fromY: y, toX: x, toY: toY, velocity: 20000) }
    }

    func handleKey(keyCode: Int, characters: String) {
        guard let input else { return }
        let action = KeyTranslator.translate(keyCode: keyCode, characters: characters)
        Task {
            switch action {
            case .text(let s): try? await input.inputText(s)
            case .keyCode(let c): try? await input.keyCode(c)
            case .named(let n): try? await input.key(n)
            case .none: break
            }
        }
    }

    func pressHardware(_ key: NamedKey) {
        guard let input else { return }
        Task { try? await input.key(key) }
    }
}

private func clampInt(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
