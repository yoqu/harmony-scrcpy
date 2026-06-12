import Foundation
import CoreMedia
import VideoToolbox

/// Turns Annex-B H.264 `VideoPacket`s into compressed `CMSampleBuffer`s suitable
/// for direct enqueue into an `AVSampleBufferDisplayLayer` (which decodes them).
///
/// Tracks SPS/PPS parameter sets to build/refresh the `CMVideoFormatDescription`.
public final class H264SampleBuilder {
    private var formatDescription: CMVideoFormatDescription?
    private var lastSPS: [UInt8] = []
    private var lastPPS: [UInt8] = []

    public init() {}

    public var hasFormat: Bool { formatDescription != nil }

    /// Process a packet. Returns a CMSampleBuffer for frame packets once a format
    /// description is available; returns nil for config-only packets.
    public func sampleBuffer(for packet: VideoPacket) -> CMSampleBuffer? {
        let units = AnnexB.nalUnits(packet.payload)

        // Update parameter sets if present (config packets and inline-on-keyframe).
        let (spsList, ppsList) = AnnexB.parameterSets(units)
        if let sps = spsList.first, let pps = ppsList.first {
            if sps != lastSPS || pps != lastPPS || formatDescription == nil {
                lastSPS = sps
                lastPPS = pps
                formatDescription = Self.makeFormatDescription(sps: sps, pps: pps)
            }
        }

        // Config-only packets carry no VCL data to display.
        let frameUnits = units.filter { $0.type != 7 && $0.type != 8 && $0.type != 9 }
        guard !frameUnits.isEmpty, let fmt = formatDescription else { return nil }

        let avcc = AnnexB.toAVCC(frameUnits)
        return Self.makeSampleBuffer(avcc: avcc, formatDescription: fmt,
                                     ptsUs: packet.ptsUs, isKeyframe: packet.isKeyframe)
    }

    // MARK: - CoreMedia construction

    static func makeFormatDescription(sps: [UInt8], pps: [UInt8]) -> CMVideoFormatDescription? {
        var desc: CMVideoFormatDescription?
        let status = sps.withUnsafeBufferPointer { spsBuf -> OSStatus in
            pps.withUnsafeBufferPointer { ppsBuf -> OSStatus in
                let pointers: [UnsafePointer<UInt8>] = [spsBuf.baseAddress!, ppsBuf.baseAddress!]
                let sizes: [Int] = [sps.count, pps.count]
                return pointers.withUnsafeBufferPointer { ptrBuf in
                    sizes.withUnsafeBufferPointer { sizeBuf in
                        CMVideoFormatDescriptionCreateFromH264ParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 2,
                            parameterSetPointers: ptrBuf.baseAddress!,
                            parameterSetSizes: sizeBuf.baseAddress!,
                            nalUnitHeaderLength: 4,
                            formatDescriptionOut: &desc
                        )
                    }
                }
            }
        }
        return status == noErr ? desc : nil
    }

    static func makeSampleBuffer(avcc: Data, formatDescription: CMVideoFormatDescription,
                                 ptsUs: Int64, isKeyframe: Bool) -> CMSampleBuffer? {
        var blockBuffer: CMBlockBuffer?
        let dataLength = avcc.count

        // Allocate a block buffer and copy the AVCC bytes in.
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataLength,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataLength,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr, let block = blockBuffer else { return nil }

        status = avcc.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: dataLength)
        }
        guard status == noErr else { return nil }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = dataLength
        let pts = CMTime(value: ptsUs, timescale: 1_000_000)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)

        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sample = sampleBuffer else { return nil }

        // Mark display-immediately and keyframe dependency for low-latency playback.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !isKeyframe {
                CFDictionarySetValue(dict,
                                     Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                                     Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            }
        }
        return sample
    }
}
