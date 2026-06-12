import Foundation
import CoreGraphics
import ImageIO
import CoreVideo
import CoreMedia

/// A frame ready for display, from either the screenshot or real-time path.
public enum DisplayFrame: @unchecked Sendable {
    case image(CGImage)
    case pixelBuffer(CVPixelBuffer)
    case sampleBuffer(CMSampleBuffer)

    public var pixelSize: CGSize {
        switch self {
        case .image(let img):
            return CGSize(width: img.width, height: img.height)
        case .pixelBuffer(let pb):
            return CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        case .sampleBuffer(let sb):
            if let fmt = CMSampleBufferGetFormatDescription(sb) {
                let d = CMVideoFormatDescriptionGetDimensions(fmt)
                return CGSize(width: Int(d.width), height: Int(d.height))
            }
            return .zero
        }
    }
}

/// Connection / streaming status surfaced to the UI.
public enum SourceState: Equatable, Sendable {
    case idle
    case connecting
    case streaming
    case reconnecting(reason: String)
    case stopped(reason: String?)
}

/// A source of mirror frames. Implementations push frames and state changes
/// through the provided continuations.
public protocol VideoSource: AnyObject, Sendable {
    var frames: AsyncStream<DisplayFrame> { get }
    var states: AsyncStream<SourceState> { get }
    func start()
    func stop()
}

/// Decodes JPEG bytes into a CGImage using ImageIO.
public enum ImageDecoding {
    public static func cgImage(fromJPEG data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}

/// Fallback video source: repeatedly captures `snapshot_display` screenshots.
///
/// Runs as fast as the device allows (≈2 fps full path). Adequate for control and
/// inspection; the real-time `AVScreenCapture` source supersedes it when available.
public final class ScreenshotVideoSource: VideoSource, @unchecked Sendable {
    public let frames: AsyncStream<DisplayFrame>
    public let states: AsyncStream<SourceState>

    private let frameContinuation: AsyncStream<DisplayFrame>.Continuation
    private let stateContinuation: AsyncStream<SourceState>.Continuation

    private let hdc: HdcClient
    private let serial: String
    private let maxWidth: Int
    private let device: DisplaySize

    private var task: Task<Void, Never>?

    public init(hdc: HdcClient, serial: String, device: DisplaySize, maxWidth: Int = 720) {
        self.hdc = hdc
        self.serial = serial
        self.device = device
        self.maxWidth = maxWidth

        var fc: AsyncStream<DisplayFrame>.Continuation!
        self.frames = AsyncStream { fc = $0 }
        self.frameContinuation = fc

        var sc: AsyncStream<SourceState>.Continuation!
        self.states = AsyncStream { sc = $0 }
        self.stateContinuation = sc
    }

    public func start() {
        guard task == nil else { return }
        stateContinuation.yield(.connecting)
        task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            var announcedStreaming = false
            var consecutiveFailures = 0
            while !Task.isCancelled {
                do {
                    let data = try await self.hdc.screenshot(self.serial, maxWidth: self.maxWidth, device: self.device)
                    if let img = ImageDecoding.cgImage(fromJPEG: data) {
                        if !announcedStreaming {
                            self.stateContinuation.yield(.streaming)
                            announcedStreaming = true
                        }
                        consecutiveFailures = 0
                        self.frameContinuation.yield(.image(img))
                    }
                } catch {
                    consecutiveFailures += 1
                    if consecutiveFailures >= 3 {
                        self.stateContinuation.yield(.reconnecting(reason: "\(error)"))
                        announcedStreaming = false
                        try? await Task.sleep(nanoseconds: 500_000_000)
                    }
                }
            }
            self.stateContinuation.yield(.stopped(reason: nil))
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        frameContinuation.finish()
        stateContinuation.finish()
    }
}
