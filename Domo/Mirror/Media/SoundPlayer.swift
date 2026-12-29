//
//  SoundPlayer.swift
//  Domo
//
//  Plays the phone's sound on this Mac: packets go into a ring buffer, and the
//  Mac's audio thread takes them out a little later, so a hiccup on the network
//  doesn't turn into a gap.
//

import AVFoundation
import Foundation
import Synchronization

/// Samples on their way from the network thread to the audio thread, without
/// locks, as the audio thread must never wait. One writer, one reader.
nonisolated final class SoundRing: @unchecked Sendable {
    static let rate = 48_000.0
    static let channels = 2

    /// In frames (a left and a right sample). A power of two.
    private let capacity = 1 << 16
    private let samples: UnsafeMutablePointer<Float>
    private let written = Atomic<Int>(0)
    private let played = Atomic<Int>(0)
    /// How much to collect before playing, and how much is too far behind.
    private let start: Int
    private let limit: Int
    private var isPlaying = false   // reader only
    /// When something other than silence came last, in seconds the Mac is up.
    private let heard = Atomic<Int>(-1000)

    init(delay: TimeInterval = 0.06) {
        samples = .allocate(capacity: capacity * Self.channels)
        samples.initialize(repeating: 0, count: capacity * Self.channels)
        start = min(Int(delay * Self.rate), capacity / 2)
        limit = min(start * 4, capacity * 3 / 4)
    }

    deinit { samples.deallocate() }

    private static var now: Int { Int(ProcessInfo.processInfo.systemUptime) }
    /// Whether there was more than silence in the last few seconds.
    var isHeard: Bool { Self.now - heard.load(ordering: .relaxed) < 6 }

    /// Interleaved samples from the phone.
    func write(_ source: UnsafeBufferPointer<Float>) {
        let frames = source.count / Self.channels
        let end = written.load(ordering: .relaxed)
        // Nobody is playing: keep the room for what comes next.
        guard end - played.load(ordering: .acquiring) + frames <= capacity else { return }
        var peak: Float = 0
        for frame in 0..<frames {
            let slot = (end + frame) & (capacity - 1)
            for channel in 0..<Self.channels {
                let sample = source[frame * Self.channels + channel]
                samples[slot * Self.channels + channel] = sample
                peak = max(peak, abs(sample))
            }
        }
        written.store(end + frames, ordering: .releasing)
        if peak > 0.002 { heard.store(Self.now, ordering: .relaxed) }
    }

    /// Fills one buffer per channel. Returns false when all of it is silence.
    func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) -> Bool {
        var from = played.load(ordering: .relaxed)
        let end = written.load(ordering: .acquiring)
        if !isPlaying, end - from >= start { isPlaying = true }
        // The Mac's clock and the phone's drift apart, and a stalled network
        // delivers late: skip ahead instead of lagging for good.
        if end - from > limit { from = end - start }

        let ready = isPlaying ? min(frames, end - from) : 0
        for frame in 0..<ready {
            let slot = (from + frame) & (capacity - 1)
            left[frame] = samples[slot * Self.channels]
            right[frame] = samples[slot * Self.channels + 1]
        }
        if ready < frames {
            (left + ready).update(repeating: 0, count: frames - ready)
            (right + ready).update(repeating: 0, count: frames - ready)
            isPlaying = false
        }
        played.store(from + ready, ordering: .releasing)
        return ready > 0
    }
}

/// Turns the phone's packets into samples. Used from one thread.
nonisolated final class SoundDecoder {
    private let codec: AudioCodec
    private let ring: SoundRing
    /// Who else gets the samples, with the phone's time for them.
    private let listeners: SoundListeners?
    private var converter: AVAudioConverter?
    /// How many samples per channel the converter expects in a packet.
    private var packetFrames = 0
    /// The packet the converter should take next.
    private var next: AVAudioCompressedBuffer?
    private let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SoundRing.rate,
                                       channels: AVAudioChannelCount(SoundRing.channels), interleaved: true)

    init(codec: AudioCodec, ring: SoundRing, listeners: SoundListeners? = nil) {
        self.codec = codec
        self.ring = ring
        self.listeners = listeners
    }

    func decode(_ packet: MediaPacket) {
        switch codec {
        case .raw:
            guard !packet.isConfig else { return }
            Self.floats(fromLittleEndian16: packet.data).withUnsafeBufferPointer { hand($0, sent: packet.time) }
        case .aac:
            if packet.isConfig { prepare(kAudioFormatMPEG4AAC, frames: 1024, cookie: Self.cookie(for: packet.data)) } else { convert(packet.data, sent: packet.time) }
        case .opus:
            // The setup says nothing that isn't in every packet as well.
            guard !packet.isConfig, let frames = Self.frames(inOpus: packet.data) else { return }
            if frames != packetFrames { prepare(kAudioFormatOpus, frames: frames) }
            convert(packet.data, sent: packet.time)
        }
    }

    private func hand(_ samples: UnsafeBufferPointer<Float>, sent: UInt64) {
        ring.write(samples)
        listeners?.take(samples, sent: sent)
    }

    static func floats(fromLittleEndian16 data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) / 32768 }
        }
    }

    private func prepare(_ format: AudioFormatID, frames: Int, cookie: Data? = nil) {
        var description = AudioStreamBasicDescription(
            mSampleRate: SoundRing.rate, mFormatID: format, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: UInt32(frames),
            mBytesPerFrame: 0, mChannelsPerFrame: UInt32(SoundRing.channels), mBitsPerChannel: 0, mReserved: 0)
        guard let output, let input = AVAudioFormat(streamDescription: &description) else { return }
        if let cookie { input.magicCookie = cookie }
        converter = AVAudioConverter(from: input, to: output)
        packetFrames = frames
    }

    /// Samples per channel in an Opus packet at 48 kHz, which its first byte
    /// tells (RFC 6716, section 3.1).
    static func frames(inOpus packet: Data) -> Int? {
        guard let first = packet.first else { return nil }
        let mode = Int(first >> 3)
        let length = switch mode {
        case 0..<12: [480, 960, 1920, 2880][mode % 4]
        case 12..<16: [480, 960][mode % 2]
        default: [120, 240, 480, 960][mode % 4]
        }
        let count = switch first & 3 {
        case 0: 1
        case 1, 2: 2
        default: packet.count > 1 ? Int(packet[packet.startIndex + 1] & 0x3F) : 0
        }
        return count > 0 ? length * count : nil
    }

    /// Apple's decoder wants the phone's two or so bytes of setup wrapped the
    /// way an MP4 file does it.
    static func cookie(for setup: Data) -> Data {
        func tag(_ id: UInt8, _ body: Data) -> Data { Data([id, 0x80, 0x80, 0x80, UInt8(body.count)]) + body }
        let decoder = tag(0x04, Data([0x40, 0x15]) + Data(count: 11) + tag(0x05, setup))
        return tag(0x03, Data(count: 3) + decoder + tag(0x06, Data([0x02])))
    }

    private func convert(_ packet: Data, sent: UInt64) {
        guard let converter, let output, !packet.isEmpty,
              let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(max(2 * packetFrames, 2048))) else { return }
        let compressed = AVAudioCompressedBuffer(format: converter.inputFormat, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            compressed.data.copyMemory(from: base, byteCount: packet.count)
        }
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))

        next = compressed
        var problem: NSError?
        converter.convert(to: result, error: &problem) { [self] _, status in
            guard let packet = next else {
                status.pointee = .noDataNow
                return nil
            }
            next = nil
            status.pointee = .haveData
            return packet
        }
        guard problem == nil, result.frameLength > 0, let samples = result.floatChannelData?[0] else { return }
        hand(UnsafeBufferPointer(start: samples, count: Int(result.frameLength) * SoundRing.channels), sent: sent)
    }
}

/// The Mac's side: an audio engine that plays the ring.
final class SoundPlayer {
    let ring: SoundRing
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?

    /// 0...1, for this app only.
    var volume: Float = 1 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    init(delay: TimeInterval) {
        ring = SoundRing(delay: delay)
    }

    func start() {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: SoundRing.rate, channels: AVAudioChannelCount(SoundRing.channels)) else { return }
        let source = Self.source(playing: ring, format: format)
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        run()
        // Headphones plugged in, another output picked: the engine stops itself.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.run() }
        }
    }

    /// Outside the main actor, as the audio thread runs the block.
    private nonisolated static func source(playing ring: SoundRing, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { isSilence, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2, let left = buffers[0].mData, let right = buffers[1].mData else { return noErr }
            let hasSound = ring.read(left: left.assumingMemoryBound(to: Float.self), right: right.assumingMemoryBound(to: Float.self),
                                     frames: Int(frames))
            isSilence.pointee = ObjCBool(!hasSound)
            return noErr
        }
    }

    private func run() {
        guard !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() } catch { DomoLog("[Mirror] The Mac's sound output didn't start: \(error.localizedDescription)") }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
    }
}
