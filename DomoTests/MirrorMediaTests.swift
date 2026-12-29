//
//  MirrorMediaTests.swift
//  DomoTests
//
//  Pictures and sound, from the phone's packets to what the Mac shows and plays.
//

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import Domo

/// Video the way a phone sends it, made with the Mac's encoder: units behind
/// start codes, and the setup in a packet of its own.
struct SampleVideo {
    var width: Int
    var height: Int
    var config = Data()
    var frames: [(data: Data, isKey: Bool)] = []

    /// Frames of one grey each, brighter every time.
    init(width: Int, height: Int, count: Int) throws {
        try self.init(of: (0..<count).map { try Self.picture(width: width, height: height, luma: Self.luma($0)) })
    }

    init(of pictures: [CVPixelBuffer]) throws {
        let first = try #require(pictures.first)
        width = CVPixelBufferGetWidth(first)
        height = CVPixelBufferGetHeight(first)
        var created: VTCompressionSession?
        VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                   encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                   outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        let session = try #require(created, "no H.264 encoder")
        defer { VTCompressionSessionInvalidate(session) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: max(width * height * 8, 1_000_000)))

        let encoded = Encoded()
        for (index, picture) in pictures.enumerated() {
            VTCompressionSessionEncodeFrame(session, imageBuffer: picture, presentationTimeStamp: CMTime(value: Int64(index), timescale: 60),
                                            duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { _, _, sample in
                if let sample { encoded.add(sample) }
            }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        (config, frames) = (encoded.config, encoded.frames)
        try #require(frames.count == pictures.count && !config.isEmpty)
    }

    static func luma(_ index: Int) -> UInt8 { UInt8(40 + index * 12 % 180) }

    static func picture(width: Int, height: Int, luma: UInt8) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &created)
        let picture = try #require(created)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        for (plane, value) in [(0, luma), (1, UInt8(128))] {
            if let base = CVPixelBufferGetBaseAddressOfPlane(picture, plane) {
                memset(base, Int32(value), CVPixelBufferGetBytesPerRowOfPlane(picture, plane) * CVPixelBufferGetHeightOfPlane(picture, plane))
            }
        }
        return picture
    }

    /// Collects what the encoder's own thread hands over.
    private final class Encoded: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var config = Data()
        private(set) var frames: [(data: Data, isKey: Bool)] = []

        func add(_ sample: CMSampleBuffer) {
            lock.withLock {
                let code = Data([0, 0, 0, 1])
                if config.isEmpty, let format = CMSampleBufferGetFormatDescription(sample) {
                    for index in 0..<2 {
                        var pointer: UnsafePointer<UInt8>?
                        var size = 0
                        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer,
                                                                           parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                        if let pointer { config += code + Data(bytes: pointer, count: size) }
                    }
                }
                guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
                var bytes = Data(count: CMBlockBufferGetDataLength(block))
                bytes.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: base) }
                }
                var frame = Data()
                while bytes.count > 4 {
                    let length = Int(bytes.bigEndian(UInt32.self))
                    frame += code + bytes.dropFirst(4).prefix(length)
                    bytes = Data(bytes.dropFirst(4 + length))
                }
                let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
                frames.append((frame, !(info?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)))
            }
        }
    }

    /// As the server sends it: size, setup, frames. `start` is the first one's
    /// time, in microseconds.
    func stream(requested: Bool = false, from start: Int = 0) -> Data {
        sizeMessage(requested: requested) + packet(config, flags: 1 << 62) + pictures(from: start)
    }

    func pictures(from start: Int) -> Data {
        frames.enumerated().reduce(into: Data()) { data, frame in
            data += packet(frame.element.data, flags: (frame.element.isKey ? 1 << 61 : 0) | UInt64(start + frame.offset * 16_667))
        }
    }

    func sizeMessage(requested: Bool) -> Data {
        var data = Data()
        data.appendBigEndian(UInt32(1) << 31 | (requested ? 1 : 0))
        data.appendBigEndian(UInt32(width))
        data.appendBigEndian(UInt32(height))
        return data
    }

    func packet(_ body: Data, flags: UInt64) -> Data {
        var data = Data()
        data.appendBigEndian(flags)
        data.appendBigEndian(UInt32(body.count))
        return data + body
    }
}

struct VideoTests {
    @Test func startCodes() {
        let data = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5, 0, 0, 3, 1])
        #expect(AnnexB.units(in: data) == [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 4, 5, 0, 0, 3, 1])])
        #expect(hex(AnnexB.lengthPrefixed(data)) == "00000003" + "670102" + "00000002" + "6803" + "00000007" + "65040500000301")
        #expect(AnnexB.units(in: Data()).isEmpty)
        #expect(AnnexB.units(in: Data([1, 2, 3, 4, 5])).isEmpty)
        #expect(AnnexB.units(in: Data([0, 0, 1])).isEmpty)
    }

    @Test func setupUnits() {
        #expect(VideoDecoder.parameterSets([Data([0x67, 1]), Data([0x68]), Data([0x65]), Data()], codec: .h264) == [Data([0x67, 1]), Data([0x68])])
        // VPS, SPS, PPS, then a picture.
        #expect(VideoDecoder.parameterSets([Data([0x40, 1]), Data([0x42, 1]), Data([0x44, 1]), Data([0x26, 1])], codec: .h265).count == 3)
    }

    /// How bright the middle of a picture is. Decoders in hardware may keep
    /// pictures compressed in memory, so this looks at a plain copy.
    private func luma(_ decoded: CVPixelBuffer) -> Int {
        var transfer: VTPixelTransferSession?, copy: CVPixelBuffer?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer)
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(decoded), CVPixelBufferGetHeight(decoded),
                            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &copy)
        guard let transfer, let picture = copy,
              VTPixelTransferSessionTransferImage(transfer, from: decoded, to: picture) == noErr else { return -1 }
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard CVPixelBufferIsPlanar(picture), let base = CVPixelBufferGetBaseAddressOfPlane(picture, 0) else { return -1 }
        let offset = CVPixelBufferGetBytesPerRowOfPlane(picture, 0) * (CVPixelBufferGetHeight(picture) / 2) + CVPixelBufferGetWidth(picture) / 2
        return Int(base.load(fromByteOffset: offset, as: UInt8.self))
    }

    @Test func decodesWhatAPhoneSends() throws {
        let video = try SampleVideo(width: 320, height: 640, count: 8)
        var pictures: [(width: Int, height: Int, luma: Int)] = []
        let decoder = VideoDecoder(codec: .h264) { picture in
            pictures.append((CVPixelBufferGetWidth(picture), CVPixelBufferGetHeight(picture), luma(picture)))
        }
        let source = ReceivedBytes(video.stream())
        while let event = try? ScrcpyStream.next(from: source) {
            if case .packet(let packet) = event { #expect(decoder.decode(packet)) }
        }
        #expect(pictures.count == 8)
        #expect(pictures.allSatisfy { $0.width == 320 && $0.height == 640 })
        for (index, picture) in pictures.enumerated() {
            #expect(abs(picture.luma - Int(SampleVideo.luma(index))) < 12, "picture \(index)")
        }
    }

    /// Nothing can be drawn from the middle of a video, and that isn't an error.
    @Test func waitsForACompletePicture() throws {
        let video = try SampleVideo(width: 320, height: 240, count: 4)
        var count = 0
        let decoder = VideoDecoder(codec: .h264) { _ in count += 1 }
        func packet(_ index: Int) -> MediaPacket {
            MediaPacket(data: video.frames[index].data, time: UInt64(index * 16_667), isConfig: false, isKeyFrame: video.frames[index].isKey)
        }
        #expect(decoder.decode(MediaPacket(data: video.config, time: 0, isConfig: true, isKeyFrame: false)))
        #expect(decoder.decode(packet(2)))
        #expect(count == 0)
        #expect(decoder.decode(packet(0)))
        #expect(decoder.decode(packet(1)))
        #expect(count == 2)
    }

    /// Pictures of a window that nobody saw were left out.
    @Test func goesOnWithTheNextCompletePicture() throws {
        let video = try SampleVideo(width: 320, height: 240, count: 3)
        var count = 0
        let decoder = VideoDecoder(codec: .h264) { _ in count += 1 }
        func packet(_ index: Int) -> MediaPacket {
            MediaPacket(data: video.frames[index].data, time: UInt64(index * 16_667), isConfig: false, isKeyFrame: video.frames[index].isKey)
        }
        #expect(decoder.decode(MediaPacket(data: video.config, time: 0, isConfig: true, isKeyFrame: false)))
        #expect(decoder.decode(packet(0)))
        #expect(count == 1)
        decoder.skip()
        #expect(decoder.decode(packet(2)))
        #expect(count == 1)
        #expect(decoder.decode(packet(0)))
        #expect(count == 2)
    }

    @Test func aNewSizeNeedsNoNewDecoder() throws {
        let small = try SampleVideo(width: 320, height: 240, count: 2), large = try SampleVideo(width: 640, height: 480, count: 2)
        var widths: [Int] = []
        let decoder = VideoDecoder(codec: .h264) { widths.append(CVPixelBufferGetWidth($0)) }
        let source = ReceivedBytes(small.stream() + large.stream(requested: true) + small.stream(requested: true))
        while let event = try? ScrcpyStream.next(from: source) {
            if case .packet(let packet) = event { #expect(decoder.decode(packet)) }
        }
        #expect(widths == [320, 320, 640, 640, 320, 320])
    }
}

struct SoundTests {
    private func samples(_ range: Range<Int>) -> [Float] { range.flatMap { [Float($0), -Float($0)] } }

    private func read(_ ring: SoundRing, _ frames: Int) -> (hasSound: Bool, left: [Float], right: [Float]) {
        var left = [Float](repeating: 9, count: frames), right = left
        let hasSound = left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in
                ring.read(left: left.baseAddress!, right: right.baseAddress!, frames: frames)
            }
        }
        return (hasSound, left, right)
    }

    @Test func collectsBeforePlaying() {
        let ring = SoundRing(delay: 0.01)   // 480 frames
        samples(1..<401).withUnsafeBufferPointer(ring.write)
        var out = read(ring, 256)
        #expect(!out.hasSound && out.left.allSatisfy { $0 == 0 })
        samples(401..<501).withUnsafeBufferPointer(ring.write)
        out = read(ring, 256)
        #expect(out.hasSound && out.left.first == 1 && out.left.last == 256 && out.right.last == -256)
        // The rest, then silence, and it collects anew.
        out = read(ring, 256)
        #expect(out.left[0] == 257 && out.left[243] == 500 && out.left[244] == 0)
        samples(501..<601).withUnsafeBufferPointer(ring.write)
        #expect(!read(ring, 64).hasSound)
    }

    @Test func skipsAheadWhenLate() {
        let ring = SoundRing(delay: 0.01)
        samples(0..<3000).withUnsafeBufferPointer(ring.write)
        #expect(read(ring, 10).left.first == Float(3000 - 480))
    }

    @Test func wrapsAround() {
        let ring = SoundRing(delay: 0.005)
        var next = 0
        for _ in 0..<400 {
            samples(next..<next + 441).withUnsafeBufferPointer(ring.write)
            next += 441
            let out = read(ring, 441)
            #expect(out.hasSound && out.left.last == Float(next - 1) && out.right.first == -Float(next - 441))
        }
    }

    @Test func rawSamples() {
        #expect(SoundDecoder.floats(fromLittleEndian16: Data([0, 0, 0xFF, 0x7F, 0, 0x80])) == [0, 32767.0 / 32768, -1])
        let ring = SoundRing(delay: 0.005)
        var data = Data()
        for _ in 0..<480 { data.append(contentsOf: [0, 0x40, 0, 0xC0]) }
        SoundDecoder(codec: .raw, ring: ring).decode(MediaPacket(data: data, time: 0, isConfig: false, isKeyFrame: false))
        let out = read(ring, 480)
        #expect(out.left.allSatisfy { $0 == 0.5 } && out.right.allSatisfy { $0 == -0.5 })
    }

    @Test func silenceIsNotHeard() {
        let ring = SoundRing(delay: 0.01)
        #expect(!ring.isHeard)
        [Float](repeating: 0.0001, count: 960).withUnsafeBufferPointer(ring.write)
        #expect(!ring.isHeard)
        [Float](repeating: 0.2, count: 960).withUnsafeBufferPointer(ring.write)
        #expect(ring.isHeard)
    }

    /// Mode and length are in an Opus packet's first five bits, and how many
    /// frames there are in the last two.
    @Test func lengthOfAnOpusPacket() {
        let packets: [([UInt8], Int?)] = [([0xFC], 960), ([0x81], 240), ([0x08], 960), ([0x60], 480), ([0x68], 960), ([0x18], 2880),
                                          ([0xEB, 0x03], 720), ([0xEB], nil), ([], nil)]
        for (bytes, frames) in packets { #expect(SoundDecoder.frames(inOpus: Data(bytes)) == frames, "\(bytes)") }
    }

    /// A tone, encoded the way phones do it.
    private func tone(as format: AudioFormatID, frames: Int) throws -> [Data] {
        let plain = try #require(AVAudioFormat(standardFormatWithSampleRate: SoundRing.rate, channels: 2))
        var description = AudioStreamBasicDescription(mSampleRate: SoundRing.rate, mFormatID: format, mFormatFlags: 0, mBytesPerPacket: 0,
                                                      mFramesPerPacket: UInt32(frames), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        let compressed = try #require(AVAudioFormat(streamDescription: &description))
        let encoder = try #require(AVAudioConverter(from: plain, to: compressed))
        let tone = try #require(AVAudioPCMBuffer(pcmFormat: plain, frameCapacity: 48_000))
        tone.frameLength = 48_000
        let channels = try #require(tone.floatChannelData)
        for frame in 0..<48_000 {
            let value = Float(sin(Double(frame) * 2 * .pi * 440 / SoundRing.rate) * 0.5)
            channels[0][frame] = value
            channels[1][frame] = value
        }
        let packets = AVAudioCompressedBuffer(format: compressed, packetCapacity: 64, maximumPacketSize: encoder.maximumOutputPacketSize)
        let feed = Feed(tone)
        var problem: NSError?
        encoder.convert(to: packets, error: &problem) { _, status in feed.next(status) }
        try #require(problem == nil && packets.packetCount > 30)
        let places = try #require(packets.packetDescriptions)
        return (0..<Int(packets.packetCount)).map { Data(bytes: packets.data + Int(places[$0].mStartOffset), count: Int(places[$0].mDataByteSize)) }
    }

    /// The same tone again, as it's played.
    @Test(arguments: [Domo.AudioCodec.aac, .opus])
    func compressedSound(codec: Domo.AudioCodec) throws {
        let frames = codec == .aac ? 1024 : 960
        let ring = SoundRing(delay: 0.03)
        let decoder = SoundDecoder(codec: codec, ring: ring)
        // "Low complexity, 48 kHz, stereo", and the start of Opus's own setup,
        // as MediaCodec sends them first.
        decoder.decode(MediaPacket(data: codec == .aac ? Data([0x11, 0x90]) : Data("OpusHead".utf8), time: 0, isConfig: true, isKeyFrame: false))
        var heard: [Float] = []
        for packet in try tone(as: codec == .aac ? kAudioFormatMPEG4AAC : kAudioFormatOpus, frames: frames) {
            decoder.decode(MediaPacket(data: packet, time: 0, isConfig: false, isKeyFrame: false))
            let out = read(ring, frames)
            if out.hasSound { heard += out.left }
        }
        // Without the first few, in which the encoder warms up.
        let steady = heard.dropFirst(8192).prefix(20_000)
        #expect(steady.count == 20_000)
        let loudness = (steady.reduce(0) { $0 + $1 * $1 } / Float(max(steady.count, 1))).squareRoot()
        #expect(abs(loudness - 0.354) < 0.03, "the tone came out at \(loudness)")
    }

    private final class Feed: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            defer { buffer = nil }
            status.pointee = buffer == nil ? .endOfStream : .haveData
            return buffer
        }
    }
}
