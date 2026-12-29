//
//  RecorderTests.swift
//  DomoTests
//
//  Films of phone windows, and what's in the files.
//

import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import Domo

struct FilmTimeTests {
    /// The phone's clock says 100 s when the Mac's says 5100.
    @Test func theQuickestPacketTellsTheTime() {
        var clock = PhoneClock()
        // The first one took 300 ms, the next one 10.
        let first = clock.onMac(100_000_000, now: 5100.3), second = clock.onMac(101_000_000, now: 5101.01)
        #expect(abs(first - 5100.3) < 0.001 && abs(second - 5101.01) < 0.001)
        // What a stall held up still belongs to when it was sent.
        let late = clock.onMac(102_000_000, now: 5104), next = clock.onMac(104_000_000, now: 5104.02)
        #expect(abs(late - 5102.01) < 0.002 && abs(next - 5104.01) < 0.002)
    }

    @Test(arguments: [-0.0001, 0.0001])
    func clocksMayDrift(by rate: Double) {
        var clock = PhoneClock()
        var worst = 0.0
        for second in 0..<7200 {
            let now = Double(second), sent = UInt64((300 + now * (1 + rate)) * 1e6)
            worst = max(worst, abs(clock.onMac(sent, now: now + 0.01) - now))
        }
        #expect(worst < 0.02)
    }

    @Test func aPhoneMayRestartAndTheMacMaySleep() {
        var clock = PhoneClock()
        _ = clock.onMac(9_000_000_000, now: 500)
        let restarted = clock.onMac(20_000_000, now: 560)
        #expect(restarted == 560)
        // An hour passed on the phone, and none on the Mac.
        let slept = clock.onMac(3_620_000_000, now: 561)
        #expect(slept == 561)
    }

    @Test func soundIsMendedOnlyWhereItMatters() {
        var line = SoundLine()
        // A little early or late: one after the other.
        for piece in 0..<10 {
            let place = line.place(960, at: Double(piece) * 0.02 + (piece % 2 == 0 ? 0.015 : -0.015))
            #expect(place.silence == 0 && place.skipped == 0)
        }
        #expect(line.end == 9600)
        // Half a second is missing.
        let later = line.place(960, at: 0.7)
        #expect(later.silence == 24_000 && later.skipped == 0 && line.end == 34_560)
        // This was heard already, in part and altogether.
        let twice = line.place(4800, at: 0.67)
        #expect(twice.silence == 0 && twice.skipped == 2400 && line.end == 36_960)
        let old = line.place(960, at: 0.1)
        #expect(old.skipped == 960 && line.end == 36_960)
        let silence = line.fill(until: 1), none = line.fill(until: 0.5)
        #expect(silence == 48_000 - 36_960 && none == 0 && line.seconds == 1)
    }

    @Test func filmsAreAsLargeAsTheirPictures() {
        let phone = MovieFile.size(for: 1080, 2400), odd = MovieFile.size(for: 361, 801), huge = MovieFile.size(for: 5120, 2880)
        #expect(phone.width == 1080 && phone.height == 2400)
        #expect(odd.width == 360 && odd.height == 800)
        #expect(huge.width == 4096 && huge.height == 2304)
        #expect(MovieFile.share(of: (400, 800), filledBy: (800, 1600)) == 1)
        #expect(MovieFile.share(of: (400, 800), filledBy: (800, 400)) == 0.25)
    }
}

/// Films take as long as they are, so these run next to each other.
final class RecorderTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-films-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func recorder(hasSound: Bool = false) -> Recorder {
        let folder = folder
        return Recorder(hasSound: hasSound) { MirrorSettings.newFile(for: "Clock", type: "mp4", in: folder) }
    }

    /// The middle of the film's picture at a time, and its top edge, as shades of grey.
    private func greys(in film: AVURLAsset, at seconds: Double) async throws -> (middle: Int, top: Int) {
        let generator = AVAssetImageGenerator(asset: film)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let canvas = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        canvas.flush()
        return (Int(pixels[image.width * (image.height / 2) + image.width / 2]), Int(pixels[image.width * 4 + image.width / 2]))
    }

    @Test func picturesAndSoundGoTogether() async throws {
        let recorder = recorder(hasSound: true), listeners = SoundListeners()
        listeners.add(recorder)
        let dark = try SampleVideo.picture(width: 320, height: 640, luma: 60), bright = try SampleVideo.picture(width: 320, height: 640, luma: 200)
        let began = Date()
        recorder.add(dark)
        for step in 0..<48 {
            // The phone's clock started at another time. One second on, the
            // picture gets bright, and the sound loud.
            let sent = UInt64(8_000_000 + step * 33_333)
            recorder.add(step < 30 ? dark : bright, sent: sent)
            let tone = (0..<1600).flatMap { frame -> [Float] in
                let value = Float(sin(Double(step * 1600 + frame) * 2 * .pi * 440 / SoundRing.rate)) * (step < 30 ? 0.1 : 0.8)
                return [value, value]
            }
            tone.withUnsafeBufferPointer { listeners.take($0, sent: sent) }
            try await Task.sleep(for: .milliseconds(34))
        }
        let took = Date().timeIntervalSince(began)
        let result = await recorder.finish()
        #expect(result.problem == nil)
        let file = try #require(result.files.first)
        #expect(result.files.count == 1 && file.pathExtension == "mp4")

        let film = AVURLAsset(url: file)
        let seconds = try await film.load(.duration).seconds
        #expect(seconds > 1.5 && abs(seconds - took) < 0.4, "\(seconds) s of \(took)")
        let video = try #require(try await film.loadTracks(withMediaType: .video).first)
        let size = try await video.load(.naturalSize)
        #expect(size == CGSize(width: 320, height: 640))
        let before = try await greys(in: film, at: 0.7), after = try await greys(in: film, at: 1.3)
        #expect(before.middle < 90 && after.middle > 170, "\(before) and \(after)")

        let sound = try #require(try await film.loadTracks(withMediaType: .audio).first)
        let samples = try self.samples(of: sound, in: film)
        func loudness(_ from: Double, _ to: Double) -> Float {
            let part = samples[min(Int(from * 96_000), samples.count)..<min(Int(to * 96_000), samples.count)]
            return (part.reduce(0) { $0 + $1 * $1 } / Float(max(part.count, 1))).squareRoot()
        }
        #expect(abs(loudness(0.3, 0.8) - 0.071) < 0.02, "\(loudness(0.3, 0.8))")
        #expect(abs(loudness(1.15, 1.4) - 0.566) < 0.06, "\(loudness(1.15, 1.4))")
    }

    /// Interleaved.
    private func samples(of track: AVAssetTrack, in film: AVURLAsset) throws -> [Float] {
        let reader = try AVAssetReader(asset: film)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        try #require(reader.startReading())
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var part = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
            part.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: base) }
            }
            samples += part
        }
        return samples
    }

    /// A window that gets wider goes on in the same film, and a phone that is
    /// turned starts another one.
    @Test func otherShapesOfPictures() async throws {
        let recorder = recorder()
        recorder.add(try SampleVideo.picture(width: 320, height: 640, luma: 60))
        try await Task.sleep(for: .milliseconds(300))
        recorder.add(try SampleVideo.picture(width: 640, height: 960, luma: 200))
        try await Task.sleep(for: .milliseconds(400))
        recorder.add(try SampleVideo.picture(width: 640, height: 320, luma: 120))
        try await Task.sleep(for: .milliseconds(300))
        let result = await recorder.finish()
        #expect(result.problem == nil)
        try #require(result.files.count == 2)
        let films = result.files.map { AVURLAsset(url: $0) }
        var sizes: [CGSize] = []
        for film in films {
            let track = try #require(try await film.loadTracks(withMediaType: .video).first)
            sizes.append(try await track.load(.naturalSize))
        }
        #expect(sizes == [CGSize(width: 320, height: 640), CGSize(width: 640, height: 320)])
        let seconds = try await films[0].load(.duration).seconds, sounds = try await films[0].loadTracks(withMediaType: .audio)
        #expect(seconds > 0.6 && sounds.isEmpty)
        // 320 × 480 of it, between black.
        let wide = try await greys(in: films[0], at: 0.5)
        #expect(wide.middle > 170 && wide.top < 30, "\(wide)")
    }

    /// The phone sends nothing while nothing happens.
    @Test func aStillScreen() async throws {
        let recorder = recorder(hasSound: true)
        recorder.add(try SampleVideo.picture(width: 320, height: 640, luma: 200))
        try await Task.sleep(for: .milliseconds(2600))
        let result = await recorder.finish()
        let film = AVURLAsset(url: try #require(result.files.first, "\(result.problem ?? "no file")"))
        let seconds = try await film.load(.duration).seconds, last = try await greys(in: film, at: 2.3)
        #expect(seconds > 2.4 && last.middle > 170)
        let sound = try #require(try await film.loadTracks(withMediaType: .audio).first)
        let heard = try await sound.load(.timeRange).duration.seconds, samples = try samples(of: sound, in: film)
        #expect(heard > 2.2 && samples.allSatisfy { abs($0) < 0.001 })
    }

    @Test func aFolderThatIsGone() async throws {
        let folder = folder.appendingPathComponent("gone")
        let recorder = Recorder(hasSound: false) { folder.appendingPathComponent("film.mp4") }
        recorder.add(try SampleVideo.picture(width: 320, height: 640, luma: 60))
        let result = await recorder.finish()
        #expect(result.files.isEmpty && result.problem != nil)
    }
}
