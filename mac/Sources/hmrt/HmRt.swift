import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo
import HarmonyKit

// End-to-end self-test of the macOS real-time decode-prep path WITHOUT a device:
// encode a frame to H.264 with VideoToolbox, repackage it as the device would
// (Annex-B over StreamProtocol), then run it through H264SampleBuilder and verify
// a displayable CMSampleBuffer with correct dimensions comes out.

let WIDTH = 64
let HEIGHT = 48

final class Box: @unchecked Sendable {
    var annexB: [(VideoPacket)] = []
    let sem = DispatchSemaphore(value: 0)
    var formatDesc: CMVideoFormatDescription?
}
let box = Box()

func makePixelBuffer() -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    let attrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelBufferWidthKey as String: WIDTH,
        kCVPixelBufferHeightKey as String: HEIGHT,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:]
    ]
    CVPixelBufferCreate(kCFAllocatorDefault, WIDTH, HEIGHT,
                        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        attrs as CFDictionary, &pb)
    guard let pb else { return nil }
    CVPixelBufferLockBaseAddress(pb, [])
    // Fill luma with a ramp so the encoder has real content.
    if let base = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<HEIGHT { for x in 0..<WIDTH { ptr[y * stride + x] = UInt8((x ^ y) & 0xFF) } }
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
    return pb
}

/// Convert an AVCC sample (4-byte length-prefixed NALs) into Annex-B (start codes).
func avccToAnnexB(_ data: Data) -> Data {
    var out = Data()
    var i = 0
    let bytes = [UInt8](data)
    while i + 4 <= bytes.count {
        let len = Int(bytes[i]) << 24 | Int(bytes[i+1]) << 16 | Int(bytes[i+2]) << 8 | Int(bytes[i+3])
        i += 4
        guard len > 0, i + len <= bytes.count else { break }
        out.append(contentsOf: [0, 0, 0, 1])
        out.append(contentsOf: bytes[i..<(i+len)])
        i += len
    }
    return out
}

let compressionCallback: VTCompressionOutputCallback = { _, _, status, _, sampleBuffer in
    guard status == noErr, let sample = sampleBuffer,
          let fmt = CMSampleBufferGetFormatDescription(sample) else { box.sem.signal(); return }

    // Build the Annex-B "config" packet from SPS/PPS in the format description.
    if box.formatDesc == nil {
        box.formatDesc = fmt
        var configAnnexB = Data()
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                           parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                           nalUnitHeaderLengthOut: nil)
        for idx in 0..<count {
            var ptr: UnsafePointer<UInt8>?
            var size = 0
            if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: idx,
                                                                  parameterSetPointerOut: &ptr,
                                                                  parameterSetSizeOut: &size,
                                                                  parameterSetCountOut: nil,
                                                                  nalUnitHeaderLengthOut: nil) == noErr,
               let ptr {
                configAnnexB.append(contentsOf: [0, 0, 0, 1])
                configAnnexB.append(UnsafeBufferPointer(start: ptr, count: size))
            }
        }
        box.annexB.append(VideoPacket(isConfig: true, isKeyframe: false, ptsUs: 0, payload: configAnnexB))
    }

    // Build the Annex-B frame packet from the sample's AVCC data.
    if let block = CMSampleBufferGetDataBuffer(sample) {
        var lengthAtOffset = 0, totalLength = 0
        var dataPtr: UnsafeMutablePointer<Int8>?
        if CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: &lengthAtOffset,
                                       totalLengthOut: &totalLength, dataPointerOut: &dataPtr) == noErr,
           let dataPtr {
            let avcc = Data(bytes: dataPtr, count: totalLength)
            let annexB = avccToAnnexB(avcc)
            box.annexB.append(VideoPacket(isConfig: false, isKeyframe: true, ptsUs: 1000, payload: annexB))
        }
    }
    box.sem.signal()
}

// ---- Encode one frame ----
var session: VTCompressionSession?
let createStatus = VTCompressionSessionCreate(
    allocator: kCFAllocatorDefault, width: Int32(WIDTH), height: Int32(HEIGHT),
    codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
    imageBufferAttributes: nil, compressedDataAllocator: nil,
    outputCallback: compressionCallback, refcon: nil, compressionSessionOut: &session)

func fail(_ m: String) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(1) }
guard createStatus == noErr, let session else { fail("FAIL: VTCompressionSessionCreate \(createStatus)") }

VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)

guard let pb = makePixelBuffer() else { fail("FAIL: pixel buffer") }
var flags = VTEncodeInfoFlags()
let frameProps: [String: Any] = [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true]
let encStatus = VTCompressionSessionEncodeFrame(session, imageBuffer: pb,
                                                presentationTimeStamp: CMTime(value: 0, timescale: 1000),
                                                duration: .invalid, frameProperties: frameProps as CFDictionary,
                                                sourceFrameRefcon: nil, infoFlagsOut: &flags)
guard encStatus == noErr else { fail("FAIL: EncodeFrame \(encStatus)") }
VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
_ = box.sem.wait(timeout: .now() + 5)

guard box.annexB.count >= 2 else { fail("FAIL: expected config+frame packets, got \(box.annexB.count)") }

// ---- Run through the production decode-prep path ----
let builder = H264SampleBuilder()
let configPacket = box.annexB[0]
let framePacket = box.annexB[1]

let configResult = builder.sampleBuffer(for: configPacket)
guard configResult == nil, builder.hasFormat else { fail("FAIL: config packet should yield format, no sample") }

guard let sample = builder.sampleBuffer(for: framePacket) else { fail("FAIL: frame packet produced no CMSampleBuffer") }
guard let fmt = CMSampleBufferGetFormatDescription(sample) else { fail("FAIL: sample has no format description") }
let dims = CMVideoFormatDescriptionGetDimensions(fmt)
guard Int(dims.width) == WIDTH, Int(dims.height) == HEIGHT else {
    fail("FAIL: dimensions \(dims.width)x\(dims.height) != \(WIDTH)x\(HEIGHT)")
}

// Verify the NAL/AVCC parsing utilities on the same real data.
let units = AnnexB.nalUnits(framePacket.payload)
guard !units.isEmpty else { fail("FAIL: no NAL units parsed from frame") }

print("ok — real-time decode path verified: H.264 \(dims.width)x\(dims.height), \(units.count) NAL unit(s), CMSampleBuffer built")
exit(0)
