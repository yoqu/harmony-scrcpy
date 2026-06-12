# macOS Minimal Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild the HarmonyMirror macOS UI as a minimal, aspect-locked, full-bleed mirror window with a floating auto-hiding control bar and a guided HAP-install fallback panel.

**Architecture:** All UI work stays in `mac/Sources/HarmonyMirror` (SwiftUI). Pure decision logic (single start/stop button state machine, mode-icon glyph, repo-root discovery) moves into `HarmonyKit` so it is unit-testable. The window is ratio-locked via `NSWindow.contentAspectRatio`; device discovery becomes a 2.5 s background poll; the HAP guide shells out to the existing `scripts/install_and_run.sh`.

**Tech Stack:** Swift 5.9 SwiftPM package (`mac/`), SwiftUI + AppKit, XCTest. Spec: `docs/superpowers/specs/2026-06-12-macos-minimal-redesign-design.md`.

**Build/test commands (run from `/Users/yoqu/Documents/code/self/harmony-scrcpy/mac`):**
- Build: `swift build`
- Tests: `swift test`
- Launch app: `bash ../scripts/run_mac.sh`

**Ordering note:** Tasks are ordered so the package compiles after every task (new APIs are added before old call sites are rewritten).

---

### Task 0: Initialize git repository

The project is not yet a git repo; later tasks commit per-task.

**Files:**
- Create: `.gitignore`

- [ ] **Step 1: Create `.gitignore`**

```gitignore
.DS_Store
mac/.build/
device/.hvigor/
device/oh_modules/
device/entry/oh_modules/
device/entry/build/
device/build/
signing/
*.p12
*.p7b
```

- [ ] **Step 2: Init and baseline commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git init
git add -A
git commit -m "chore: baseline before macOS minimal redesign"
```

---

### Task 1: Testable UI decision logic in HarmonyKit (TDD)

Moves `MirrorMode` into HarmonyKit and adds the start/stop state machine, mode-icon glyph decision, and repo-root locator.

**Files:**
- Create: `mac/Sources/HarmonyKit/MirrorUIState.swift`
- Create: `mac/Tests/HarmonyKitTests/MirrorUIStateTests.swift`
- Modify: `mac/Package.swift` (add test target)
- Modify: `mac/Sources/HarmonyMirror/AppModel.swift` (delete local `MirrorMode` enum, lines 8–13)

- [ ] **Step 1: Add the test target to `mac/Package.swift`**

Append to the `targets:` array:

```swift
        .testTarget(
            name: "HarmonyKitTests",
            dependencies: ["HarmonyKit"]
        ),
```

- [ ] **Step 2: Write the failing tests**

Create `mac/Tests/HarmonyKitTests/MirrorUIStateTests.swift`:

```swift
import XCTest
@testable import HarmonyKit

final class MirrorUIStateTests: XCTestCase {
    // MARK: Single start/stop button state machine

    func testIdleWithDeviceShowsEnabledStart() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .idle, hasDevice: true, isBusy: false),
                       .start(enabled: true))
    }

    func testIdleWithoutDeviceShowsDisabledStart() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .idle, hasDevice: false, isBusy: false),
                       .start(enabled: false))
    }

    func testStoppedShowsStart() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .stopped(reason: "x"), hasDevice: true, isBusy: false),
                       .start(enabled: true))
    }

    func testStreamingShowsStop() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .streaming, hasDevice: true, isBusy: false), .stop)
    }

    func testConnectingShowsStop() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .connecting, hasDevice: true, isBusy: false), .stop)
    }

    func testReconnectingShowsStop() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .reconnecting(reason: "x"), hasDevice: true, isBusy: false),
                       .stop)
    }

    func testBusyWinsOverEverything() {
        XCTAssertEqual(MirrorUIState.primaryAction(state: .idle, hasDevice: true, isBusy: true), .busy)
        XCTAssertEqual(MirrorUIState.primaryAction(state: .streaming, hasDevice: true, isBusy: true), .busy)
    }

    // MARK: Mode status glyph

    func testRealtimeModeGlyph() {
        let g = MirrorUIState.modeGlyph(mode: .realtime, path: .none)
        XCTAssertEqual(g.systemName, "bolt.fill")
        XCTAssertFalse(g.isAutoBadged)
    }

    func testScreenshotModeGlyph() {
        let g = MirrorUIState.modeGlyph(mode: .screenshot, path: .screenshot)
        XCTAssertEqual(g.systemName, "camera.viewfinder")
        XCTAssertFalse(g.isAutoBadged)
    }

    func testAutoModeReflectsActivePath() {
        let rt = MirrorUIState.modeGlyph(mode: .auto, path: .realtime)
        XCTAssertEqual(rt.systemName, "bolt.fill")
        XCTAssertTrue(rt.isAutoBadged)
        let ss = MirrorUIState.modeGlyph(mode: .auto, path: .screenshot)
        XCTAssertEqual(ss.systemName, "camera.viewfinder")
        XCTAssertTrue(ss.isAutoBadged)
    }

    func testAutoModeIdleGlyph() {
        XCTAssertEqual(MirrorUIState.modeGlyph(mode: .auto, path: .none).systemName, "bolt.badge.a")
    }

    // MARK: Repo root discovery

    func testRepoRootFromEnvVariable() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/tmp/nowhere/app",
            env: ["HM_REPO_ROOT": "/repo"],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        XCTAssertEqual(root, "/repo")
    }

    func testRepoRootWalksUpFromExecutable() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/repo/mac/.build/debug/HarmonyMirror",
            env: [:],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        XCTAssertEqual(root, "/repo")
    }

    func testRepoRootNotFound() {
        XCTAssertNil(RepoLocator.findRepoRoot(executablePath: "/a/b/c", env: [:], fileExists: { _ in false }))
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift test`
Expected: FAIL to compile — `cannot find 'MirrorUIState' in scope`.

- [ ] **Step 4: Implement `mac/Sources/HarmonyKit/MirrorUIState.swift`**

```swift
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
```

- [ ] **Step 5: Delete the local `MirrorMode` from `mac/Sources/HarmonyMirror/AppModel.swift`**

Remove these lines (the file already does `import HarmonyKit`, so the new public enum is picked up; `ContentView.swift` also imports HarmonyKit and keeps compiling):

```swift
enum MirrorMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case realtime = "Real-time"
    case screenshot = "Screenshot"
    var id: String { rawValue }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift test`
Expected: all tests PASS. Also run `swift build` — whole package compiles.

- [ ] **Step 7: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Package.swift mac/Sources/HarmonyKit/MirrorUIState.swift mac/Tests mac/Sources/HarmonyMirror/AppModel.swift
git commit -m "feat: add testable control-bar decision logic to HarmonyKit"
```

---

### Task 2: Window aspect lock + hidden title bar

**Files:**
- Create: `mac/Sources/HarmonyMirror/WindowAspectLock.swift`
- Modify: `mac/Sources/HarmonyMirror/AppMain.swift`

- [ ] **Step 1: Create `mac/Sources/HarmonyMirror/WindowAspectLock.swift`**

```swift
import SwiftUI
import AppKit

/// Invisible helper view that (1) applies full-bleed chrome to the hosting
/// window (transparent titlebar, traffic lights floating over content) and
/// (2) locks the window to a fixed content aspect ratio so the mirrored
/// phone screen never letterboxes.
struct WindowAspectLock: NSViewRepresentable {
    /// Width × height of the device screen (or a default phone ratio).
    var aspect: CGSize

    func makeNSView(context: Context) -> AspectLockView { AspectLockView() }

    func updateNSView(_ view: AspectLockView, context: Context) {
        view.apply(aspect: aspect)
    }

    final class AspectLockView: NSView {
        private var appliedAspect: CGSize = .zero
        private var pendingAspect: CGSize = .zero

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.isMovableByWindowBackground = true
            if pendingAspect != .zero {
                appliedAspect = .zero
                apply(aspect: pendingAspect)
            }
        }

        func apply(aspect: CGSize) {
            guard aspect.width > 0, aspect.height > 0 else { return }
            pendingAspect = aspect
            guard let window, appliedAspect != aspect else { return }
            appliedAspect = aspect

            window.contentAspectRatio = aspect
            window.contentMinSize = CGSize(width: 220, height: 220 * aspect.height / aspect.width)

            // Resize in place: keep the current width, fit height to the new
            // ratio, clamped to the screen's visible frame, top edge anchored.
            var frame = window.frame
            let newHeight = frame.width * aspect.height / aspect.width
            let top = frame.maxY
            frame.size.height = newHeight
            if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                if frame.height > screen.height {
                    let scale = screen.height / frame.height
                    frame.size.height = screen.height
                    frame.size.width *= scale
                }
                frame.origin.y = max(top - frame.height, screen.minY)
            } else {
                frame.origin.y = top - frame.height
            }
            window.setFrame(frame, display: true, animate: true)
        }
    }
}
```

(Note: with `.fullSizeContentView` the content rect equals the frame rect, so frame math operates directly on the frame.)

- [ ] **Step 2: Update `mac/Sources/HarmonyMirror/AppMain.swift`**

Replace the `body` so the window uses the hidden-titlebar style and free resizing (the aspect lock constrains it):

```swift
    var body: some Scene {
        WindowGroup("Harmony Mirror") {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
```

(Only the `.windowResizability(.contentSize)` line is removed and `.windowStyle(.hiddenTitleBar)` added; `AppDelegate` stays unchanged.)

- [ ] **Step 3: Build**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift build`
Expected: succeeds (the new view is not referenced yet; that happens in Task 6).

- [ ] **Step 4: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Sources/HarmonyMirror/WindowAspectLock.swift mac/Sources/HarmonyMirror/AppMain.swift
git commit -m "feat: aspect-locked hidden-titlebar window"
```

---

### Task 3: AppModel — polling, toggle, active path, bar visibility, setup checks, installer

Additive rework of `AppModel`; the old `ContentView` keeps compiling because `refreshDevices()` is preserved.

**Files:**
- Modify: `mac/Sources/HarmonyMirror/AppModel.swift`

- [ ] **Step 1: Replace the property block and add new state**

In `AppModel`, replace the existing `@Published` properties block (keep the `bundleName`/`abilityName`/port constants and everything from `sourceGeneration` down unchanged for now) with:

```swift
@MainActor
final class AppModel: ObservableObject {
    @Published var devices: [Device] = []
    @Published var selectedSerial: String?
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
    /// True while the pointer is over the floating bar itself (pins it open).
    var barPinnedByHover = false

    // Setup-guide state
    @Published var hapInstalled: Bool?
    @Published var signingAvailable = false
    @Published var installLog = ""
    @Published var installRunning = false

    /// Repository root containing scripts/install_and_run.sh, if locatable.
    let repoRoot: String? = RepoLocator.findRepoRoot(
        executablePath: Bundle.main.executablePath ?? CommandLine.arguments[0])

    /// Aspect ratio the window should be locked to.
    var windowAspect: CGSize {
        if let s = deviceSize { return CGSize(width: s.width, height: s.height) }
        return CGSize(width: 9, height: 19.5)
    }

    /// Show the "enable real-time" hint while Auto mode has fallen back to
    /// screenshots because the device app is missing.
    var showsRealtimeHint: Bool {
        mode == .auto && activePath == .screenshot && hapInstalled == false
    }
```

- [ ] **Step 2: Add device polling (replacing the refresh button)**

Replace the body of the existing `refreshDevices()` and add the polling machinery (keep the method name `refreshDevices` as a thin wrapper so the old `ContentView` compiles until Task 6):

```swift
    // MARK: - Device discovery (background polling; no manual refresh)

    private var pollTask: Task<Void, Never>?
    private var knownDevices: [String: Device] = [:]

    func startDevicePolling() {
        guard pollTask == nil, hdcAvailable else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollDevicesOnce()
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    /// Re-resolve hdc availability (e.g. after the user installs the toolchain).
    func recheckToolchain() {
        objectWillChange.send()
        if hdcAvailable { startDevicePolling() }
    }

    func refreshDevices() async { await pollDevicesOnce() }

    func pollDevicesOnce() async {
        guard hdcAvailable, let serials = try? await hdc.listTargets() else { return }
        var list: [Device] = []
        for s in serials {
            if let cached = knownDevices[s] {
                list.append(cached)
            } else {
                let d = (try? await hdc.describe(s)) ?? Device(serial: s)
                knownDevices[s] = d
                list.append(d)
            }
        }
        devices = list
        if let sel = selectedSerial, !serials.contains(sel) {
            if connectedSerial == sel {
                disconnect()
                statusText = "Device disconnected"
            }
            selectedSerial = serials.first
        } else if selectedSerial == nil {
            selectedSerial = serials.first
        }
    }
```

Remove the old `refreshDevices()` implementation body (the loop that described every device on every call and set `statusText` to a device count).

- [ ] **Step 3: Add the single start/stop toggle**

Add below the `connect()` methods:

```swift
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
```

- [ ] **Step 4: Track the active video path**

- In `startRealtime(serial:size:allowFallback:)`, right after `let installed = …` add `hapInstalled = installed`.
- In `attachRealtimeSource(serial:size:)`, first line of the method body: `activePath = .realtime`.
- In `startScreenshot(serial:size:)`, first line: `activePath = .screenshot`.
- In `disconnect()`, after `state = .idle` add `activePath = .none`.

- [ ] **Step 5: Add control-bar visibility logic**

```swift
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

    func scheduleBarHide() {
        hideBarTask?.cancel()
        hideBarTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.barAutoHides && !self.barPinnedByHover
                && !self.modePopoverShown && !self.showSetupGuide {
                self.controlBarVisible = false
            }
        }
    }
```

- [ ] **Step 6: Add setup checks and the one-click installer**

```swift
    // MARK: - Setup guide (HAP install fallback)

    func openSetupGuide() {
        showSetupGuide = true
        Task { await refreshSetupChecks() }
    }

    func refreshSetupChecks() async {
        signingAvailable = Self.detectSigningMaterial(repoRoot: repoRoot)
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
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.installLog += text }
        }
        process.terminationHandler = { [weak self] p in
            Task { @MainActor in
                guard let self else { return }
                pipe.fileHandleForReading.readabilityHandler = nil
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
            try process.run()
        } catch {
            installRunning = false
            installLog += "Failed to launch installer: \(error)\n"
        }
    }
```

- [ ] **Step 7: Build**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift build && swift test`
Expected: build succeeds (old ContentView still compiles via the `refreshDevices()` wrapper); tests pass.

- [ ] **Step 8: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Sources/HarmonyMirror/AppModel.swift
git commit -m "feat: device polling, start/stop toggle, bar visibility, HAP setup checks"
```

---

### Task 4: Floating control bar

**Files:**
- Create: `mac/Sources/HarmonyMirror/ControlBar.swift`

- [ ] **Step 1: Create `mac/Sources/HarmonyMirror/ControlBar.swift`**

```swift
import SwiftUI
import HarmonyKit

/// Floating bottom control bar: mode status icon (left), centered device info,
/// single start/stop button + overflow menu (right).
struct ControlBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            modeButton
            Spacer(minLength: 8)
            deviceInfo
            Spacer(minLength: 8)
            primaryButton
            actionsMenu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.08))
        )
        .onHover { hovering in
            model.barPinnedByHover = hovering
            if !hovering { model.scheduleBarHide() }
        }
    }

    // MARK: Mode status icon (click to choose)

    private var modeButton: some View {
        let glyph = MirrorUIState.modeGlyph(mode: model.mode, path: model.activePath)
        return Button { model.modePopoverShown.toggle() } label: {
            HStack(spacing: 2) {
                Image(systemName: glyph.systemName)
                if glyph.isAutoBadged {
                    Text("A").font(.system(size: 8, weight: .bold))
                }
            }
            .foregroundStyle(model.activePath == .realtime ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Connection mode")
        .popover(isPresented: $model.modePopoverShown, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(MirrorMode.allCases) { m in
                    Button {
                        model.modePopoverShown = false
                        guard model.mode != m else { return }
                        model.mode = m
                        if model.activeSource != nil { Task { await model.connect() } }
                    } label: {
                        HStack {
                            Text(m.rawValue)
                            Spacer()
                            if m == model.mode { Image(systemName: "checkmark") }
                        }
                        .contentShape(Rectangle())
                        .frame(minWidth: 140)
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                }
            }
            .padding(8)
        }
    }

    // MARK: Centered device info

    private var deviceInfo: some View {
        VStack(spacing: 1) {
            Text(deviceTitle)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            if model.showsRealtimeHint {
                Button { model.openSetupGuide() } label: {
                    Label("Enable real-time", systemImage: "bolt.fill")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.yellow)
            } else if let sz = model.deviceSize {
                Text("\(sz.width)×\(sz.height)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var deviceTitle: String {
        if let serial = model.selectedSerial,
           let d = model.devices.first(where: { $0.serial == serial }) {
            return d.displayName
        }
        return model.devices.isEmpty ? "No device" : "Select a device"
    }

    // MARK: Single start/stop button

    private var primaryButton: some View {
        let action = MirrorUIState.primaryAction(state: model.state,
                                                 hasDevice: model.selectedSerial != nil,
                                                 isBusy: model.isBusy)
        return Button { model.toggleConnection() } label: {
            Group {
                switch action {
                case .busy:
                    ProgressView().controlSize(.small)
                case .start:
                    Image(systemName: "play.fill")
                case .stop:
                    Image(systemName: "stop.fill")
                }
            }
            .frame(width: 24, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isPrimaryEnabled(action))
        .help(action == .stop ? "Stop mirroring" : "Start mirroring")
    }

    private func isPrimaryEnabled(_ action: PrimaryAction) -> Bool {
        switch action {
        case .start(let enabled): return enabled
        case .stop: return true
        case .busy: return false
        }
    }

    // MARK: Overflow menu

    private var actionsMenu: some View {
        Menu {
            Menu("Switch Device") {
                if model.devices.isEmpty {
                    Text("No devices connected")
                }
                ForEach(model.devices) { d in
                    Button {
                        model.selectedSerial = d.serial
                        Task { await model.connect(d.serial) }
                    } label: {
                        if d.serial == model.selectedSerial {
                            Label(d.displayName, systemImage: "checkmark")
                        } else {
                            Text(d.displayName)
                        }
                    }
                }
            }
            Divider()
            Button("Back") { model.pressHardware(.back) }
                .disabled(model.activeSource == nil)
            Button("Home") { model.pressHardware(.home) }
                .disabled(model.activeSource == nil)
            Button("Power") { model.pressHardware(.power) }
                .disabled(model.activeSource == nil)
            Divider()
            Button("Install Device App…") { model.openSetupGuide() }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Actions")
    }
}
```

- [ ] **Step 2: Build**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift build`
Expected: succeeds.

- [ ] **Step 3: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Sources/HarmonyMirror/ControlBar.swift
git commit -m "feat: floating control bar with mode icon, centered device info, single start/stop"
```

---

### Task 5: HAP setup guide panel

**Files:**
- Create: `mac/Sources/HarmonyMirror/SetupGuideView.swift`

- [ ] **Step 1: Create `mac/Sources/HarmonyMirror/SetupGuideView.swift`**

```swift
import SwiftUI
import AppKit
import HarmonyKit

/// Step-by-step fallback guide shown when real-time mirroring needs the
/// device HAP installed. Offers one-click install when signing material
/// exists, otherwise a copyable tutorial.
struct SetupGuideView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Enable Real-time Mirroring")
                .font(.title3.bold())
            Text("Real-time mode needs a small capture app (HAP) on the phone. Screenshot mode keeps working without it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            stepRow(number: 1, ok: model.hdcAvailable, title: "hdc toolchain",
                    detail: model.hdcAvailable
                        ? model.hdc.config.hdcPath
                        : "Install DevEco Studio or the HarmonyOS Command Line Tools, or point the HDC/HM_CLT environment variable at them.")

            stepRow(number: 2, ok: model.selectedSerial != nil, title: "Device connected",
                    detail: model.selectedSerial
                        ?? "Connect the phone over USB and enable USB debugging. It is detected automatically.")

            hapSection

            Divider()
            HStack {
                Button("Re-check") { Task { await model.refreshSetupChecks() } }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task { await model.refreshSetupChecks() }
    }

    private func stepRow(number: Int, ok: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? AnyShapeStyle(.green) : AnyShapeStyle(.red))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(title)").font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var hapSection: some View {
        stepRow(number: 3, ok: model.hapInstalled == true, title: "Device app installed",
                detail: model.hapInstalled == true
                    ? "\(AppModel.bundleName) is installed."
                    : "The capture app is not installed on this device.")

        if model.hapInstalled == true {
            Text("On the phone: tap “Start Mirroring” and allow screen capture. Then use ⋯ → Home so the Mac mirrors the real screen (capture keeps running in the background).")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            if model.installRunning || !model.installLog.isEmpty {
                installLogView
            }
            if model.signingAvailable && model.repoRoot != nil {
                Button {
                    model.runOneClickInstall()
                } label: {
                    Label(model.installRunning ? "Installing…" : "Install Now",
                          systemImage: "arrow.down.circle.fill")
                }
                .disabled(model.installRunning || model.selectedSerial == nil || !model.hdcAvailable)
                Text("Builds, signs and installs the HAP via scripts/install_and_run.sh, then reconnects.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                tutorial
            }
        }
    }

    private var installLogView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(model.installLog)
                    .font(.system(.caption2, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                Color.clear.frame(height: 1).id("log-end")
            }
            .frame(height: 140)
            .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
            .onChange(of: model.installLog) { _ in
                proxy.scrollTo("log-end", anchor: .bottom)
            }
        }
    }

    private var tutorial: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No signing material found — one-time setup:")
                .font(.caption.weight(.medium))
            Text("HarmonyOS NEXT only installs HAPs signed with your own AppGallery Connect profile. Either open device/ in DevEco Studio once and enable automatic signing, or create signing/signing.env from scripts/signing.env.template. Then run:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("bash scripts/install_and_run.sh")
                .font(.system(.caption, design: .monospaced))
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                .textSelection(.enabled)
            if let root = model.repoRoot {
                Button("Open Signing Guide (docs/SIGNING.md)") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "\(root)/docs/SIGNING.md"))
                }
                .font(.caption)
            }
            Text("Screenshot mode keeps working in the meantime.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
```

(Note: `AppModel.bundleName` is referenced from the view; it is already `static let` — if it is `private`, make it internal.)

- [ ] **Step 2: Build**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift build`
Expected: succeeds.

- [ ] **Step 3: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Sources/HarmonyMirror/SetupGuideView.swift
git commit -m "feat: HAP setup guide with one-click install and tutorial fallback"
```

---

### Task 6: Full-bleed ContentView rewrite + mouse tracking

**Files:**
- Modify: `mac/Sources/HarmonyMirror/ContentView.swift` (full rewrite)
- Modify: `mac/Sources/HarmonyMirror/MirrorSurfaceView.swift` (add mouse-moved tracking to `MirrorNSView`)

- [ ] **Step 1: Replace `mac/Sources/HarmonyMirror/ContentView.swift` entirely**

```swift
import SwiftUI
import HarmonyKit

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        ZStack {
            Color.black
            if model.activeSource != nil {
                MirrorSurfaceView(model: model)
            } else {
                PlaceholderView(model: model)
            }

            if case .reconnecting(let reason) = model.state {
                statusOverlay("Reconnecting… \(reason)")
            } else if case .connecting = model.state {
                statusOverlay("Connecting…\nIf asked on the phone, tap “Start Mirroring” and allow capture.")
            }

            VStack {
                Spacer()
                if model.controlBarVisible {
                    ControlBar(model: model)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }

            WindowAspectLock(aspect: model.windowAspect)
                .frame(width: 0, height: 0)
        }
        .animation(.easeInOut(duration: 0.18), value: model.controlBarVisible)
        .ignoresSafeArea()
        .sheet(isPresented: $model.showSetupGuide) {
            SetupGuideView(model: model)
        }
        .task {
            model.startDevicePolling()
            await model.pollDevicesOnce()
            if model.selectedSerial != nil { await model.connect() }
        }
    }

    private func statusOverlay(_ text: String) -> some View {
        VStack(spacing: 8) {
            ProgressView()
            Text(text)
                .font(.caption)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Shown in the mirror area when nothing is streaming. Covers the fallback
/// matrix: no hdc → install guidance; no device → connect guidance; device
/// ready → big play button.
private struct PlaceholderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            if !model.hdcAvailable {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("hdc toolchain not found")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Install DevEco Studio or the HarmonyOS Command Line Tools,\nor point the HDC / HM_CLT environment variable at them.\nLooked for: \(model.hdc.config.hdcPath)")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button("Check Again") { model.recheckToolchain() }
            } else if model.devices.isEmpty {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("Connect a device")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Plug in a HarmonyOS device over USB and enable USB debugging.\nIt will appear here automatically.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                ProgressView()
                    .controlSize(.small)
                    .padding(.top, 4)
            } else {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Button { model.toggleConnection() } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 44))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .disabled(model.isBusy)
                .help("Start mirroring")
                Text(model.statusText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }
}
```

- [ ] **Step 2: Add mouse-moved tracking to `MirrorNSView`**

In `mac/Sources/HarmonyMirror/MirrorSurfaceView.swift`, inside `MirrorNSView`, add:

```swift
    // MARK: - Hover tracking (drives floating-bar auto show/hide)

    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // View is flipped (top-left origin): the bottom edge is at y == bounds.height.
        model?.noteMouseActivity(nearBottom: p.y > bounds.height - 120)
    }
```

- [ ] **Step 3: Build and test**

Run: `cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac && swift build && swift test`
Expected: build succeeds, tests pass.

- [ ] **Step 4: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add mac/Sources/HarmonyMirror/ContentView.swift mac/Sources/HarmonyMirror/MirrorSurfaceView.swift
git commit -m "feat: full-bleed mirror view with auto-hiding control bar and fallback placeholders"
```

---

### Task 7: Cleanup + verification

**Files:**
- Modify: `mac/Sources/HarmonyMirror/AppModel.swift` (remove the now-unused `refreshDevices()` wrapper)
- Modify: `README.md` (Quick start UI references: refresh button no longer exists; mention the in-app install guide)

- [ ] **Step 1: Remove the `refreshDevices()` wrapper from AppModel**

Delete:

```swift
    func refreshDevices() async { await pollDevicesOnce() }
```

(`pollDevicesOnce()` stays; it is called by `ContentView.task` and the poll loop.)

- [ ] **Step 2: Update README**

In `README.md` Quick start: replace the sentence telling users to pick the device in the toolbar with a note that devices are detected automatically, the single ▶ button starts mirroring, and the ⋯ menu → "Install Device App…" opens the in-app guide for real-time mode.

- [ ] **Step 3: Build, test, launch**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy/mac
swift build && swift test
bash ../scripts/run_mac.sh
```

Expected: clean build, all tests pass, app launches.

- [ ] **Step 4: Manual verification checklist** (with a device if available; without one, verify items 1–4)

1. Window has no title bar strip; traffic lights float over the black mirror area.
2. Resizing the window preserves the aspect ratio (no letterbox bars ever appear).
3. With no device: placeholder shows "Connect a device" guidance; control bar shows "No device", ▶ disabled, no refresh button anywhere.
4. ⋯ menu → "Install Device App…" opens the guide; steps 1–2 show live check results; with no signing material the tutorial + copyable command shows.
5. Plug in a device: it appears within ~3 s without any user action; ▶ enables.
6. Press ▶: connecting overlay appears; button flips to ⏹ (only one of ▶/⏹ ever visible).
7. While streaming, the bar fades out after ~2 s; moving the mouse to the bottom edge fades it back in; hovering the bar keeps it visible.
8. Mode icon: Auto+screenshot shows camera glyph with "A" badge; clicking it opens the mode chooser; picking Real-time reconnects in that mode.
9. Without the HAP, Auto falls back to screenshots and the yellow "Enable real-time" hint appears mid-bar; clicking it opens the guide; "Install Now" (when signing exists) streams the script log and reconnects on success.
10. Unplug the device while streaming: mirroring stops cleanly, placeholder returns with "Device disconnected".

- [ ] **Step 5: Commit**

```bash
cd /Users/yoqu/Documents/code/self/harmony-scrcpy
git add -A
git commit -m "chore: cleanup and docs for minimal redesign"
```
