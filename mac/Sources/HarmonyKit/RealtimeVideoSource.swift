import Foundation
import Network
import CoreMedia

/// Real-time video source: connects to the device's H.264 stream through an
/// `hdc fport` TCP tunnel, parses the StreamProtocol, and emits decoded-ready
/// `CMSampleBuffer`s for `AVSampleBufferDisplayLayer`.
public final class RealtimeVideoSource: VideoSource, @unchecked Sendable {
    public let frames: AsyncStream<DisplayFrame>
    public let states: AsyncStream<SourceState>

    private let frameContinuation: AsyncStream<DisplayFrame>.Continuation
    private let stateContinuation: AsyncStream<SourceState>.Continuation

    private let host: String
    private let port: UInt16

    /// Called once when the stream header is received (carries device size/rotation).
    public var onHeader: (@Sendable (StreamHeader) -> Void)?

    private var connection: NWConnection?
    private let queue = DispatchQueue(label: "harmonymirror.realtime")
    private var deframer = FrameDeframer()
    private let builder = H264SampleBuilder()
    private var headerBuffer = Data()
    private var headerParsed = false

    public init(host: String = "127.0.0.1", port: UInt16) {
        self.host = host
        self.port = port

        var fc: AsyncStream<DisplayFrame>.Continuation!
        self.frames = AsyncStream { fc = $0 }
        self.frameContinuation = fc

        var sc: AsyncStream<SourceState>.Continuation!
        self.states = AsyncStream { sc = $0 }
        self.stateContinuation = sc
    }

    public func start() {
        stateContinuation.yield(.connecting)
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!,
                                using: .tcp)
        self.connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receiveLoop()
            case .failed(let err):
                self.stateContinuation.yield(.stopped(reason: "\(err)"))
            case .cancelled:
                self.stateContinuation.yield(.stopped(reason: nil))
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    public func stop() {
        connection?.cancel()
        connection = nil
        frameContinuation.finish()
        stateContinuation.finish()
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.ingest(data)
            }
            if let error {
                FileHandle.standardError.write(Data("[rt] receive error: \(error)\n".utf8))
                self.stateContinuation.yield(.reconnecting(reason: "\(error)"))
                return
            }
            if isComplete {
                FileHandle.standardError.write(Data("[rt] receive isComplete -> stream ended\n".utf8))
                self.stateContinuation.yield(.stopped(reason: "stream ended"))
                return
            }
            self.receiveLoop()
        }
    }

    private func ingest(_ data: Data) {
        var payload = data
        if !headerParsed {
            headerBuffer.append(data)
            guard headerBuffer.count >= StreamHeader.byteCount else { return }
            guard let header = StreamHeader.decode(headerBuffer) else {
                stateContinuation.yield(.stopped(reason: "bad stream header"))
                connection?.cancel()
                return
            }
            headerParsed = true
            onHeader?(header)
            stateContinuation.yield(.streaming)
            // Remaining bytes after the header begin the packet stream.
            payload = headerBuffer.subdata(in: headerBuffer.startIndex.advanced(by: StreamHeader.byteCount)..<headerBuffer.endIndex)
            headerBuffer = Data()
            if payload.isEmpty { return }
        }

        deframer.append(payload)
        for packetData in deframer.drainPackets() {
            guard let packet = VideoPacket.parse(packetData) else { continue }
            if let sample = builder.sampleBuffer(for: packet) {
                frameContinuation.yield(.sampleBuffer(sample))
            }
        }
    }
}
