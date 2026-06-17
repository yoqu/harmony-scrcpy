import Foundation
import SwiftUI
import AppKit
import HarmonyKit

/// Top-level observable state for the app. Owns device discovery, the active
/// video source, and the input controller, and exposes high-level actions the
/// mirror surface calls in response to user input.
@MainActor
final class AppModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selectedSerial: String? {
        didSet { if oldValue != selectedSerial { missedPolls = 0 } }
    }
    @Published var state: SourceState = .idle {
        didSet { updateBarForStateChange() }
    }
    @Published var deviceSize: DisplaySize?
    @Published var statusText: String = "Ready"
    @Published var isBusy = false
    @Published var mode: MirrorMode = .auto

    // Minimal-UI state
    @Published private(set) var activePath: ActiveVideoPath = .none
    @Published var controlBarVisible = true
    @Published var modePopoverShown = false
    @Published var showSetupGuide = false
    /// True while the pointer is anywhere over the window (fades traffic lights in).
    @Published var windowHovered = false
    /// True while the pointer is over the floating bar itself (pins it open).
    var barPinnedByHover = false
    /// In-progress IME composition (pinyin etc.), shown as an overlay because
    /// the phone can't render Mac-side marked text.
    @Published var composingText = ""
    /// Auto-collapse the phone's soft keyboard whenever it pops up. The panel
    /// is a blank (system-masked) but still tappable area in the realtime
    /// stream, and typing happens through the Mac IME anyway.
    @Published var autoHideKeyboard = UserDefaults.standard.bool(forKey: "autoHideKeyboard") {
        didSet { UserDefaults.standard.set(autoHideKeyboard, forKey: "autoHideKeyboard") }
    }

    // Setup-guide state
    @Published var hapInstalled: Bool?
    @Published var signingAvailable = false
    @Published var installLog = ""
    @Published var installRunning = false
    private var installProcess: Process?

    /// Repository root containing scripts/install_and_run.sh, if locatable.
    let repoRoot: String? = RepoLocator.findRepoRoot(
        executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0])

    /// Aspect ratio the window should be locked to (device screen plus the
    /// phone-chassis chrome drawn around it).
    var windowAspect: CGSize {
        let screen = deviceSize.map { CGSize(width: $0.width, height: $0.height) }
            ?? CGSize(width: 9, height: 19.5)
        return PhoneChrome.contentAspect(forScreen: screen)
    }

    /// Show the "enable real-time" hint while Auto mode has fallen back to
    /// screenshots because the device app is missing.
    var showsRealtimeHint: Bool {
        mode == .auto && activePath == .screenshot && hapInstalled == false
    }

    // Device-app coordinates.
    static let bundleName = "com.harmonymirror.stream"
    static let abilityName = "EntryAbility"
    static let devicePort = 8642
    static let localPort = 18642
    static let controlDevicePort = 8643
    static let controlLocalPort = 18643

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
    private var connectGeneration = 0
    private var teardownTask: Task<Void, Never>?
    private var realtimeActive = false

    // Clipboard sync (realtime mode only — rides the device app's control channel).
    private var controlChannel: DeviceControlChannel?
    private var clipboardLogic = ClipboardSyncLogic()
    private var clipboardPollTask: Task<Void, Never>?
    private var lastPasteboardChangeCount = NSPasteboard.general.changeCount

    var hdcAvailable: Bool { hdc.config.hdcExists }

    // MARK: - Device discovery (background polling; no manual refresh)

    private var pollTask: Task<Void, Never>?
    private var knownDevices: [String: Device] = [:]
    private var missedPolls = 0

    func startDevicePolling() {
        guard pollTask == nil, hdcAvailable else { return }
        // Sleep first: the caller does an explicit awaited initial poll, so the
        // loop must not race it with a concurrent duplicate.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self else { return }
                await self.pollDevicesOnce()
            }
        }
    }

    /// Re-resolve hdc availability (e.g. after the user installs the toolchain).
    func recheckToolchain() {
        objectWillChange.send()
        if hdcAvailable {
            startDevicePolling()
            // The poll loop sleeps before its first poll; check right away.
            Task { await pollDevicesOnce() }
        }
    }


    func pollDevicesOnce() async {
        guard hdcAvailable, let serials = try? await hdc.listTargets() else { return }
        var list: [Device] = []
        for s in serials {
            if let cached = knownDevices[s] {
                list.append(cached)
            } else {
                if let d = try? await hdc.describe(s) {
                    knownDevices[s] = d
                    list.append(d)
                } else {
                    list.append(Device(serial: s))
                }
            }
        }
        knownDevices = knownDevices.filter { serials.contains($0.key) }
        devices = list
        if let sel = selectedSerial {
            if serials.contains(sel) {
                missedPolls = 0
            } else {
                missedPolls += 1
                if missedPolls >= 2 {
                    missedPolls = 0
                    if connectedSerial == sel {
                        disconnect()
                        statusText = "Device disconnected"
                    }
                    selectedSerial = serials.first
                }
            }
        } else {
            selectedSerial = serials.first
        }
    }

    // MARK: - Connection

    func connect() async {
        guard let serial = selectedSerial else { return }
        await connect(serial)
    }

    func connect(_ serial: String) async {
        disconnect()
        connectGeneration += 1
        let gen = connectGeneration
        isBusy = true
        statusText = "Connecting to \(serial)…"
        defer { if gen == connectGeneration { isBusy = false } }
        // Let the previous session's port teardown finish so it can't race
        // the forward we're about to create on the same local port.
        await teardownTask?.value
        guard gen == connectGeneration else { return }
        do {
            let size = try await hdc.displaySize(serial)
            guard gen == connectGeneration else { return }
            self.connectedSerial = serial
            self.deviceSize = size
            self.mapper = CoordinateMapper(device: size)
            self.input = InputController(hdc: hdc, serial: serial, device: size)
            startKeyboardWatch(serial: serial)

            switch mode {
            case .screenshot:
                startScreenshot(serial: serial, size: size)
            case .realtime:
                await startRealtime(serial: serial, size: size, allowFallback: false, gen: gen)
            case .auto:
                await startRealtime(serial: serial, size: size, allowFallback: true, gen: gen)
            }
        } catch {
            guard gen == connectGeneration else { return }
            statusText = "Connect failed: \(error)"
            state = .stopped(reason: "\(error)")
        }
    }

    /// The one primary action: start when stopped, stop otherwise.
    func toggleConnection() {
        switch MirrorUIState.primaryAction(state: state,
                                           hasDevice: selectedSerial != nil,
                                           isBusy: isBusy) {
        case .start(let enabled):
            guard enabled else { return }
            Task { await connect() }
        case .stop:
            disconnect()
        case .busy:
            break
        }
    }

    /// Real-time path: ensure the app is installed+foregrounded, forward the port,
    /// and connect the H.264 stream. Falls back to screenshots if requested.
    private func startRealtime(serial: String, size: DisplaySize, allowFallback: Bool, gen: Int) async {
        let installed = (try? await hdc.isInstalled(serial, bundle: Self.bundleName)) ?? false
        guard gen == connectGeneration else { return }
        hapInstalled = installed
        guard installed else {
            if allowFallback {
                statusText = "Device app not installed — using screenshot mode. Install the HAP for real-time."
                startScreenshot(serial: serial, size: size)
            } else {
                statusText = "Device app (\(Self.bundleName)) not installed. Sign & install the HAP first."
                state = .stopped(reason: "app not installed")
                // Explicit Real-time mode has no fallback — guide the user instead.
                openSetupGuide()
            }
            return
        }

        try? await hdc.launchAbility(serial, bundle: Self.bundleName, ability: Self.abilityName)
        try? await hdc.removeForward(serial, localPort: Self.localPort, remotePort: Self.devicePort)
        guard gen == connectGeneration else { return }
        do {
            try await hdc.forwardPort(serial, localPort: Self.localPort, remotePort: Self.devicePort)
        } catch {
            guard gen == connectGeneration else { return }
            statusText = "Port forward failed: \(error)"
            if allowFallback { startScreenshot(serial: serial, size: size) }
            return
        }

        guard gen == connectGeneration else { return }
        realtimeActive = true
        startClipboardSync(serial: serial)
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
        activePath = .realtime
        let source = RealtimeVideoSource(port: UInt16(Self.localPort))
        // NOTE: the stream header's size/rotation are deliberately ignored.
        // Input goes through `uitest`, which expects coordinates in the device's
        // NATIVE display resolution — NOT the (downscaled) video stream resolution
        // carried in the header. The mapper/input therefore stay at the size from
        // hdc.displaySize; the surface renders the encoded frames aspect-fit.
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
        activePath = .screenshot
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
        keyboardWatchTask?.cancel(); keyboardWatchTask = nil
        stopClipboardSync()
        activeSource?.stop()
        activeSource = nil
        input = nil
        mapper = nil
        pendingInput.removeAll()
        composingText = ""
        if let serial = connectedSerial {
            teardownTask = Task {
                try? await hdc.removeForward(serial, localPort: Self.localPort, remotePort: Self.devicePort)
                try? await hdc.removeForward(serial, localPort: Self.controlLocalPort, remotePort: Self.controlDevicePort)
            }
        }
        connectedSerial = nil
        state = .idle
        activePath = .none
    }

    // MARK: - Phone soft keyboard

    /// The IME panel is system-masked (blank) in the realtime stream but still
    /// tappable, and typing happens through the Mac IME anyway — so offer
    /// one-keystroke (⌘K) and automatic collapsing.
    private var keyboardWatchTask: Task<Void, Never>?

    /// Collapse the phone's soft keyboard. Back is only sent when the keyboard
    /// is verified visible, so a stale press can't navigate back instead.
    func hidePhoneKeyboard() {
        guard let serial = connectedSerial else { return }
        Task {
            guard (try? await hdc.softKeyboardVisible(serial)) == true else { return }
            enqueueInput(.named(.back))
        }
    }

    private func startKeyboardWatch(serial: String) {
        keyboardWatchTask?.cancel()
        keyboardWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                guard self.autoHideKeyboard, self.connectedSerial == serial else { continue }
                if (try? await self.hdc.softKeyboardVisible(serial)) == true,
                   self.autoHideKeyboard, self.connectedSerial == serial {
                    self.enqueueInput(.named(.back))
                }
            }
        }
    }

    // MARK: - Clipboard sync (macOS ⇄ device pasteboard)

    /// Forward the control port and keep the channel + both sync directions
    /// running for the realtime session. Mac→device: poll NSPasteboard for
    /// changes. Device→Mac: the device pushes pasteboard changes.
    private func startClipboardSync(serial: String) {
        stopClipboardSync()
        let channel = DeviceControlChannel(port: UInt16(Self.controlLocalPort))
        controlChannel = channel
        channel.onClipboardText = { [weak self] text in
            Task { @MainActor in self?.adoptDeviceClipboard(text) }
        }
        lastPasteboardChangeCount = NSPasteboard.general.changeCount
        clipboardPollTask = Task { [weak self] in
            try? await self?.hdc.removeForward(serial, localPort: Self.controlLocalPort,
                                               remotePort: Self.controlDevicePort)
            guard let self,
                  (try? await self.hdc.forwardPort(serial, localPort: Self.controlLocalPort,
                                                   remotePort: Self.controlDevicePort)) != nil else { return }
            channel.start()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await MainActor.run { self.pushMacClipboardIfChanged() }
            }
        }
    }

    private func stopClipboardSync() {
        clipboardPollTask?.cancel(); clipboardPollTask = nil
        controlChannel?.stop(); controlChannel = nil
    }

    private func pushMacClipboardIfChanged() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = pb.changeCount
        guard let raw = pb.string(forType: .string) else { return }
        let text = String(raw.prefix(64_000))
        guard clipboardLogic.shouldSendToDevice(text) else { return }
        controlChannel?.send(.setClipboard(text))
    }

    private func adoptDeviceClipboard(_ text: String) {
        guard clipboardLogic.shouldAdoptFromDevice(text) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        lastPasteboardChangeCount = pb.changeCount
    }

    private func observeState(of source: VideoSource) {
        stateTask?.cancel()
        stateTask = Task { [weak self] in
            for await s in source.states {
                await MainActor.run { self?.state = s }
            }
        }
    }

    // MARK: - Floating control bar visibility

    private var hideBarTask: Task<Void, Never>?

    private var barAutoHides: Bool {
        if case .streaming = state { return true }
        return false
    }

    private func updateBarForStateChange() {
        if barAutoHides {
            scheduleBarHide()
        } else {
            hideBarTask?.cancel()
            controlBarVisible = true
        }
    }

    /// Called by the mirror surface on pointer movement.
    func noteMouseActivity(nearBottom: Bool) {
        guard barAutoHides else { return }
        if nearBottom {
            if !controlBarVisible { controlBarVisible = true }
            scheduleBarHide()
        }
    }

    /// Schedule the control bar to auto-hide after 2 s of inactivity.
    ///
    /// If the timer fires while pinned (hover/popover/sheet), the bar stays
    /// visible; callers must call `scheduleBarHide()` again when unpinning
    /// (hover exit / popover dismiss).
    func scheduleBarHide() {
        hideBarTask?.cancel()
        hideBarTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.barAutoHides && !self.barPinnedByHover
                && !self.modePopoverShown && !self.showSetupGuide
                && self.controlBarVisible {
                self.controlBarVisible = false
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
        enqueueInput(KeyTranslator.translate(keyCode: keyCode, characters: characters))
    }

    /// Text committed by the keyboard or an input method (may be a whole
    /// composed CJK string).
    func commitText(_ text: String) {
        enqueueText(text)
    }

    /// An NSTextInputClient editing command (deleteBackward:, insertNewline:, …).
    func handleCommand(selector: String) {
        enqueueInput(KeyTranslator.action(forSelector: selector))
    }

    /// ⌘V: type the Mac pasteboard into the focused field on the device, and
    /// (best effort) mirror it onto the device pasteboard.
    func pasteFromMac() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        let capped = String(text.prefix(4000))
        if clipboardLogic.shouldSendToDevice(capped) {
            controlChannel?.send(.setClipboard(capped))
        }
        enqueueText(capped)
    }

    // MARK: - Ordered input queue
    //
    // All key/text events funnel through one FIFO drained by a single task:
    // injection order matches typing order (per-event `Task {}`s could reorder),
    // and bursts of characters coalesce into one `uiInput text` round trip.

    private var pendingInput: [KeyAction] = []
    private var inputDrainTask: Task<Void, Never>?

    /// Split on newlines so pasted multi-line text becomes text+Enter sequences.
    private func enqueueText(_ text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (i, line) in lines.enumerated() {
            if i > 0 { enqueueInput(.keyCode(HarmonyKeyCode.enter.rawValue)) }
            if !line.isEmpty { enqueueInput(.text(String(line))) }
        }
    }

    private func enqueueInput(_ action: KeyAction) {
        guard input != nil else { return }
        if case .none = action { return }
        if case .text(let s) = action, case .text(let prev)? = pendingInput.last {
            pendingInput[pendingInput.count - 1] = .text(prev + s)
        } else {
            pendingInput.append(action)
        }
        drainInputIfNeeded()
    }

    private func drainInputIfNeeded() {
        guard inputDrainTask == nil else { return }
        inputDrainTask = Task { @MainActor [weak self] in
            while let self, !self.pendingInput.isEmpty, let input = self.input {
                switch self.pendingInput.removeFirst() {
                case .text(let s):
                    // uitest injects text by pasting via the device clipboard;
                    // keep the sync logic from echoing the keystrokes back.
                    self.clipboardLogic.noteInjectedText(s)
                    try? await input.inputText(s)
                case .keyCode(let c): try? await input.keyCode(c)
                case .named(let n): try? await input.key(n)
                case .none: break
                }
            }
            self?.inputDrainTask = nil
        }
    }

    func pressHardware(_ key: NamedKey) {
        guard let input else { return }
        // No HarmonyOS keycode reliably opens recents (KEYCODE_MENU is a
        // no-op on NEXT); a slow swipe up from the bottom edge triggers the
        // system's recent-tasks gesture instead.
        if key == .menu, let dev = deviceSize {
            let x = dev.width / 2
            Task {
                try? await input.swipe(fromX: x, fromY: dev.height - 10,
                                       toX: x, toY: Int(Double(dev.height) * 0.70),
                                       velocity: 600)
            }
            return
        }
        Task { try? await input.key(key) }
    }

    // MARK: - Setup guide (HAP install fallback)

    func openSetupGuide() {
        showSetupGuide = true
        Task { await refreshSetupChecks() }
    }

    func refreshSetupChecks() async {
        let root = repoRoot
        signingAvailable = await Task.detached { Self.detectSigningMaterial(repoRoot: root) }.value
        guard hdcAvailable, let serial = selectedSerial else {
            hapInstalled = nil
            return
        }
        hapInstalled = (try? await hdc.isInstalled(serial, bundle: Self.bundleName)) ?? false
    }

    /// Signing is possible when signing/signing.env exists or DevEco already
    /// produced a *-signed.hap build artifact.
    nonisolated static func detectSigningMaterial(repoRoot: String?) -> Bool {
        guard let root = repoRoot else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: "\(root)/signing/signing.env") { return true }
        if let paths = fm.enumerator(atPath: "\(root)/device/entry/build") {
            for case let p as String in paths where p.hasSuffix("-signed.hap") { return true }
        }
        return false
    }

    /// Run scripts/install_and_run.sh, streaming its output into installLog.
    /// On success, reconnect in real-time-capable mode.
    func runOneClickInstall() {
        guard let root = repoRoot, let serial = selectedSerial, !installRunning else { return }
        installRunning = true
        installLog = ""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["\(root)/scripts/install_and_run.sh", serial]
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendInstallLog(text) }
        }
        process.terminationHandler = { [weak self] p in
            Task { @MainActor in
                guard let self else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
                if let rest = try? pipe.fileHandleForReading.readToEnd(),
                   let text = String(data: rest, encoding: .utf8),
                   !text.isEmpty {
                    self.appendInstallLog(text)
                }
                self.installProcess = nil
                self.installRunning = false
                if p.terminationStatus == 0 {
                    self.installLog += "\n✅ Install finished.\n"
                    await self.refreshSetupChecks()
                    await self.connect()
                } else {
                    self.installLog += "\n❌ Install failed (exit \(p.terminationStatus)). See log above.\n"
                }
            }
        }
        do {
            installProcess = process
            try process.run()
        } catch {
            installProcess = nil
            installRunning = false
            installLog += "Failed to launch installer: \(error)\n"
        }
    }

    /// Append installer output, trimming the front so a verbose hvigor build
    /// can't make the log view's full-string re-layout quadratically expensive.
    private func appendInstallLog(_ text: String) {
        installLog += text
        if installLog.count > 64_000 {
            installLog = "\u{2026}\n" + installLog.suffix(48_000)
        }
    }

    func cancelInstall() {
        guard let p = installProcess, p.isRunning else { return }
        p.terminate()
        installLog += "\n⚠️ Install cancelled.\n"
    }
}

private func clampInt(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
