import SwiftUI
import HarmonyKit

/// Floating iOS-style capsule hosted in a panel below the phone chassis: mode
/// status icon (left), device info, round start/stop button + overflow menu.
struct ControlBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            modeButton
            deviceInfo
            primaryButton
            actionsMenu
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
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
                    Text("A").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
                }
            }
            .foregroundStyle(model.activePath == .realtime ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .frame(width: 28, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Connection mode")
        .accessibilityLabel("Connection mode")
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
                    .disabled(model.isBusy)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                }
            }
            .padding(8)
        }
        .onChange(of: model.modePopoverShown) { _, shown in
            // Covers outside-click dismissal, which bypasses the button actions.
            if !shown { model.scheduleBarHide() }
        }
    }

    // MARK: Centered device info

    private var deviceInfo: some View {
        VStack(spacing: 1) {
            Text(deviceTitle)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 170)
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
            ZStack {
                Circle().fill(primaryColor(for: action))
                switch action {
                case .busy:
                    ProgressView().controlSize(.mini)
                case .start:
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                case .stop:
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!action.isEnabled)
        .help(action == .stop ? "Stop mirroring" : "Start mirroring")
        .accessibilityLabel(action == .stop ? "Stop mirroring" : "Start mirroring")
    }

    private func primaryColor(for action: PrimaryAction) -> Color {
        switch action {
        case .start(let enabled): return enabled ? .green : Color(white: 0.45)
        case .stop: return .red
        case .busy: return Color(white: 0.45)
        }
    }

    // MARK: Overflow menu

    private var actionsMenu: some View {
        // Known limitation: NSMenu tracking blocks the main queue, so the 2s
        // auto-hide task cannot fire while this menu is open; no pin flag needed.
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
                    .disabled(model.isBusy)
                }
            }
            Divider()
            Button("Hide Phone Keyboard") { model.hidePhoneKeyboard() }
                .keyboardShortcut("k")
                .disabled(model.activeSource == nil)
            Toggle("Auto-Hide Phone Keyboard", isOn: $model.autoHideKeyboard)
            Divider()
            Button("Install Device App…") { model.openSetupGuide() }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Actions")
        .accessibilityLabel("More actions")
    }
}
