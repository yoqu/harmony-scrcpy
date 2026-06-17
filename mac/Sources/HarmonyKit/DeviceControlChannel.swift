import Foundation
import Network

/// Persistent client for the device app's control channel (`hdc fport`
/// tunnel to device port 8643). Sends `ControlFrame`s and surfaces clipboard
/// pushes from the device. Reconnects quietly until stopped — the device side
/// only listens while the app is streaming, so early connects simply fail.
public final class DeviceControlChannel: @unchecked Sendable {
    public var onClipboardText: (@Sendable (String) -> Void)?

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "harmonymirror.control")
    private var connection: NWConnection?
    private var decoder = ControlFrameDecoder()
    private var running = false
    private var connected = false

    public init(host: String = "127.0.0.1", port: UInt16) {
        self.host = host
        self.port = port
    }

    public func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            openConnection()
        }
    }

    public func stop() {
        queue.async { [self] in
            running = false
            connection?.cancel()
            connection = nil
            connected = false
        }
    }

    /// Send a frame if connected; silently dropped otherwise (clipboard sync
    /// is best-effort and re-converges on the next change).
    public func send(_ frame: ControlFrame) {
        let data = frame.encoded()
        queue.async { [self] in
            guard connected, let connection else { return }
            connection.send(content: data, completion: .contentProcessed { _ in })
        }
    }

    // MARK: - Internals (all on `queue`)

    private func openConnection() {
        guard running else { return }
        let conn = NWConnection(host: NWEndpoint.Host(host),
                                port: NWEndpoint.Port(rawValue: port)!,
                                using: .tcp)
        connection = conn
        decoder = ControlFrameDecoder()
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.connected = true
                self.receiveLoop()
            case .failed, .cancelled:
                self.connected = false
                self.scheduleRetry()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func scheduleRetry() {
        guard running else { return }
        connection?.cancel()
        connection = nil
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.openConnection()
        }
    }

    private func receiveLoop() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, self.running else { return }
            if let data, !data.isEmpty {
                self.decoder.append(data)
                while let frame = self.decoder.next() {
                    if case .clipboardText(let text) = frame {
                        self.onClipboardText?(text)
                    }
                }
            }
            if error != nil || isComplete {
                self.connected = false
                self.scheduleRetry()
                return
            }
            self.receiveLoop()
        }
    }
}
