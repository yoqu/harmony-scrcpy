import Foundation
import HarmonyKit

// Lightweight, dependency-free test runner (XCTest is unavailable with the
// Command Line Tools-only toolchain). Exits non-zero if any assertion fails.

final class TestRunner {
    var failures = 0
    var checks = 0

    func expect(_ cond: Bool, _ msg: @autoclosure () -> String, file: StaticString = #file, line: UInt = #line) {
        checks += 1
        if !cond {
            failures += 1
            FileHandle.standardError.write(Data("FAIL[\(line)]: \(msg())\n".utf8))
        }
    }

    func eq<T: Equatable>(_ a: T, _ b: T, _ label: String = "", file: StaticString = #file, line: UInt = #line) {
        expect(a == b, "\(label) expected \(b) got \(a)", file: file, line: line)
    }

    func summarize() -> Never {
        if failures == 0 {
            print("ok — \(checks) checks passed")
            exit(0)
        } else {
            print("FAILED — \(failures)/\(checks) checks failed")
            exit(1)
        }
    }
}

let t = TestRunner()

// MARK: Geometry — center maps to device center (no letterbox)
do {
    let mapper = CoordinateMapper(device: DisplaySize(width: 1000, height: 2000))
    let view = CGSize(width: 500, height: 1000)
    let (x, y) = mapper.devicePoint(forViewPoint: CGPoint(x: 250, y: 500), in: view)
    t.eq(x, 500, "center.x")
    t.eq(y, 1000, "center.y")
}

// MARK: Geometry — pillarbox removed in a wide view
do {
    let mapper = CoordinateMapper(device: DisplaySize(width: 1000, height: 2000))
    let view = CGSize(width: 2000, height: 1000)
    let (xLeft, _) = mapper.devicePoint(forViewPoint: CGPoint(x: 750, y: 500), in: view)
    t.eq(xLeft, 0, "pillarbox.left")
    let (xCenter, _) = mapper.devicePoint(forViewPoint: CGPoint(x: 1000, y: 500), in: view)
    t.eq(xCenter, 500, "pillarbox.center")
}

// MARK: Geometry — clamping keeps taps on screen
do {
    let mapper = CoordinateMapper(device: DisplaySize(width: 1000, height: 2000))
    let view = CGSize(width: 500, height: 1000)
    let (x, y) = mapper.devicePoint(forViewPoint: CGPoint(x: -50, y: -50), in: view)
    t.eq(x, 0, "clamp.lo.x"); t.eq(y, 0, "clamp.lo.y")
    let (x2, y2) = mapper.devicePoint(forViewPoint: CGPoint(x: 9999, y: 9999), in: view)
    t.eq(x2, 999, "clamp.hi.x"); t.eq(y2, 1999, "clamp.hi.y")
}

// MARK: Snapshot metadata parsing
do {
    let text = "process: display 0, file type: jpeg, width: 1260, height: 2720\nsuccess"
    t.eq(HdcClient.parseDisplaySize(text), DisplaySize(width: 1260, height: 2720), "parseDisplay")
    t.expect(HdcClient.parseDisplaySize("nothing") == nil, "parseDisplay.garbage")
}

// MARK: shell quoting
do {
    t.eq(InputController.shellQuote("hello"), "'hello'", "quote.plain")
    t.eq(InputController.shellQuote("it's"), "'it'\\''s'", "quote.apostrophe")
}

// MARK: Stream protocol header round-trip
do {
    let header = StreamHeader(magic: StreamHeader.expectedMagic, version: 1, codec: .h264,
                              width: 1260, height: 2720, rotation: 0)
    let data = header.encoded()
    t.eq(data.count, StreamHeader.byteCount, "header.size")
    let decoded = StreamHeader.decode(data)
    t.expect(decoded != nil, "header.decodes")
    if let d = decoded {
        t.eq(d.width, 1260, "header.width")
        t.eq(d.height, 2720, "header.height")
        t.eq(d.codec, .h264, "header.codec")
    }
}

// MARK: Packet framing parser
do {
    var buf = FrameDeframer()
    // Build two length-prefixed packets: [4-byte BE length][payload]
    func packet(_ bytes: [UInt8]) -> Data {
        var d = Data()
        var len = UInt32(bytes.count).bigEndian
        withUnsafeBytes(of: &len) { d.append(contentsOf: $0) }
        d.append(contentsOf: bytes)
        return d
    }
    let stream = packet([1, 2, 3]) + packet([9, 9])
    // Feed in two arbitrary chunks to exercise buffering across boundaries.
    buf.append(stream.prefix(5))
    var packets = buf.drainPackets()
    t.eq(packets.count, 0, "deframer.partial")
    buf.append(stream.suffix(from: 5))
    packets = buf.drainPackets()
    t.eq(packets.count, 2, "deframer.count")
    if packets.count == 2 {
        t.eq([UInt8](packets[0]), [1, 2, 3], "deframer.p0")
        t.eq([UInt8](packets[1]), [9, 9], "deframer.p1")
    }
}

t.summarize()
