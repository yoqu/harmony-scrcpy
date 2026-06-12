import SwiftUI
import HarmonyKit

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            ZStack {
                Color.black
                if model.activeSource != nil {
                    MirrorSurfaceView(model: model)
                } else {
                    placeholder
                }
                if case .reconnecting(let reason) = model.state {
                    overlay("Reconnecting… \(reason)")
                } else if case .connecting = model.state {
                    overlay("Connecting…")
                }
            }
            Divider()
            statusBar
        }
        .frame(minWidth: 380, minHeight: 640)
        .task {
            await model.refreshDevices()
            if model.selectedSerial != nil { await model.connect() }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: Binding(
                get: { model.selectedSerial ?? "" },
                set: { model.selectedSerial = $0.isEmpty ? nil : $0 }
            )) {
                if model.devices.isEmpty { Text("No devices").tag("") }
                ForEach(model.devices) { d in
                    Text(d.displayName).tag(d.serial)
                }
            }
            .frame(width: 220)
            .labelsHidden()

            Button { Task { await model.refreshDevices() } } label: {
                Image(systemName: "arrow.clockwise")
            }.help("Refresh devices")

            Button { Task { await model.connect() } } label: {
                Image(systemName: "play.fill")
            }.help("Connect / restart mirror")
            .disabled(model.selectedSerial == nil || model.isBusy)

            Button { model.disconnect() } label: {
                Image(systemName: "stop.fill")
            }.help("Disconnect")
            .disabled(model.activeSource == nil)

            Picker("", selection: $model.mode) {
                ForEach(MirrorMode.allCases) { m in Text(m.rawValue).tag(m) }
            }
            .frame(width: 130)
            .labelsHidden()
            .help("Video mode: Auto tries real-time then falls back to screenshots")

            Spacer()

            Group {
                Button { model.pressHardware(.back) } label: { Image(systemName: "chevron.backward") }
                    .help("Back")
                Button { model.pressHardware(.home) } label: { Image(systemName: "house") }
                    .help("Home")
                Button { model.pressHardware(.power) } label: { Image(systemName: "power") }
                    .help("Power")
            }
            .disabled(model.activeSource == nil)
        }
        .padding(8)
        .buttonStyle(.bordered)
    }

    private var statusBar: some View {
        HStack {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(model.statusText)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if let sz = model.deviceSize {
                Text("\(sz.width)×\(sz.height)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private var statusColor: Color {
        switch model.state {
        case .streaming: return .green
        case .connecting, .reconnecting: return .yellow
        case .idle, .stopped: return .gray
        }
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text(model.hdcAvailable ? "Select a device and press play" : "hdc toolchain not found")
                .foregroundStyle(.secondary)
        }
    }

    private func overlay(_ text: String) -> some View {
        VStack {
            ProgressView()
            Text(text).font(.caption).foregroundStyle(.white)
        }
        .padding(16)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}
