//
//  PageFinder.swift
//  Domo
//
//  Looks for a page in the camera's pictures, on this Mac, with what macOS
//  brings along for that. Everything here takes a moment and can be called from
//  any thread.
//

import CoreImage
import CoreVideo
import Foundation
import ImageIO
import Vision

nonisolated enum PageFinder {
    /// Making one takes a while.
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// For a picture that has to be turned clockwise by quarters to be upright.
    static func orientation(_ turns: Int) -> CGImagePropertyOrientation {
        switch (turns % 4 + 4) % 4 {
        case 0: .up
        case 1: .right
        case 2: .down
        default: .left
        }
    }

    // MARK: - Corners

    /// The page in a picture, if there's one. The corners are those in the
    /// upright picture.
    static func corners(in picture: CVPixelBuffer, turns: Int) -> PageCorners? {
        corners(with: VNImageRequestHandler(cvPixelBuffer: picture, orientation: orientation(turns), options: [:]))
    }

    static func corners(in image: CGImage) -> PageCorners? { corners(with: VNImageRequestHandler(cgImage: image, options: [:])) }

    private static func corners(with handler: VNImageRequestHandler) -> PageCorners? {
        let request = VNDetectDocumentSegmentationRequest()
        do {
            try handler.perform([request])
        } catch {
            // Not every Mac runs the model behind that.
            return rectangles(with: handler, atMost: 1).first
        }
        guard let found = request.results?.first, found.confidence > 0.6 else { return nil }
        return usable(found)
    }

    /// Whatever has four straight sides, the clearest first.
    private static func rectangles(with handler: VNImageRequestHandler, atMost count: Int) -> [PageCorners] {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.25
        request.maximumAspectRatio = 1
        request.minimumSize = 0.25
        request.quadratureTolerance = 40
        request.minimumConfidence = 0.5
        request.maximumObservations = count
        try? handler.perform([request])
        return (request.results ?? []).compactMap(usable)
    }

    private static func usable(_ found: VNRectangleObservation) -> PageCorners? {
        // Vision counts from the bottom.
        let points = [found.topLeft, found.topRight, found.bottomRight, found.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
        guard let corners = PageCorners(points), corners.isConvex, corners.area > 0.05 else { return nil }
        return corners
    }

    /// The same corners, but exactly: where the page's edges meet, if they can
    /// be found close by.
    static func refined(_ corners: PageCorners, in image: CGImage) -> PageCorners {
        let all = rectangles(with: VNImageRequestHandler(cgImage: image, options: [:]), atMost: 10)
        guard let nearest = all.min(by: { $0.distance(to: corners) < $1.distance(to: corners) }), nearest.distance(to: corners) < 0.025 else { return corners }
        return nearest
    }

    // MARK: - What a picture is like

    /// A small gray version, row by row from the top.
    static func grays(of image: CIImage, width: Int, height: Int) -> [UInt8]? {
        let frame = image.extent
        guard !frame.isInfinite, frame.width >= 1, frame.height >= 1 else { return nil }
        // Every dot counts, or fine print would shimmer from picture to picture.
        let small = image.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / frame.width, y: CGFloat(height) / frame.height), highQualityDownsample: true)
        let box = CGRect(x: 0, y: 0, width: width, height: height)
        guard let picture = context.createCGImage(small, from: box) else { return nil }
        var grays = [UInt8](repeating: 0, count: width * height)
        let isDrawn = grays.withUnsafeMutableBytes { bytes -> Bool in
            guard let canvas = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            canvas.draw(picture, in: box)
            return true
        }
        return isDrawn ? grays : nil
    }

    /// What's on the page, without its margins, which all pages have.
    static func print(of corners: PageCorners, in image: CIImage) -> PagePrint? {
        let page = PageMaker.straightened(image, to: corners, focus: PageCorners.usualFocus)
        let middle = page.cropped(to: page.extent.insetBy(dx: page.extent.width * 0.1, dy: page.extent.height * 0.1))
        return grays(of: middle, width: PagePrint.side, height: PagePrint.side).flatMap { PagePrint($0) }
    }

    /// How much detail there is around the middle of a page: the more, the less
    /// it's blurred. Only good for comparing pictures of the same thing.
    static func sharpness(of image: CIImage, at corners: PageCorners?) -> Double {
        let frame = image.extent, page = corners ?? .whole
        let x = (0..<4).reduce(CGFloat(0)) { $0 + page[$1].x } / 4, y = (0..<4).reduce(CGFloat(0)) { $0 + page[$1].y } / 4
        let width = min(640, frame.width), height = min(640, frame.height)
        let part = CGRect(x: frame.minX + x * frame.width - width / 2, y: frame.minY + (1 - y) * frame.height - height / 2, width: width, height: height)
            .intersection(frame).integral
        let columns = Int(part.width), rows = Int(part.height)
        guard columns > 8, rows > 8, let picture = grays(of: image.cropped(to: part), width: columns, height: rows) else { return 0 }
        // How much each dot differs from those around it.
        var sum = 0.0, squares = 0.0
        picture.withUnsafeBufferPointer { dots in
            func dot(_ index: Int) -> Int { Int(dots[index]) }
            for row in 1..<(rows - 1) {
                for column in 1..<(columns - 1) {
                    let index = row * columns + column
                    let around: Int = dot(index - 1) + dot(index + 1) + dot(index - columns) + dot(index + columns)
                    let edge = Double(4 * dot(index) - around)
                    sum += edge
                    squares += edge * edge
                }
            }
        }
        let count = Double((rows - 2) * (columns - 2)), mean = sum / count
        return squares / count - mean * mean
    }
}
