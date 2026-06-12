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
                    .disabled(model.installRunning)
                if model.installRunning {
                    Button("Cancel Install") { model.cancelInstall() }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            if model.installRunning {
                Text("The install continues if you close this window.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task { await model.refreshSetupChecks() }
        .onChange(of: model.selectedSerial) { _, _ in
            // Row 2 updates live via polling; keep row 3 (HAP check) in step.
            Task { await model.refreshSetupChecks() }
        }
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
                detail: hapDetail)

        if model.hapInstalled == true {
            Text("On the phone: tap \u{201C}Start Mirroring\u{201D} and allow screen capture. Then use \u{22EF} \u{2192} Home so the Mac mirrors the real screen (capture keeps running in the background).")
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
                    Label(model.installRunning ? "Installing\u{2026}" : "Install Now",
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

    private var hapDetail: String {
        guard let installed = model.hapInstalled else {
            return "Not checked yet \u{2014} connect a device first."
        }
        return installed
            ? "\(AppModel.bundleName) is installed."
            : "The capture app is not installed on this device."
    }

    private var installLogView: some View {
        ScrollView {
            Text(model.installLog)
                .font(.system(.caption2, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .frame(height: 140)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        // Pins to the newest output while allowing the user to scroll back up.
        .defaultScrollAnchor(.bottom)
    }

    private var tutorial: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No signing material found \u{2014} one-time setup:")
                .font(.caption.weight(.medium))
            Text("HarmonyOS NEXT only installs HAPs signed with your own AppGallery Connect profile. Either open device/ in DevEco Studio once and enable automatic signing, or create signing/signing.env from scripts/signing.env.template. Then run:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("bash scripts/install_and_run.sh")
                .font(.system(.caption, design: .monospaced))
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .textSelection(.enabled)
            if let root = model.repoRoot,
               FileManager.default.fileExists(atPath: "\(root)/docs/SIGNING.md") {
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
