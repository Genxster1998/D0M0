//
//  VideoDecoder.swift
//  Domo
//
//  Turns the phone's H.264 or H.265 packets into pictures with the Mac's own
//  decoder. Used from one thread, and hands each picture back on it.
//

import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

nonisolated final class VideoDecoder: @unchecked Sendable {
    private let codec: VideoCodec
    private let onPicture: (CVPixelBuffer) -> Void
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    /// After an error, everything up to the next complete picture is useless.
    private var waitsForKeyFrame = true
    private var outcome = noErr

    init(codec: VideoCodec, onPicture: @escaping (CVPixelBuffer) -> Void) {
        self.codec = codec
        self.onPicture = onPicture
    }

    deinit { endSession() }

    /// Returns false when the decoder lost its place and needs a fresh start
    /// from the phone.
    func decode(_ packet: MediaPacket) -> Bool {
        if packet.isConfig {
            return configure(with: AnnexB.units(in: packet.data))
        }
        if packet.isKeyFrame {
            waitsForKeyFrame = false
            // Some encoders repeat their setup in front of each key frame.
            if format == nil { _ = configure(with: AnnexB.units(in: packet.data)) }
        }
        guard !waitsForKeyFrame else { return true }
        guard let format, let sample = Self.sample(of: packet, format: format) else { return lose() }
        if session == nil { startSession(format) }
        guard let session else { return lose() }

        // Without the asynchronous flag, the handler has run by the time this returns.
        outcome = noErr
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [self] status, _, image, _, _ in
            outcome = status
            if status == noErr, let image { onPicture(image) }
        }
        if status == noErr, outcome == noErr { return true }
        // The Mac takes the decoder away when it sleeps or switches graphics.
        DomoLog("[Mirror] A picture couldn't be decoded (\(status), \(outcome))")
        endSession()
        return lose()
    }

    /// A picture wasn't worth decoding, and so the ones after it can't be.
    func skip() { waitsForKeyFrame = true }

    private func lose() -> Bool {
        waitsForKeyFrame = true
        return false
    }

    // MARK: - Setup

    private func configure(with units: [Data]) -> Bool {
        let sets = Self.parameterSets(units, codec: codec)
        guard !sets.isEmpty else { return true }
        guard let new = Self.format(from: sets, codec: codec) else {
            DomoLog("[Mirror] The phone's video format wasn't understood")
            return true
        }
        if let session, !VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: new) { endSession() }
        format = new
        waitsForKeyFrame = true
        return true
    }

    /// The units that describe the video rather than carry it.
    static func parameterSets(_ units: [Data], codec: VideoCodec) -> [Data] {
        units.filter { unit in
            guard let first = unit.first else { return false }
            return switch codec {
            case .h264: [7, 8].contains(first & 0x1F)
            case .h265: [32, 33, 34].contains(first >> 1 & 0x3F)
            }
        }
    }

    static func format(from sets: [Data], codec: VideoCodec) -> CMVideoFormatDescription? {
        let sizes = sets.map(\.count)
        let joined = sets.reduce(into: [UInt8]()) { $0.append(contentsOf: $1) }
        var format: CMVideoFormatDescription?
        joined.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            let pointers = sizes.map { size in
                defer { offset += size }
                return base + offset
            }
            switch codec {
            case .h264:
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            case .h265:
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: sets.count, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
            }
        }
        return format
    }

    private func startSession(_ format: CMVideoFormatDescription) {
        let attributes: [CFString: Any] = [
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var new: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &new)
        guard let new else {
            DomoLog("[Mirror] No decoder for this video (\(status))")
            return
        }
        VTSessionSetProperty(new, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = new
    }

    private func endSession() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
    }

    static func sample(of packet: MediaPacket, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        let bytes = AnnexB.lengthPrefixed(packet.data)
        guard !bytes.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        guard copied == noErr else { return nil }

        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMTime(value: Int64(packet.time), timescale: 1_000_000),
                                        decodeTimeStamp: .invalid)
        var size = bytes.count
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample)
        return sample
    }
}
