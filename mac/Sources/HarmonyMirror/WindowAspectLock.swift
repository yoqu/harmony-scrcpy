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

            // Defer the resize out of the SwiftUI update pass: setFrame triggers
            // hosting-view layout, which must not re-enter the render transaction.
            DispatchQueue.main.async { [weak window] in
                guard let window, window.frame.width > 0 else { return }
                // Resize in place: keep the current width, fit height to the new
                // ratio, clamped to the screen's visible frame, top edge anchored.
                var frame = window.frame
                frame.size.height = frame.width * aspect.height / aspect.width
                var top = frame.maxY
                if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                    top = min(top, screen.maxY)
                    if frame.height > screen.height {
                        let scale = screen.height / frame.height
                        frame.size.height = screen.height
                        frame.size.width *= scale
                    }
                    frame.origin.y = max(top - frame.height, screen.minY)
                } else {
                    frame.origin.y = top - frame.height
                }
                window.setFrame(frame, display: true, animate: window.isVisible)
            }
        }
    }
}
