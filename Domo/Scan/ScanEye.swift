//
//  ScanEye.swift
//  Domo
//
//  Looks at the camera's pictures as they come: finds the page in them, and
//  picks the sharpest of a few when one is to be kept.
//

import CoreImage
import CoreVideo
import Foundation

nonisolated final class ScanEye: @unchecked Sendable {
    /// What there was in a picture.
    nonisolated struct Sight: Sendable {
        /// Of a page, in the upright picture.
        let corners: PageCorners?
        let print: PagePrint?
        /// In seconds since the Mac was started.
        let time: Double
    }

    /// Nobody changes a picture once it was decoded, so any thread may have it.
    private nonisolated struct Frame: @unchecked Sendable { let picture: CVPixelBuffer }

    /// Pictures being kept until there are enough to choose from.
    private nonisolated struct Collection {
        let id: UUID
        let count: Int
        var frames: [Frame] = []
        let whenDone: CheckedContinuation<[Frame], Never>
    }

    /// Seconds between two looks for a page.
    private static let pace = 0.12
    /// Seconds that a picture may take to come.
    private static let patience = 0.8

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "domo.scan.eye", qos: .userInitiated)
    private let onSight: @MainActor @Sendable (Sight) -> Void
    private var turns = 0
    private var looksForPages = false
    private var isBusy = false
    private var last = 0.0
    private var collection: Collection?

    init(onSight: @escaping @MainActor @Sendable (Sight) -> Void) { self.onSight = onSight }

    /// `turns` are the quarters clockwise that bring the pictures upright.
    func look(forPages looksForPages: Bool, turns: Int) {
        lock.withLock { (self.looksForPages, self.turns) = (looksForPages, turns) }
    }

    /// Takes the next picture. Called on the thread that decodes them, which
    /// mustn't wait for anything here.
    func see(_ picture: CVPixelBuffer) {
        let frame = Frame(picture: picture), now = ProcessInfo.processInfo.systemUptime
        let (done, quarters) = lock.withLock { () -> (Collection?, Int?) in
            var done: Collection?
            if var current = collection {
                current.frames.append(frame)
                collection = current.frames.count < current.count ? current : nil
                if collection == nil { done = current }
            }
            guard looksForPages, !isBusy, now - last >= Self.pace else { return (done, nil) }
            (isBusy, last) = (true, now)
            return (done, turns)
        }
        if let done { done.whenDone.resume(returning: done.frames) }
        guard let quarters else { return }
        queue.async { [self] in
            let corners = PageFinder.corners(in: frame.picture, turns: quarters)
            let print = corners.flatMap { PageFinder.print(of: $0, in: Self.upright(frame, quarters)) }
            lock.withLock { isBusy = false }
            let onSight = onSight, sight = Sight(corners: corners, print: print, time: now)
            Background.main { onSight(sight) }
        }
    }

    private static func upright(_ frame: Frame, _ turns: Int) -> CIImage {
        CIImage(cvPixelBuffer: frame.picture).oriented(PageFinder.orientation(turns))
    }

    // MARK: - Keeping one

    /// The sharpest of the next few pictures, upright: hands shake, and cameras
    /// focus. `spare` is for when no more come. Nil without any.
    func sharpest(of count: Int = 4, at corners: PageCorners?, spare: CVPixelBuffer?) async -> CIImage? {
        let turns = lock.withLock { self.turns }
        let frames = await collect(count) + [spare].compactMap { $0.map { Frame(picture: $0) } }
        return try? await Background.run { () -> CIImage? in
            let pictures = frames.map { Self.upright($0, turns) }
            guard pictures.count > 1 else { return pictures.first }
            let marks = pictures.map { PageFinder.sharpness(of: $0, at: corners) }
            return marks.indices.max { marks[$0] < marks[$1] }.map { pictures[$0] }
        }
    }

    private func collect(_ count: Int) async -> [Frame] {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            let earlier = lock.withLock { () -> Collection? in
                let earlier = collection
                collection = Collection(id: id, count: count, whenDone: continuation)
                return earlier
            }
            if let earlier { earlier.whenDone.resume(returning: earlier.frames) }
            // Not in its own queue, where the first look for a page takes long.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + Self.patience) { [self] in
                let late = lock.withLock { () -> Collection? in
                    guard let current = collection, current.id == id else { return nil }
                    collection = nil
                    return current
                }
                if let late { late.whenDone.resume(returning: late.frames) }
            }
        }
    }
}
