import SwiftUI
import AppKit

/// Invisible helper view that locks the hosting window's CONTENT area to a
/// fixed aspect ratio so the mirrored phone screen never letterboxes.
///
/// The window keeps its standard macOS chrome (title bar, borders): moving and
/// resizing stay native, so drags inside the mirror surface are never
/// mistaken for window drags.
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
            guard window != nil else { return }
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

            // contentAspectRatio constrains the CONTENT rect, so the mirror
            // area keeps the phone ratio while the title bar adds its own
            // height on top — no letterboxing either way.
            window.contentAspectRatio = aspect
            window.contentMinSize = CGSize(width: 220, height: 220 * aspect.height / aspect.width)

            // Defer the resize out of the SwiftUI update pass: setFrame triggers
            // hosting-view layout, which must not re-enter the render transaction.
            DispatchQueue.main.async { [weak window] in
                guard let window else { return }
                // Resize in place: keep the current content width, fit the
                // content height to the new ratio, clamped to the screen's
                // visible frame, top edge anchored.
                var content = window.contentRect(forFrameRect: window.frame)
                guard content.width > 0 else { return }
                let chromeHeight = window.frame.height - content.height
                // Reserve room below the window for the floating control bar
                // so it never has to overlap the chassis nav buttons.
                let reserved = ControlBarMetrics.total
                content.size.height = content.width * aspect.height / aspect.width
                var top = window.frame.maxY
                if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                    top = min(top, screen.maxY)
                    let maxContentHeight = screen.height - chromeHeight - reserved
                    if content.height > maxContentHeight {
                        content.size.height = maxContentHeight
                        content.size.width = maxContentHeight * aspect.width / aspect.height
                    }
                }
                var frame = window.frameRect(forContentRect: content)
                frame.origin.y = top - frame.height
                if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
                    frame.origin.y = max(frame.origin.y, screen.minY + reserved)
                }
                window.setFrame(frame, display: true, animate: window.isVisible)
            }
        }
    }
}
