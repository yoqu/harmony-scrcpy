import Foundation

/// Messages on the device control channel (device port 8643).
///
/// Wire protocol (big-endian), matching `input_injector.cpp`:
///   type 1 TOUCH:          [u8 1][u8 action][i32 x][i32 y]            (Mac → device)
///   type 2 KEY:            [u8 2][u8 action][i32 keyCode]             (Mac → device)
///   type 3 SET_CLIPBOARD:  [u8 3][u32 len][utf8 bytes]                (Mac → device)
///   type 4 CLIPBOARD_TEXT: [u8 4][u32 len][utf8 bytes]                (device → Mac,
///                          pushed whenever the device pasteboard changes)
public enum ControlFrame: Equatable, Sendable {
    case touch(action: UInt8, x: Int32, y: Int32)
    case key(action: UInt8, code: Int32)
    case setClipboard(String)
    case clipboardText(String)

    /// Max accepted clipboard payload (guards the decoder against garbage lengths).
    public static let maxClipboardBytes = 1 << 20

    public func encoded() -> Data {
        var d = Data()
        switch self {
        case .touch(let action, let x, let y):
            d.append(1); d.append(action)
            d.appendBE(x); d.appendBE(y)
        case .key(let action, let code):
            d.append(2); d.append(action)
            d.appendBE(code)
        case .setClipboard(let text):
            d.append(3)
            let bytes = Data(text.utf8)
            d.appendBE(UInt32(bytes.count))
            d.append(bytes)
        case .clipboardText(let text):
            d.append(4)
            let bytes = Data(text.utf8)
            d.appendBE(UInt32(bytes.count))
            d.append(bytes)
        }
        return d
    }
}

/// Incremental decoder for frames arriving from the device (clipboard pushes).
/// Tolerates frames split across arbitrary TCP reads.
public struct ControlFrameDecoder: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    /// Decode the next complete frame, or nil if more bytes are needed.
    /// An unrecognized type or oversized length poisons the stream — the
    /// buffer is cleared and decoding resumes at the next append.
    public mutating func next() -> ControlFrame? {
        guard let first = buffer.first else { return nil }
        switch first {
        case 3, 4:
            guard buffer.count >= 5 else { return nil }
            let len = Int(buffer.readBE(UInt32.self, at: 1))
            guard len <= ControlFrame.maxClipboardBytes else {
                buffer.removeAll()
                return nil
            }
            guard buffer.count >= 5 + len else { return nil }
            let payload = buffer.subdata(in: buffer.startIndex + 5 ..< buffer.startIndex + 5 + len)
            buffer.removeFirst(5 + len)
            let text = String(decoding: payload, as: UTF8.self)
            return first == 3 ? .setClipboard(text) : .clipboardText(text)
        default:
            buffer.removeAll()
            return nil
        }
    }
}

/// Pure echo-suppression state for bidirectional clipboard sync: a string is
/// propagated only when it differs from the last value synced in either
/// direction, so Mac→device→Mac (and vice versa) loops terminate.
public struct ClipboardSyncLogic: Sendable {
    private var lastSynced: String?

    public init() {}

    /// The Mac pasteboard now holds `text` — true if it should be sent to the device.
    public mutating func shouldSendToDevice(_ text: String) -> Bool { advance(text) }

    /// The device pushed `text` — true if it should be written to the Mac pasteboard.
    public mutating func shouldAdoptFromDevice(_ text: String) -> Bool { advance(text) }

    /// Record text injected via `uiInput text` without propagating it.
    /// uitest's text injection works by pasting through the device clipboard,
    /// so the device may push the typed string right back — suppress that echo.
    public mutating func noteInjectedText(_ text: String) {
        if !text.isEmpty { lastSynced = text }
    }

    private mutating func advance(_ text: String) -> Bool {
        guard !text.isEmpty, text != lastSynced else { return false }
        lastSynced = text
        return true
    }
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    /// Read a big-endian integer at `offset` relative to startIndex.
    func readBE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        var v: T = 0
        Swift.withUnsafeMutableBytes(of: &v) { raw in
            for i in 0..<MemoryLayout<T>.size {
                raw[i] = self[startIndex + offset + i]
            }
        }
        return T(bigEndian: v)
    }
}
