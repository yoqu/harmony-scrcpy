import Foundation

/// Video codec carried over the mirror stream.
public enum StreamCodec: UInt8, Sendable {
    case h264 = 0
    case h265 = 1
}

/// Fixed-size handshake sent once by the device app at connection start.
///
/// Layout (20 bytes, big-endian integers):
///   [0..4)  magic "HMSC"
///   [4]     version
///   [5]     codec
///   [6]     flags
///   [7]     reserved
///   [8..12)  width  (u32)
///   [12..16) height (u32)
///   [16..20) rotation (u32, degrees: 0/90/180/270)
public struct StreamHeader: Equatable, Sendable {
    public static let expectedMagic: [UInt8] = [0x48, 0x4D, 0x53, 0x43] // "HMSC"
    public static let byteCount = 20

    public var magic: [UInt8]
    public var version: UInt8
    public var codec: StreamCodec
    public var flags: UInt8
    public var width: Int
    public var height: Int
    public var rotation: Int

    public init(magic: [UInt8], version: UInt8, codec: StreamCodec, flags: UInt8 = 0,
                width: Int, height: Int, rotation: Int) {
        self.magic = magic
        self.version = version
        self.codec = codec
        self.flags = flags
        self.width = width
        self.height = height
        self.rotation = rotation
    }

    public var isValid: Bool { magic == Self.expectedMagic }

    public var displaySize: DisplaySize { DisplaySize(width: width, height: height) }

    public func encoded() -> Data {
        var d = Data(capacity: Self.byteCount)
        d.append(contentsOf: magic)
        d.append(version)
        d.append(codec.rawValue)
        d.append(flags)
        d.append(0) // reserved
        appendU32(&d, UInt32(max(0, width)))
        appendU32(&d, UInt32(max(0, height)))
        appendU32(&d, UInt32(max(0, rotation)))
        return d
    }

    public static func decode(_ data: Data) -> StreamHeader? {
        guard data.count >= byteCount else { return nil }
        let b = [UInt8](data.prefix(byteCount))
        let magic = Array(b[0..<4])
        guard magic == expectedMagic else { return nil }
        guard let codec = StreamCodec(rawValue: b[5]) else { return nil }
        let width = readU32(b, 8)
        let height = readU32(b, 12)
        let rotation = readU32(b, 16)
        return StreamHeader(magic: magic, version: b[4], codec: codec, flags: b[6],
                            width: Int(width), height: Int(height), rotation: Int(rotation))
    }
}

/// Incrementally extracts length-prefixed packets from a TCP byte stream.
///
/// Each packet on the wire is `[u32 BE payloadLength][payload bytes]`. Bytes are
/// appended as they arrive; `drainPackets()` returns every complete payload
/// currently buffered and retains any partial remainder.
public struct FrameDeframer {
    private var buffer = Data()
    public init() {}

    public mutating func append<S: Sequence>(_ bytes: S) where S.Element == UInt8 {
        buffer.append(contentsOf: bytes)
    }

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    /// Extract all complete payloads currently buffered.
    public mutating func drainPackets() -> [Data] {
        var packets: [Data] = []
        var cursor = 0
        let count = buffer.count
        buffer.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            while count - cursor >= 4 {
                let len = Int(
                    UInt32(raw[cursor]) << 24 |
                    UInt32(raw[cursor + 1]) << 16 |
                    UInt32(raw[cursor + 2]) << 8 |
                    UInt32(raw[cursor + 3])
                )
                guard len >= 0, count - cursor - 4 >= len else { break }
                let start = cursor + 4
                packets.append(Data(buffer[buffer.startIndex.advanced(by: start)..<buffer.startIndex.advanced(by: start + len)]))
                cursor = start + len
            }
        }
        if cursor > 0 {
            buffer.removeSubrange(buffer.startIndex..<buffer.startIndex.advanced(by: cursor))
        }
        return packets
    }
}

/// One decoded video payload: a frame flag byte, presentation timestamp, and the
/// elementary-stream bytes (Annex B). Matches the per-packet layout written by
/// the device app inside each length-prefixed payload.
public struct VideoPacket: Sendable {
    public var isConfig: Bool
    public var isKeyframe: Bool
    public var ptsUs: Int64
    public var payload: Data

    public init(isConfig: Bool, isKeyframe: Bool, ptsUs: Int64, payload: Data) {
        self.isConfig = isConfig
        self.isKeyframe = isKeyframe
        self.ptsUs = ptsUs
        self.payload = payload
    }

    /// Parse the inner payload structure: `[u8 flags][i64 BE ptsUs][es bytes]`.
    public static func parse(_ data: Data) -> VideoPacket? {
        guard data.count >= 9 else { return nil }
        let b = [UInt8](data.prefix(9))
        let flags = b[0]
        var pts: Int64 = 0
        for i in 1...8 { pts = (pts << 8) | Int64(b[i]) }
        let es = data.subdata(in: data.startIndex.advanced(by: 9)..<data.endIndex)
        return VideoPacket(isConfig: flags & 0x01 != 0,
                           isKeyframe: flags & 0x02 != 0,
                           ptsUs: pts,
                           payload: es)
    }
}

@inline(__always) func appendU32(_ d: inout Data, _ v: UInt32) {
    d.append(UInt8((v >> 24) & 0xFF))
    d.append(UInt8((v >> 16) & 0xFF))
    d.append(UInt8((v >> 8) & 0xFF))
    d.append(UInt8(v & 0xFF))
}

@inline(__always) func readU32(_ b: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(b[offset]) << 24 | UInt32(b[offset + 1]) << 16 | UInt32(b[offset + 2]) << 8 | UInt32(b[offset + 3])
}
