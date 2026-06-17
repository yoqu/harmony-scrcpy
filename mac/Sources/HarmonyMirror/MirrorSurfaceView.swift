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
        // A tap moves focus on the phone — abandon any in-progress composition.
        if !markedText.isEmpty {
            inputContext?.discardMarkedText()
            markedText = ""
        }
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

    // MARK: - Keyboard (IME-aware)

    /// In-progress input-method composition (e.g. pinyin). Mirrored to the
    /// model so the UI can show it — the phone can't render Mac-side marked text.
    private var markedText = "" {
        didSet { if oldValue != markedText { model?.composingText = markedText } }
    }

    override func keyDown(with event: NSEvent) {
        // Give the macOS input method (Pinyin, Kana, …) first shot so it can
        // compose. Committed text then arrives via insertText(_:replacementRange:)
        // and editing keys via doCommand(by:).
        if inputContext?.handleEvent(event) == true { return }
        model?.handleKey(keyCode: Int(event.keyCode), characters: event.characters ?? "")
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v":
                model?.pasteFromMac()
                return true
            case "k":
                model?.hidePhoneKeyboard()
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func resignFirstResponder() -> Bool {
        inputContext?.discardMarkedText()
        markedText = ""
        return super.resignFirstResponder()
    }
}

// MARK: - NSTextInputClient

/// The mirror has no local text storage — the "document" lives on the phone.
/// This conformance exists purely so macOS input methods can compose; committed
/// strings are forwarded to the device and marked text is shown as an overlay.
extension MirrorNSView: NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        markedText = ""
        let text = (string as? NSAttributedString)?.string ?? (string as? String ?? "")
        model?.commitText(text)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String ?? "")
    }

    func unmarkText() { markedText = "" }

    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }

    func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0)
                           : NSRange(location: 0, length: (markedText as NSString).length)
    }

    func hasMarkedText() -> Bool { !markedText.isEmpty }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    /// Anchors the IME candidate window: bottom-center of the mirror, where the
    /// composing-text overlay is drawn.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        let local = NSRect(x: bounds.midX - 80, y: bounds.maxY - 70, width: 160, height: 24)
        return window.convertToScreen(convert(local, to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    override func doCommand(by selector: Selector) {
        model?.handleCommand(selector: NSStringFromSelector(selector))
    }
}
