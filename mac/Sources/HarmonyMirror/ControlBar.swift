import SwiftUI
import HarmonyKit

/// Bottom control bar, hosted in a panel attached below the window: mode
/// status icon (left), centered device info, single start/stop button +
/// overflow menu (right).
struct ControlBar: View {
    @ObservedObject var model: AppModel

    private static let bottomCorners = UnevenRoundedRectangle(
        topLeadingRadius: 0, bottomLeadingRadius: 12,
        bottomTrailingRadius: 12, topTrailingRadius: 0,
        style: .continuous)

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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: Self.bottomCorners)
        .overlay(Self.bottomCorners.strokeBorder(.primary.opacity(0.08)))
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
        .disabled(!action.isEnabled)
        .help(action == .stop ? "Stop mirroring" : "Start mirroring")
        .accessibilityLabel(action == .stop ? "Stop mirroring" : "Start mirroring")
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
        .accessibilityLabel("More actions")
    }
}
