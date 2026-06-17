import SwiftUI
import HarmonyKit

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        ZStack {
            PhoneChassisView(model: model) {
                ZStack {
                    Color.black
                    if model.activeSource != nil {
                        MirrorSurfaceView(model: model)
                    } else {
                        PlaceholderView(model: model)
                    }

                    if !model.composingText.isEmpty {
                        composingOverlay(model.composingText)
                    }

                    if case .reconnecting(let reason) = model.state {
                        statusOverlay("Reconnecting\u{2026} \(reason)")
                    } else if case .connecting = model.state {
                        statusOverlay(model.activePath == .realtime
                            ? "Connecting\u{2026}\nIf asked on the phone, tap \u{201C}Start Mirroring\u{201D} and allow capture."
                            : "Connecting\u{2026}")
                    }
                }
            }
            // The chassis is a dark object regardless of system appearance;
            // secondary text/materials inside the screen must resolve dark.
            .colorScheme(.dark)

            WindowAspectLock(aspect: model.windowAspect)
                .frame(width: 0, height: 0)
            ControlBarAttachment(model: model)
                .frame(width: 0, height: 0)
            WindowChromeConfigurator(model: model)
                .frame(width: 0, height: 0)
        }
        .onHover { model.windowHovered = $0 }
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

    /// In-progress IME composition (pinyin etc.) — the phone can't show
    /// Mac-side marked text, so surface it here above the bottom edge.
    private func composingOverlay(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.75), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
                .padding(.bottom, 56)
        }
        .allowsHitTesting(false)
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
                .accessibilityLabel("Start mirroring")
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
