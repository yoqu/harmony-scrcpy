import Foundation
import HarmonyKit

/// `hmctl` — a thin CLI over HarmonyKit for verifying device control end-to-end
/// without the GUI. Useful for diagnostics and CI smoke tests.
@main
struct Hmctl {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let sub = args.first else {
            printUsage()
            exit(2)
        }
        var rest = Array(args.dropFirst())

        // Extract optional flags.
        let serial = takeFlag(&rest, "--serial")
        let widthFlag = takeFlag(&rest, "--width").flatMap { Int($0) }

        let hdc = HdcClient()
        guard hdc.config.hdcExists else {
            fail("hdc not found at \(hdc.config.hdcPath). Set HDC or HM_CLT env var.")
        }

        do {
            switch sub {
            case "devices":
                let serials = try await hdc.listTargets()
                if serials.isEmpty { print("(no devices)"); return }
                for s in serials {
                    let d = try await hdc.describe(s)
                    let size = d.displaySize.map { "\($0.width)x\($0.height)" } ?? "?"
                    print("\(d.serial)\t\(d.brand ?? "?") \(d.model ?? "?")\t\(size)")
                }

            case "info":
                let s = try await resolveSerial(hdc, serial)
                let d = try await hdc.describe(s)
                print("serial:  \(d.serial)")
                print("brand:   \(d.brand ?? "?")")
                print("model:   \(d.model ?? "?")")
                if let sz = d.displaySize { print("display: \(sz.width)x\(sz.height)") }

            case "shot":
                let s = try await resolveSerial(hdc, serial)
                let out = rest.first ?? "shot.jpeg"
                let dev = try? await hdc.displaySize(s)
                let data = try await hdc.screenshot(s, maxWidth: widthFlag, device: dev)
                try data.write(to: URL(fileURLWithPath: out))
                print("wrote \(data.count) bytes -> \(out)")

            case "tap":
                guard rest.count >= 2, let x = Int(rest[0]), let y = Int(rest[1]) else {
                    fail("usage: hmctl tap <x> <y> [--serial S]")
                }
                let s = try await resolveSerial(hdc, serial)
                let dev = (try? await hdc.displaySize(s)) ?? DisplaySize(width: 1080, height: 2340)
                let input = InputController(hdc: hdc, serial: s, device: dev)
                try await input.tap(x: x, y: y)
                print("tapped \(x),\(y)")

            case "swipe":
                guard rest.count >= 4,
                      let x1 = Int(rest[0]), let y1 = Int(rest[1]),
                      let x2 = Int(rest[2]), let y2 = Int(rest[3]) else {
                    fail("usage: hmctl swipe <x1> <y1> <x2> <y2> [vel] [--serial S]")
                }
                let vel = rest.count >= 5 ? Int(rest[4]) : nil
                let s = try await resolveSerial(hdc, serial)
                let dev = (try? await hdc.displaySize(s)) ?? DisplaySize(width: 1080, height: 2340)
                let input = InputController(hdc: hdc, serial: s, device: dev)
                try await input.swipe(fromX: x1, fromY: y1, toX: x2, toY: y2, velocity: vel)
                print("swiped \(x1),\(y1) -> \(x2),\(y2)")

            case "text":
                guard let t = rest.first else { fail("usage: hmctl text <string> [--serial S]") }
                let s = try await resolveSerial(hdc, serial)
                let dev = (try? await hdc.displaySize(s)) ?? DisplaySize(width: 1080, height: 2340)
                let input = InputController(hdc: hdc, serial: s, device: dev)
                try await input.inputText(t)
                print("typed: \(t)")

            case "key":
                guard let k = rest.first, let named = NamedKey(rawValue: k) else {
                    fail("usage: hmctl key <Back|Home|Power> [--serial S]")
                }
                let s = try await resolveSerial(hdc, serial)
                let dev = (try? await hdc.displaySize(s)) ?? DisplaySize(width: 1080, height: 2340)
                let input = InputController(hdc: hdc, serial: s, device: dev)
                try await input.key(named)
                print("key: \(named.rawValue)")

            case "rtprobe":
                // Connect the real-time engine to the device stream and count decoded frames.
                let port = UInt16(rest.first.flatMap { Int($0) } ?? 18642)
                let src = RealtimeVideoSource(port: port)
                let headerBox = HeaderBox()
                src.onHeader = { h in headerBox.set("\(h.width)x\(h.height) rot=\(h.rotation)") }
                let counter = FrameCounter()
                let frameTask = Task {
                    for await f in src.frames { if case .sampleBuffer = f { counter.inc() } }
                }
                let stateTask = Task {
                    for await s in src.states { print("  state: \(s)") }
                }
                src.start()
                let seconds = 5.0
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                frameTask.cancel(); stateTask.cancel(); src.stop()
                print("rtprobe: header=\(headerBox.get()) decodedSampleBuffers=\(counter.value) over \(Int(seconds))s")

            default:
                printUsage()
                exit(2)
            }
        } catch {
            fail("\(error)")
        }
    }

    static func resolveSerial(_ hdc: HdcClient, _ explicit: String?) async throws -> String {
        if let explicit { return explicit }
        let serials = try await hdc.listTargets()
        guard let first = serials.first else { throw HdcError.message("no devices connected") }
        return first
    }

    static func takeFlag(_ args: inout [String], _ name: String) -> String? {
        guard let idx = args.firstIndex(of: name), idx + 1 < args.count else { return nil }
        let value = args[idx + 1]
        args.removeSubrange(idx...(idx + 1))
        return value
    }

    static func printUsage() {
        print("""
        hmctl — HarmonyOS device control CLI
        Commands:
          devices                         list connected devices
          info [--serial S]               show device info
          shot [out.jpeg] [--width N]     capture a screenshot
          tap <x> <y>                     tap at device pixel coords
          swipe <x1> <y1> <x2> <y2> [v]   swipe/drag
          text <string>                   type text at focused field
          key <Back|Home|Power>           inject a hardware key
        Global flags: --serial <serial>
        """)
    }

    static func fail(_ msg: String) -> Never {
        FileHandle.standardError.write(Data(("error: " + msg + "\n").utf8))
        exit(1)
    }
}

final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func inc() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

final class HeaderBox: @unchecked Sendable {
    private let lock = NSLock(); private var s = "?"
    func set(_ v: String) { lock.lock(); s = v; lock.unlock() }
    func get() -> String { lock.lock(); defer { lock.unlock() }; return s }
}
