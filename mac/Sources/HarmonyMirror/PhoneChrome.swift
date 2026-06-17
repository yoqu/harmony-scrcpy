import SwiftUI
import AppKit
import HarmonyKit

/// Geometry constants for the iPhone-style chassis drawn around the mirrored
/// screen. All linear metrics are FRACTIONS of the window content width so the
/// chassis scales with the window and the content aspect stays constant
/// (`contentAspect` feeds WindowAspectLock).
enum PhoneChrome {
    /// Side buttons peek this far past the chassis edge.
    static let protrusion: CGFloat = 0.010
    /// Titanium frame ring thickness.
    static let frameThickness: CGFloat = 0.020
    /// Black bezel between frame and screen.
    static let bezel: CGFloat = 0.024
    /// Bottom bezel area hosting the ◁ ○ ▢ navigation buttons.
    static let chin: CGFloat = 0.095
    /// Outer chassis corner radius.
    static let outerRadius: CGFloat = 0.145

    static let islandWidth: CGFloat = 0.27
    static let islandHeight: CGFloat = 0.058
    static let islandTopGap: CGFloat = 0.010

    static var sideInset: CGFloat { protrusion + frameThickness + bezel }
    static var topInset: CGFloat { frameThickness + bezel }
    static var bottomInset: CGFloat { frameThickness + chin }
    static var screenRadius: CGFloat { outerRadius - frameThickness - bezel + 0.012 }

    /// Window content aspect (chassis included) for a device screen size.
    static func contentAspect(forScreen screen: CGSize) -> CGSize {
        guard screen.width > 0, screen.height > 0 else {
            return CGSize(width: 1000, height: 2090)
        }
        let screenWidth = 1 - 2 * sideInset
        let h = topInset + screenWidth * screen.height / screen.width + bottomInset
        return CGSize(width: 1000, height: 1000 * h)
    }
}

/// Draws the iPhone-style chassis — titanium frame, black bezel, Dynamic
/// Island, clickable side buttons (volume/power) — around the mirror screen,
/// with a ◁ ○ ▢ navigation strip in the bottom chin.
struct PhoneChassisView<Screen: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder var screen: () -> Screen

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let p = PhoneChrome.protrusion * w
            let f = PhoneChrome.frameThickness * w
            let outerR = PhoneChrome.outerRadius * w
            let sideInset = PhoneChrome.sideInset * w
            let topInset = PhoneChrome.topInset * w
            let chinH = PhoneChrome.chin * w
            let screenW = w - 2 * sideInset
            let screenH = h - topInset - (f + chinH)

            ZStack(alignment: .topLeading) {
                sideButtons(w: w)

                // Titanium frame ring.
                RoundedRectangle(cornerRadius: outerR, style: .continuous)
                    .fill(Self.frameGradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: outerR, style: .continuous)
                            .strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
                    )
                    .frame(width: w - 2 * p, height: h)
                    .offset(x: p)
                    .allowsHitTesting(false)

                // Black bezel.
                RoundedRectangle(cornerRadius: outerR - f, style: .continuous)
                    .fill(.black)
                    .frame(width: w - 2 * (p + f), height: h - 2 * f)
                    .offset(x: p + f, y: f)
                    .allowsHitTesting(false)

                // Mirrored screen.
                screen()
                    .frame(width: screenW, height: screenH)
                    .clipShape(RoundedRectangle(cornerRadius: PhoneChrome.screenRadius * w,
                                                style: .continuous))
                    .offset(x: sideInset, y: topInset)

                dynamicIsland(w: w)

                navStrip(w: w, h: h, screenW: screenW, chinH: chinH, frame: f)
            }
        }
    }

    // MARK: Materials

    private static var frameGradient: LinearGradient {
        LinearGradient(colors: [Color(white: 0.68), Color(white: 0.42),
                                Color(white: 0.60), Color(white: 0.34)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static var buttonGradient: LinearGradient {
        LinearGradient(colors: [Color(white: 0.55), Color(white: 0.30)],
                       startPoint: .leading, endPoint: .trailing)
    }

    // MARK: Dynamic Island

    private func dynamicIsland(w: CGFloat) -> some View {
        let islandW = PhoneChrome.islandWidth * w
        let islandH = PhoneChrome.islandHeight * w
        return Capsule(style: .continuous)
            .fill(.black)
            .overlay(alignment: .trailing) {
                // Camera lens glint.
                Circle()
                    .fill(Color(red: 0.10, green: 0.12, blue: 0.20))
                    .frame(width: islandH * 0.45, height: islandH * 0.45)
                    .padding(.trailing, islandH * 0.28)
            }
            .frame(width: islandW, height: islandH)
            .offset(x: (w - islandW) / 2,
                    y: PhoneChrome.topInset * w + PhoneChrome.islandTopGap * w)
            .allowsHitTesting(false)
    }

    // MARK: Side buttons (volume / power, clickable; action button decorative)

    @ViewBuilder
    private func sideButtons(w: CGFloat) -> some View {
        let btnW = 0.020 * w

        // Action button (decorative).
        RoundedRectangle(cornerRadius: 2.5)
            .fill(Self.buttonGradient)
            .frame(width: btnW, height: 0.060 * w)
            .offset(x: 0, y: 0.40 * w)

        sideButton(key: .volumeUp, help: "Volume up",
                   size: CGSize(width: btnW, height: 0.13 * w),
                   at: CGPoint(x: 0, y: 0.55 * w))
        sideButton(key: .volumeDown, help: "Volume down",
                   size: CGSize(width: btnW, height: 0.13 * w),
                   at: CGPoint(x: 0, y: 0.71 * w))
        sideButton(key: .power, help: "Power",
                   size: CGSize(width: btnW, height: 0.20 * w),
                   at: CGPoint(x: w - btnW, y: 0.58 * w))
    }

    private func sideButton(key: NamedKey, help: String, size: CGSize, at origin: CGPoint) -> some View {
        Button { model.pressHardware(key) } label: {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Self.buttonGradient)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: origin.x, y: origin.y)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: ◁ ○ ▢ navigation strip

    private func navStrip(w: CGFloat, h: CGFloat, screenW: CGFloat, chinH: CGFloat, frame f: CGFloat) -> some View {
        let stripW = screenW * 0.70
        return HStack(spacing: 0) {
            navButton("chevron.backward", help: "Back", key: .back, w: w)
            navButton("circle", help: "Home", key: .home, w: w)
            navButton("square", help: "Menu (recent apps)", key: .menu, w: w)
        }
        .frame(width: stripW, height: chinH)
        .offset(x: PhoneChrome.sideInset * w + (screenW - stripW) / 2,
                y: h - f - chinH)
    }

    private func navButton(_ systemName: String, help: String, key: NamedKey, w: CGFloat) -> some View {
        let enabled = model.activeSource != nil
        return Button { model.pressHardware(key) } label: {
            Image(systemName: systemName)
                .font(.system(size: 0.036 * w, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? 0.85 : 0.25))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Configures the hosting window for the phone look: transparent background,
/// hidden title bar, draggable from the chassis, traffic lights fading in on
/// hover (driven by `model.windowHovered`).
struct WindowChromeConfigurator: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeNSView(context: Context) -> ConfiguratorView { ConfiguratorView() }

    func updateNSView(_ view: ConfiguratorView, context: Context) {
        view.setTrafficLights(visible: model.windowHovered)
    }

    final class ConfiguratorView: NSView {
        private var configured = false
        private var lightsVisible: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !configured, let window else { return }
            configured = true
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isMovableByWindowBackground = true
            setTrafficLights(visible: false, animated: false)
        }

        func setTrafficLights(visible: Bool, animated: Bool = true) {
            guard let window, lightsVisible != visible else { return }
            lightsVisible = visible
            let buttons: [NSButton] = [.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.15
                    buttons.forEach { $0.animator().alphaValue = visible ? 1 : 0 }
                }
            } else {
                buttons.forEach { $0.alphaValue = visible ? 1 : 0 }
            }
        }
    }
}
