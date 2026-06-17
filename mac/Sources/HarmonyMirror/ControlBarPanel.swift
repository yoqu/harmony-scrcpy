import SwiftUI
import AppKit

/// Shared geometry for the floating control-bar panel, also used by
/// WindowAspectLock to reserve room below the window so the bar never covers
/// the chassis navigation buttons.
enum ControlBarMetrics {
    static let height: CGFloat = 60
    /// Visual gap between the chassis bottom edge and the floating capsule.
    static let gap: CGFloat = 8
    static var total: CGFloat { height + gap }
}

/// Hosts the control bar in a borderless child window attached directly BELOW
/// the main window's bottom edge, so it never covers the mirrored phone screen.
/// Visibility follows `model.controlBarVisible` (always shown while not
/// streaming; while streaming it appears when the pointer reaches the window's
/// bottom edge and fades out after inactivity).
struct ControlBarAttachment: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeNSView(context: Context) -> AttachmentView { AttachmentView(model: model) }

    func updateNSView(_ view: AttachmentView, context: Context) {
        // Called whenever the observed model publishes; keep the panel in sync.
        view.sync()
    }

    final class AttachmentView: NSView {

        private let model: AppModel
        private var panel: NSPanel?
        private var resizeObserver: NSObjectProtocol?
        private var shownState: Bool?

        init(model: AppModel) {
            self.model = model
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("unused") }

        deinit {
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            setupPanelIfNeeded()
            sync()
        }

        private func setupPanelIfNeeded() {
            guard panel == nil, let window else { return }
            let p = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.becomesKeyOnlyIfNeeded = true
            p.alphaValue = 0
            // The pill floats over/near the black chassis — always dark.
            p.contentView = NSHostingView(rootView: ControlBar(model: model).colorScheme(.dark))
            // Child windows track the parent's moves automatically; only
            // resizes change our width, handled below.
            window.addChildWindow(p, ordered: .above)
            panel = p
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reposition() }
            }
            reposition()
        }

        private func reposition() {
            guard let window, let panel else { return }
            var y = window.frame.minY - ControlBarMetrics.total
            if let screen = window.screen?.visibleFrame {
                y = max(y, screen.minY) // keep the bar reachable near the Dock
            }
            panel.setFrame(NSRect(x: window.frame.minX,
                                  y: y,
                                  width: window.frame.width,
                                  height: ControlBarMetrics.height),
                           display: true)
        }

        func sync() {
            guard let panel else { return }
            let visible = model.controlBarVisible
            guard visible != shownState else { return }
            shownState = visible
            if visible {
                reposition()
                panel.orderFront(nil)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    panel.animator().alphaValue = 1
                }
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    panel.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    guard let self, self.shownState == false else { return }
                    self.panel?.orderOut(nil)
                })
            }
        }
    }
}
