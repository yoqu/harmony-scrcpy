import Foundation

/// A single H.264 NAL unit (without start code).
public struct NALUnit: Equatable, Sendable {
    public let type: UInt8
    public let bytes: [UInt8]
    public init(bytes: [UInt8]) {
        self.bytes = bytes
        self.type = bytes.first.map { $0 & 0x1F } ?? 0
    }
}

/// Utilities for parsing Annex-B byte streams and converting to AVCC framing.
public enum AnnexB {
    /// Split an Annex-B buffer into NAL units (start codes 00 00 01 or 00 00 00 01).
    public static func nalUnits(_ data: Data) -> [NALUnit] {
        let bytes = [UInt8](data)
        var units: [NALUnit] = []
        let n = bytes.count
        var i = 0
        // Find the first start code.
        func startCodeLength(at idx: Int) -> Int {
            if idx + 3 < n, bytes[idx] == 0, bytes[idx+1] == 0, bytes[idx+2] == 0, bytes[idx+3] == 1 { return 4 }
            if idx + 2 < n, bytes[idx] == 0, bytes[idx+1] == 0, bytes[idx+2] == 1 { return 3 }
            return 0
        }
        // Move to first start code.
        while i < n && startCodeLength(at: i) == 0 { i += 1 }
        while i < n {
            let sc = startCodeLength(at: i)
            guard sc > 0 else { break }
            let payloadStart = i + sc
            var j = payloadStart
            while j < n && startCodeLength(at: j) == 0 { j += 1 }
            if payloadStart < j {
                units.append(NALUnit(bytes: Array(bytes[payloadStart..<j])))
            }
            i = j
        }
        return units
    }

    /// Convert Annex-B NAL units into AVCC (4-byte big-endian length-prefixed) form.
    public static func toAVCC(_ units: [NALUnit]) -> Data {
        var out = Data()
        for u in units {
            let len = UInt32(u.bytes.count)
            out.append(UInt8((len >> 24) & 0xFF))
            out.append(UInt8((len >> 16) & 0xFF))
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
            out.append(contentsOf: u.bytes)
        }
        return out
    }

    /// Extract SPS (type 7) and PPS (type 8) parameter sets from NAL units.
    public static func parameterSets(_ units: [NALUnit]) -> (sps: [[UInt8]], pps: [[UInt8]]) {
        var sps: [[UInt8]] = []
        var pps: [[UInt8]] = []
        for u in units {
            switch u.type {
            case 7: sps.append(u.bytes)
            case 8: pps.append(u.bytes)
            default: break
            }
        }
        return (sps, pps)
    }
}
