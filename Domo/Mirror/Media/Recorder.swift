//
//  Recorder.swift
//  Domo
//
//  Films what a phone window shows. It takes the pictures after they were
//  decoded, and encodes them once more: that way a film can start at any
//  moment, and goes on through lost connections and changes of size.
//

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// The phone's clock in terms of this Mac's. How far they are apart isn't
/// known, and what the phone sends takes a while to get here, so the quickest
/// packet tells the most.
nonisolated struct PhoneClock {
    private var shortest: Double?
    private var last = 0.0

    /// When something happened on the phone, in seconds on this Mac's clock.
    /// `sent` is in microseconds on the phone's.
    mutating func onMac(_ sent: UInt64, now: Double) -> Double {
        let sent = Double(sent) / 1e6, delay = now - sent
        if let known = shortest, delay - known < 60 {
            // Let it creep up, as two clocks drift a little.
            shortest = min(known + max(now - last, 0) * 0.0002, delay)
        } else {
            // The first packet, or the phone restarted.
            shortest = delay
        }
        last = now
        return sent + (shortest ?? delay)
    }
}

/// Puts pieces of sound one after the other. Their times are never quite right,
/// and mending every little gap or overlap could be heard.
nonisolated struct SoundLine {
    /// In frames: 40 ms, which nobody notices between lips and voice.
    static let slack = 1920

    /// Where the next piece goes, in frames from the start.
    private(set) var end = 0

    var seconds: Double { Double(end) / SoundRing.rate }

    /// For a piece that belongs at `time`: the silence that goes in front of
    /// it, and how much of it comes too late and is left out. All in frames.
    mutating func place(_ count: Int, at time: Double) -> (silence: Int, skipped: Int) {
        let gap = Self.frame(at: time) - end
        let silence = gap > Self.slack ? gap : 0
        let skipped = gap < -Self.slack ? min(-gap, count) : 0
        end += silence + count - skipped
        return (silence, skipped)
    }

    /// Nothing is heard until `time`. Returns how much silence that takes.
    mutating func fill(until time: Double) -> Int {
        let silence = max(Self.frame(at: time) - end, 0)
        end += silence
        return silence
    }

    private static func frame(at time: Double) -> Int { Int((time * SoundRing.rate).rounded()) }
}

/// One file with a film in it. Used from one queue. Times are in seconds from
/// its start.
nonisolated final class MovieFile {
    nonisolated struct Failure: LocalizedError {
        var errorDescription: String? { "This Mac can't make a film of that size." }
    }

    let url: URL
    let width: Int
    let height: Int
    /// The time of the newest picture in it.
    private(set) var end = -1.0
    /// Up to when there is sound; nil in a silent film.
    var soundEnd: Double? { sound == nil ? nil : line.seconds }

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let pictures: AVAssetWriterInputPixelBufferAdaptor
    private let sound: AVAssetWriterInput?
    private let soundFormat: CMAudioFormatDescription?
    private var scaler: VTPixelTransferSession?
    private var newest: CVPixelBuffer?
    private var line = SoundLine()
    /// Sound in its place that has yet to go to the file, and how many frames
    /// went there before.
    private var waiting: [Float] = []
    private var written = 0

    init(_ url: URL, width: Int, height: Int, hasSound: Bool) throws {
        self.url = url
        let size = Self.size(for: width, height)
        self.width = size.width
        self.height = size.height
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let look: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: min(max(size.width * size.height * 6, 3_000_000), 24_000_000),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ]
        guard writer.canApply(outputSettings: look, forMediaType: .video) else { throw Failure() }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: look)
        video.expectsMediaDataInRealTime = true
        pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: size.width,
            kCVPixelBufferHeightKey as String: size.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])

        if hasSound, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SoundRing.rate,
                                                channels: AVAudioChannelCount(SoundRing.channels), interleaved: true) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: SoundRing.rate,
                AVNumberOfChannelsKey: SoundRing.channels, AVEncoderBitRateKey: 160_000,
            ])
            input.expectsMediaDataInRealTime = true
            sound = input
            soundFormat = format.formatDescription
        } else {
            sound = nil
            soundFormat = nil
        }

        for input in [video, sound].compactMap({ $0 }) {
            guard writer.canAdd(input) else { throw Failure() }
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? Failure() }
        writer.startSession(atSourceTime: .zero)
    }

    /// As large as the pictures, unless that's more than H.264 is made for.
    static func size(for width: Int, _ height: Int) -> (width: Int, height: Int) {
        let scale = min(1, 4096 / Double(max(width, height)), (4096 * 2304 / Double(width * height)).squareRoot())
        // Encoders want even numbers.
        func length(_ pixels: Int) -> Int { max(Int(Double(pixels) * scale / 2) * 2, 2) }
        return (length(width), length(height))
    }

    /// How much of the film a picture of another shape fills.
    static func share(of film: (width: Int, height: Int), filledBy picture: (width: Int, height: Int)) -> Double {
        let across = Double(film.width) / Double(picture.width), down = Double(film.height) / Double(picture.height)
        return min(across, down) / max(across, down)
    }

    var problem: String { writer.error?.localizedDescription ?? "The file couldn't be written." }

    // MARK: - Pictures

    /// False once the file can't go on, because the disk is full say.
    func add(_ picture: CVPixelBuffer, at time: Double) -> Bool {
        newest = picture
        guard writer.status == .writing else { return false }
        // When the encoder can't keep up, a later picture will do.
        guard video.isReadyForMoreMediaData, let picture = fitted(picture) else { return true }
        let time = max(time, end + 0.001, 0)
        guard pictures.append(picture, withPresentationTime: Self.time(time)) else { return false }
        end = time
        return true
    }

    /// Nothing moved until then.
    func hold(until time: Double) -> Bool {
        guard let newest else { return true }
        return add(newest, at: time)
    }

    /// Pictures of another size are scaled, with black next to them if they
    /// have another shape too.
    private func fitted(_ picture: CVPixelBuffer) -> CVPixelBuffer? {
        if CVPixelBufferGetWidth(picture) == width, CVPixelBufferGetHeight(picture) == height { return picture }
        if scaler == nil {
            VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &scaler)
            if let scaler { VTSessionSetProperty(scaler, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox) }
        }
        guard let scaler, let pool = pictures.pixelBufferPool else { return nil }
        var fitted: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &fitted)
        guard let fitted, VTPixelTransferSessionTransferImage(scaler, from: picture, to: fitted) == noErr else { return nil }
        return fitted
    }

    // MARK: - Sound

    func add(_ samples: [Float], at time: Double) -> Bool {
        guard sound != nil else { return true }
        let place = line.place(samples.count / SoundRing.channels, at: time)
        waiting += repeatElement(0, count: place.silence * SoundRing.channels)
        waiting += samples.dropFirst(place.skipped * SoundRing.channels)
        // Not every little packet by itself.
        return write(atLeast: 4800)
    }

    /// Nothing was heard until then.
    func addSilence(until time: Double) -> Bool {
        guard sound != nil else { return true }
        waiting += repeatElement(0, count: line.fill(until: time) * SoundRing.channels)
        return write(atLeast: 1)
    }

    private func write(atLeast frames: Int) -> Bool {
        guard writer.status == .writing else { return false }
        guard let sound, let soundFormat, waiting.count >= frames * SoundRing.channels, sound.isReadyForMoreMediaData,
              let sample = Self.sample(of: waiting, at: written, format: soundFormat) else { return true }
        guard sound.append(sample) else { return false }
        written += waiting.count / SoundRing.channels
        waiting.removeAll(keepingCapacity: true)
        return true
    }

    private static func sample(of samples: [Float], at frame: Int, format: CMAudioFormatDescription) -> CMSampleBuffer? {
        let size = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == noErr, let block else { return nil }
        let copied = samples.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return OSStatus(-1) }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: size)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: samples.count / SoundRing.channels,
            presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(SoundRing.rate)), packetDescriptions: nil,
            sampleBufferOut: &sample)
        return sample
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 90_000) }

    // MARK: - The end

    /// Tells what went wrong, or nil once the file is complete.
    func finish(at time: Double, completion: @escaping @Sendable (String?) -> Void) {
        let last = max(time, end + 0.02, 0.02)
        // What was there last stays until the end.
        if last - end > 0.05 { _ = hold(until: last - 0.02) }
        _ = addSilence(until: last)
        guard writer.status == .writing else {
            let problem = problem
            discard()
            return completion(problem)
        }
        writer.endSession(atSourceTime: Self.time(max(last, end + 0.001)))
        video.markAsFinished()
        sound?.markAsFinished()
        writer.finishWriting { [self] in
            if writer.status == .completed { return completion(nil) }
            try? FileManager.default.removeItem(at: url)
            completion(problem)
        }
    }

    /// Without its end, nothing can open the file.
    func discard() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Films a window until it's told to finish.
nonisolated final class Recorder: @unchecked Sendable {
    nonisolated struct Result: Sendable {
        /// Several when the picture was turned on its side meanwhile.
        var files: [URL] = []
        var problem: String?
    }

    /// Pictures and sound come from threads that mustn't wait for the disk.
    private let queue = DispatchQueue(label: "domo.recorder", qos: .userInitiated)
    private let saving = DispatchGroup()
    private let timer: DispatchSourceTimer
    private let hasSound: Bool
    private let nextFile: @Sendable () -> URL
    private let onFailure: @Sendable () -> Void

    // Used on the queue only.
    private var clock = PhoneClock()
    private var movie: MovieFile?
    private var start = 0.0
    private var result = Result()
    private var isOver = false

    /// `onFailure` is called when it ends by itself.
    init(hasSound: Bool, nextFile: @escaping @Sendable () -> URL, onFailure: @escaping @Sendable () -> Void = {}) {
        self.hasSound = hasSound
        self.nextFile = nextFile
        self.onFailure = onFailure
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.catchUp() }
        timer.resume()
    }

    deinit { timer.cancel() }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// `sent` is the phone's time for a picture, in microseconds. The one that
    /// is on show already when it starts comes without.
    func add(_ picture: CVPixelBuffer, sent: UInt64? = nil) {
        let now = Self.now
        queue.async { [self] in
            guard !isOver else { return }
            film(picture, at: sent.map { clock.onMac($0, now: now) } ?? now)
        }
    }

    /// Interleaved samples, and the phone's time for the first one.
    func add(_ samples: UnsafeBufferPointer<Float>, sent: UInt64) {
        guard hasSound else { return }
        let now = Self.now, samples = Array(samples)
        queue.async { [self] in
            guard !isOver else { return }
            let time = clock.onMac(sent, now: now)
            if let movie, !movie.add(samples, at: time - start) { fail(movie.problem) }
        }
    }

    private func film(_ picture: CVPixelBuffer, at time: Double) {
        let size = (width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        // On its side, it would be a stripe between two black bars.
        if let movie, MovieFile.share(of: (movie.width, movie.height), filledBy: size) < 0.5 { end(movie, at: time) }
        if movie == nil {
            do {
                movie = try MovieFile(nextFile(), width: size.width, height: size.height, hasSound: hasSound)
                start = time
            } catch { return fail(error.localizedDescription) }
        }
        if let movie, !movie.add(picture, at: time - start) { fail(movie.problem) }
    }

    /// The phone sends no pictures while nothing moves, and maybe no sound
    /// while nothing is heard. The file wants both all the time.
    private func catchUp() {
        guard !isOver, let movie else { return }
        let now = Self.now - start
        // Not up to this moment, as something may be on its way.
        var isFine = now - movie.end < 1 || movie.hold(until: now - 0.5)
        if isFine, let sound = movie.soundEnd, now - sound > 1.5 { isFine = movie.addSilence(until: now - 1) }
        if !isFine { fail(movie.problem) }
    }

    private func fail(_ problem: String) {
        DomoLog("[Mirror] The recording stopped: \(problem)")
        isOver = true
        result.problem = problem
        movie?.discard()
        movie = nil
        onFailure()
    }

    private func end(_ movie: MovieFile, at time: Double) {
        self.movie = nil
        let url = movie.url
        saving.enter()
        movie.finish(at: time - start) { [self] problem in
            queue.async { [self] in
                if let problem { result.problem = problem } else { result.files.append(url) }
                saving.leave()
            }
        }
    }

    /// Ends the film, and waits until all of it is on the disk.
    func finish() async -> Result {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                timer.cancel()
                isOver = true
                if let movie { end(movie, at: Self.now) }
                saving.notify(queue: queue) { [self] in continuation.resume(returning: result) }
            }
        }
    }
}

/// Who gets the phone's sound besides the Mac's speakers.
nonisolated final class SoundListeners: @unchecked Sendable {
    private let lock = NSLock()
    private var recorders: [Recorder] = []

    func add(_ recorder: Recorder) { lock.withLock { recorders.append(recorder) } }
    func remove(_ recorder: Recorder) { lock.withLock { recorders.removeAll { $0 === recorder } } }

    /// Interleaved samples, and the phone's time for the first one.
    func take(_ samples: UnsafeBufferPointer<Float>, sent: UInt64) {
        for recorder in lock.withLock({ recorders }) { recorder.add(samples, sent: sent) }
    }
}
