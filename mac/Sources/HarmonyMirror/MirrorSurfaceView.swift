import SwiftUI
import AppKit
import AVFoundation
import HarmonyKit

/// SwiftUI wrapper around the AppKit mirror surface.
struct MirrorSurfaceView: NSViewRepresentable {
    @ObservedObject var model: AppModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> MirrorNSView {
        let view = MirrorNSView()
        view.model = model
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: MirrorNSView, context: Context) {
        nsView.model = model
        context.coordinator.resubscribeIfNeeded(generation: model.sourceGeneration, source: model.activeSource, view: nsView)
    }

    @MainActor
    final class Coordinator {
        let model: AppModel
        private var renderTask: Task<Void, Never>?
        private var subscribedGeneration = -1
        private weak var view: MirrorNSView?

        init(model: AppModel) { self.model = model }

        func attach(to view: MirrorNSView) {
            self.view = view
            resubscribeIfNeeded(generation: model.sourceGeneration, source: model.activeSource, view: view)
        }

        func resubscribeIfNeeded(generation: Int, source: VideoSource?, view: MirrorNSView) {
            guard generation != subscribedGeneration else { return }
            subscribedGeneration = generation
            renderTask?.cancel()
            guard let source else { return }
            renderTask = Task { [weak view] in
                for await frame in source.frames {
                    guard let view else { break }
                    await MainActor.run { view.render(frame) }
                }
            }
        }

        deinit { renderTask?.cancel() }
    }
}

/// The AppKit view that renders frames and captures pointer/keyboard input.
final class MirrorNSView: NSView {
    weak var model: AppModel?

    private let imageLayer = CALayer()
    private let videoLayer = AVSampleBufferDisplayLayer()

    private var mouseDownPoint: CGPoint?
    private var mouseDownTime: TimeInterval = 0
    private var didDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.frame = bounds
        videoLayer.videoGravity = .resizeAspect
        videoLayer.frame = bounds
        videoLayer.isHidden = true
        layer?.addSublayer(imageLayer)
        layer?.addSublayer(videoLayer)
    }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
        videoLayer.frame = bounds
    }

    override var isFlipped: Bool { true } // top-left origin to match CoordinateMapper

    // MARK: - Rendering

    func render(_ frame: DisplayFrame) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch frame {
        case .image(let cg):
            videoLayer.isHidden = true
            imageLayer.isHidden = false
            imageLayer.contents = cg
        case .pixelBuffer(let pb):
            imageLayer.isHidden = true
            videoLayer.isHidden = false
            if let sample = Self.sampleBuffer(from: pb) {
                enqueue(sample)
            }
        case .sampleBuffer(let sample):
            imageLayer.isHidden = true
            videoLayer.isHidden = false
            enqueue(sample)
        }
        CATransaction.commit()
    }

    private func enqueue(_ sample: CMSampleBuffer) {
        if videoLayer.status == .failed {
            videoLayer.flush()
        }
        if videoLayer.isReadyForMoreMediaData {
            videoLayer.enqueue(sample)
        }
    }

    private static func sampleBuffer(from pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDesc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                           imageBuffer: pixelBuffer,
                                                           formatDescriptionOut: &formatDesc) == noErr,
              let formatDesc else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: .invalid,
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
                                                 imageBuffer: pixelBuffer,
                                                 formatDescription: formatDesc,
                                                 sampleTiming: &timing,
                                                 sampleBufferOut: &sample)
        if let sample {
            // Display immediately.
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
               CFArrayGetCount(attachments) > 0 {
                let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
                CFDictionarySetValue(dict,
                                     Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }

    // MARK: - Focus / keyboard

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Drags on the mirror are phone swipes — never window moves.
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        mouseDownPoint = p
        mouseDownTime = event.timestamp
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        if hypot(p.x - start.x, p.y - start.y) > 6 { didDrag = true }
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let end = convert(event.locationInWindow, from: nil)
        let size = bounds.size
        let held = event.timestamp - mouseDownTime
        if didDrag {
            model?.swipe(from: start, to: end, in: size, isDrag: held > 0.4, duration: held)
        } else if held > 0.5 {
            model?.longPress(at: end, in: size)
        } else {
            model?.tap(at: end, in: size)
        }
        mouseDownPoint = nil
        didDrag = false
    }

    override func rightMouseDown(with event: NSEvent) {
        model?.pressHardware(.back)
    }

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        model?.scroll(at: p, in: bounds.size, deltaY: event.scrollingDeltaY)
    }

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
        // Narrow zone: the bar lives below the window, so only summon it when
        // the pointer actually reaches the window's bottom edge.
        model?.noteMouseActivity(nearBottom: p.y > bounds.height - 40)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        model?.handleKey(keyCode: Int(event.keyCode), characters: event.characters ?? "")
    }
}
