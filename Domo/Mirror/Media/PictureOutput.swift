//
//  PictureOutput.swift
//  Domo
//
//  Shows pictures the moment they are decoded, and keeps the newest one for
//  screenshots and for the still that stands in while a window reconnects.
//

import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import QuartzCore

nonisolated final class PictureOutput: @unchecked Sendable {
    @MainActor let layer: AVSampleBufferDisplayLayer
    private let renderer: AVSampleBufferVideoRenderer
    private let lock = NSLock()
    private var newest: CVPixelBuffer?
    private var format: CMVideoFormatDescription?
    private var recorder: Recorder?
    private var viewer: (@Sendable (CVPixelBuffer) -> Void)?
    private var held = 0.0
    /// The Mac's clock less the phone's, going by the quickest picture.
    private var offset: Double?

    /// Seconds that pictures are held back, to show them as evenly as they were
    /// made however unevenly they come.
    var delay: Double {
        get { lock.withLock { held } }
        set { lock.withLock { (held, offset) = (newValue, nil) } }
    }

    @MainActor init() {
        layer = AVSampleBufferDisplayLayer()
        renderer = layer.sampleBufferRenderer
        layer.videoGravity = .resize
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.preventsDisplaySleepDuringVideoPlayback = false
        // Nothing here should fade or slide by itself.
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull(), "sublayers": NSNull()]
    }

    /// `sent` is the phone's time for a new picture.
    func show(_ picture: CVPixelBuffer, sent: UInt64? = nil) {
        let (sample, recorder, viewer) = lock.withLock { () -> (CMSampleBuffer?, Recorder?, (@Sendable (CVPixelBuffer) -> Void)?) in
            newest = picture
            return (self.sample(of: picture, at: moment(for: sent)), self.recorder, self.viewer)
        }
        if let sent {
            recorder?.add(picture, sent: sent)
            viewer?(picture)
        }
        guard let sample else { return }
        // A renderer that failed, or lost its pictures while the Mac slept,
        // takes nothing new before it's flushed.
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
    }

    /// Shows the newest picture again, after the layer was moved or flushed.
    func refresh() {
        if let picture = lock.withLock({ newest }) { show(picture) }
    }

    var picture: CVPixelBuffer? { lock.withLock { newest } }

    /// Hands every new picture to somebody else too, on the thread that decodes
    /// them; nil ends that.
    func watch(with viewer: (@Sendable (CVPixelBuffer) -> Void)?) { lock.withLock { self.viewer = viewer } }

    /// Films everything it shows from now on, starting with what's there; nil
    /// ends that.
    func film(with recorder: Recorder?) {
        lock.withLock {
            self.recorder = recorder
            if let newest { recorder?.add(newest) }
        }
    }

    /// When to show a picture; nil for now. Call with the lock held.
    private func moment(for sent: UInt64?) -> CMTime? {
        guard held > 0, let sent else { return nil }
        let clock = CMClockGetHostTimeClock(), now = CMClockGetTime(clock).seconds, made = Double(sent) / 1e6
        // Two clocks drift apart a little.
        let offset = min(offset.map { $0 + 0.0005 } ?? .infinity, now - made)
        self.offset = offset
        let moment = made + offset + held
        return moment > now ? CMTime(seconds: moment, preferredTimescale: 1_000_000) : nil
    }

    /// Call with the lock held.
    private func sample(of picture: CVPixelBuffer, at moment: CMTime?) -> CMSampleBuffer? {
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: picture) }) ?? true {
            format = nil
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: picture, formatDescriptionOut: &format)
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: moment ?? CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: picture, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        if moment == nil, let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let attachments = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(attachments, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    /// The newest picture as an image, at its full size or no larger than `limit` pixels.
    func image(limit: CGFloat? = nil) -> CGImage? {
        guard let picture = lock.withLock({ newest }) else { return nil }
        var image = CIImage(cvPixelBuffer: picture)
        if let limit {
            let scale = limit / max(image.extent.width, image.extent.height)
            if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        }
        return Self.context.createCGImage(image, from: image.extent.integral)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
}
