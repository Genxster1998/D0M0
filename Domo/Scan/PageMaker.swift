//
//  PageMaker.swift
//  Domo
//
//  Makes a page out of a photo of it: cut out, straightened, turned upright and
//  cleaned up. The photo stays, so that all of that can be changed later.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// What a page looks like in the end.
nonisolated enum PageLook: String, CaseIterable, Identifiable, Sendable {
    case color, gray, ink, original

    var id: Self { self }

    var title: String {
        switch self {
        case .color: "Color"
        case .gray: "Gray"
        case .ink: "Black & White"
        case .original: "Original"
        }
    }

    var symbol: String {
        switch self {
        case .color: "paintpalette"
        case .gray: "circle.lefthalf.filled"
        case .ink: "textformat"
        case .original: "photo"
        }
    }

    var help: String {
        switch self {
        case .color: "White paper without shadows, and the colors on it"
        case .gray: "White paper without shadows, in shades of gray"
        case .ink: "Only black and white, for text"
        case .original: "As the camera saw it"
        }
    }
}

/// A page or a photo: what the camera saw, and what to make of it.
nonisolated struct ScanPage: Identifiable, Equatable, Sendable {
    let id = UUID()
    var mode = ScanMode.document
    /// The camera's picture as a JPEG, turned like the view was.
    let photo: Data
    /// Of that, in pixels.
    let size: CGSize
    /// Where the page is in it. Nil for a photo, which stays whole.
    var corners: PageCorners?
    /// Clockwise, by quarters.
    var turns = 0
    /// Somebody looked which way up it is.
    var isTurnSure = true
    var look = PageLook.color
    /// See `PageCorners.pageSize`.
    var focus = PageCorners.usualFocus

    /// The photo is what never changes about a page.
    static func == (a: ScanPage, b: ScanPage) -> Bool { a.id == b.id && a.corners == b.corners && a.turns == b.turns && a.look == b.look }
}

/// The finished picture of a page.
nonisolated struct PageFace: Sendable {
    /// A JPEG, or a PNG if it has nothing but black and white in it.
    let data: Data
    let type: UTType
    /// In pixels.
    let size: CGSize
    let image: CGImage
    let thumbnail: CGImage
}

nonisolated enum PageMaker {
    // MARK: - From photo to page

    /// Makes a page of what the camera saw, cut out, and upright if there's a
    /// `way` to read it already. `outline` is where the page was a moment ago, if
    /// anywhere.
    static func page(from picture: CIImage, mode: ScanMode, outline: PageCorners?, look: PageLook, focus: CGFloat,
                     way: PageReader.Way? = PageReader.way) -> ScanPage? {
        guard let taken = photo(of: picture) else { return nil }
        var page = ScanPage(mode: mode, photo: taken.data, size: taken.size, look: look, focus: focus)
        guard mode == .document, let full = image(from: taken.data, .jpeg) else { return page }
        let found = PageFinder.corners(in: full)
        // Something else in the picture may look like a page too.
        let isTheSame = found.flatMap { found in outline.map { $0.distance(to: found) < 0.1 } } ?? true
        let corners = ((isTheSame ? found : nil) ?? outline).map { PageFinder.refined($0, in: full).inside } ?? .whole
        page.corners = corners
        if let way, let small = scaled(straightened(CIImage(cgImage: full), to: corners, focus: focus), side: 1600) { page.turns = PageReader.turns(for: small, by: way) }
        page.isTurnSure = way != nil
        return page
    }

    /// By how many quarters more it has to be turned. Waits until it can be read.
    static func turns(of face: PageFace) -> Int {
        scaled(CIImage(cgImage: face.image), side: 1600).map { PageReader.turns(for: $0, by: PageReader.prepare()) } ?? 0
    }

    /// No larger than `side` in either direction.
    private static func scaled(_ picture: CIImage, side: CGFloat) -> CGImage? {
        let scale = min(side / max(picture.extent.width, picture.extent.height), 1)
        let small = scale < 1 ? picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true) : picture
        return PageFinder.context.createCGImage(small, from: small.extent.integral)
    }

    /// All of a photo, turned like its page: to choose the corners on.
    static func upright(_ page: ScanPage, side: CGFloat = 2400) -> CGImage? {
        CIImage(data: page.photo).flatMap { scaled($0.oriented(PageFinder.orientation(page.turns)), side: side) }
    }

    /// For the clipboard: large enough to be read, and small enough for a
    /// message.
    static func copy(of face: PageFace, side: Int = 2400) -> Data? {
        if face.type == .png, max(face.size.width, face.size.height) <= CGFloat(side) { return face.data }
        return thumbnail(of: face.data, side: side).flatMap { encoded($0, as: .png, quality: 1) }
    }

    /// The camera's picture as a JPEG, and its size.
    static func photo(of picture: CIImage) -> (data: Data, size: CGSize)? {
        guard let image = PageFinder.context.createCGImage(picture, from: picture.extent.integral), let data = encoded(image, as: .jpeg, quality: 0.92) else { return nil }
        return (data, CGSize(width: image.width, height: image.height))
    }

    static func face(of page: ScanPage) -> PageFace? {
        guard let photo = CIImage(data: page.photo) else { return nil }
        let straight = page.corners.map { straightened(photo, to: $0, focus: page.focus) } ?? photo
        let upright = straight.oriented(PageFinder.orientation(page.turns))
        guard let picture = drawn(cleaned(upright, page.look), isGray: page.look == .gray || page.look == .ink) else { return nil }
        // JPEG would put a haze around letters that are only black.
        let type = page.look == .ink ? UTType.png : .jpeg
        guard let data = encoded(picture, as: type, quality: 0.82), let full = image(from: data, type), let small = thumbnail(of: data, side: 320) else { return nil }
        return PageFace(data: data, type: type, size: CGSize(width: picture.width, height: picture.height), image: full, thumbnail: small)
    }

    /// What lies between the corners, as if seen from straight above.
    static func straightened(_ photo: CIImage, to corners: PageCorners, focus: CGFloat) -> CIImage {
        guard corners != .whole else { return photo }
        let frame = photo.extent
        func point(_ corner: CGPoint) -> CGPoint { CGPoint(x: frame.minX + corner.x * frame.width, y: frame.minY + (1 - corner.y) * frame.height) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = photo
        filter.topLeft = point(corners.topLeft)
        filter.topRight = point(corners.topRight)
        filter.bottomRight = point(corners.bottomRight)
        filter.bottomLeft = point(corners.bottomLeft)
        filter.crop = true
        guard let flat = filter.outputImage, flat.extent.width > 1, flat.extent.height > 1, !flat.extent.isInfinite else { return photo }
        let size = corners.pageSize(in: frame.size, focus: focus)
        // A hair less, so that no table shows at the edges: less than two
        // millimeters of A4.
        let trim = CGSize(width: (size.width * 0.008).rounded(), height: (size.height * 0.008).rounded())
        return flat
            .transformed(by: CGAffineTransform(translationX: -flat.extent.minX, y: -flat.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / flat.extent.width, y: size.height / flat.extent.height))
            .cropped(to: CGRect(origin: .zero, size: size).insetBy(dx: trim.width, dy: trim.height))
            .transformed(by: CGAffineTransform(translationX: -trim.width, y: -trim.height))
    }

    private static func cleaned(_ page: CIImage, _ look: PageLook) -> CIImage {
        guard look != .original else { return page }
        let enhancer = CIFilter.documentEnhancer()
        enhancer.inputImage = page
        enhancer.amount = 1
        let clean = (enhancer.outputImage ?? page).cropped(to: page.extent)
        guard look == .ink else { return clean }
        let gray = CIFilter.colorControls()
        gray.inputImage = clean
        gray.saturation = 0
        let ink = CIFilter.colorThresholdOtsu()
        ink.inputImage = (gray.outputImage ?? clean).cropped(to: page.extent)
        return (ink.outputImage ?? clean).cropped(to: page.extent)
    }

    private static func drawn(_ page: CIImage, isGray: Bool) -> CGImage? {
        guard let picture = PageFinder.context.createCGImage(page, from: page.extent.integral) else { return nil }
        guard isGray, let canvas = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return picture }
        canvas.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return canvas.makeImage() ?? picture
    }

    // MARK: - Pictures as data

    static func encoded(_ image: CGImage, as type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    /// Keeps the data as it is, which a PDF then does too.
    static func image(from data: Data, _ type: UTType) -> CGImage? {
        guard let source = CGDataProvider(data: data as CFData) else { return nil }
        return type == .png ? CGImage(pngDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            : CGImage(jpegDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// No side is longer than that.
    static func thumbnail(of data: Data, side: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }
}

/// A line of text on a page.
nonisolated struct PageLine: Equatable, Sendable {
    let text: String
    /// As shares of the page, from its top left.
    let frame: CGRect
}

/// Reads what's written on a page, on this Mac.
nonisolated enum PageReader {
    /// Virtual Macs lack the exact one. The quick one isn't good with small
    /// print and other alphabets, and can't tell what is upside down.
    nonisolated enum Way: CaseIterable, Sendable { case exact, quick }

    private static let lock = NSLock(), preparing = NSLock()
    nonisolated(unsafe) private static var best: Way?

    /// The best one here, once macOS is ready for it.
    static var way: Way? { lock.withLock { best } }

    /// Waits for that. It's a moment, but up to half a minute the first time
    /// after macOS was updated, and nothing can be read meanwhile, not even the
    /// quick way.
    @discardableResult
    static func prepare() -> Way {
        // Everybody else waits for the first one.
        preparing.withLock {
            if let known = way { return known }
            let works = sample.map { !read($0, by: .exact).isEmpty } ?? false
            let found = works ? Way.exact : .quick
            lock.withLock { best = found }
            return found
        }
    }

    /// Something to read.
    private static var sample: CGImage? {
        guard let canvas = CGContext(data: nil, width: 400, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 400, height: 120))
        let font = CTFontCreateWithName("Helvetica" as CFString, 48, nil)
        let words = NSAttributedString(string: "Hello from here", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        canvas.textPosition = CGPoint(x: 30, y: 44)
        CTLineDraw(CTLineCreateWithAttributedString(words), canvas)
        return canvas.makeImage()
    }

    private static func read(_ image: CGImage, turned turns: Int = 0, by way: Way, isCorrected: Bool = false) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = way == .quick ? .fast : .accurate
        request.usesLanguageCorrection = isCorrected
        request.automaticallyDetectsLanguage = way == .exact
        do {
            try VNImageRequestHandler(cgImage: image, orientation: PageFinder.orientation(turns), options: [:]).perform([request])
        } catch {
            DomoLog("[Scan] Couldn't read a page: \(error.localizedDescription)")
        }
        return request.results ?? []
    }

    /// Waits for the best way, if there's none given.
    static func lines(in image: CGImage, by way: Way? = nil) -> [PageLine] {
        read(image, by: way ?? prepare(), isCorrected: true).compactMap { found in
            guard let best = found.topCandidates(1).first, !best.string.isEmpty else { return nil }
            let box = found.boundingBox
            return PageLine(text: best.string, frame: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
    }

    // MARK: - Which way up

    /// By how many quarters a page has to be turned clockwise to be read. 0 if
    /// there's too little text on it to tell.
    static func turns(for page: CGImage, by way: Way) -> Int {
        // The quick way finds out which way the lines run, but reads something
        // into letters that are upside down too.
        let quick: [Double] = (0..<4).map { side in read(page, turned: side, by: .quick).reduce(0.0) { $0 + weight(of: $1) } }
        let isOnItsSide = max(quick[1], quick[3]) > max(quick[0], quick[2]) * 1.5
        guard way == .exact else { return isOnItsSide ? (quick[3] > quick[1] ? 3 : 1) : 0 }
        // The exact way either doesn't make sense of those, or reads them right
        // and knows that they're upside down.
        var votes = [0.0, 0, 0, 0], sides = isOnItsSide ? [1, 3] : [0, 2]
        // Letters that the quick way doesn't know.
        if quick.allSatisfy({ $0 < 12 }) { sides = [0] }
        for side in sides {
            for line in read(page, turned: side, by: way) { votes[(side + quarters(of: line)) % 4] += weight(of: line) }
        }
        guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), votes[best] > 12, votes[best] > votes[0] * 1.5 else { return 0 }
        return best
    }

    /// How much could be read, and how surely.
    private static func weight(of line: VNRecognizedTextObservation) -> Double {
        guard let best = line.topCandidates(1).first, best.string.count > 2 else { return 0 }
        return Double(best.confidence) * Double(best.string.count)
    }

    /// By how many quarters a line has to be turned clockwise to run from left
    /// to right.
    private static func quarters(of line: VNRecognizedTextObservation) -> Int {
        // Lines are a lot longer than they're high, so it doesn't matter that
        // these are shares of the width and the height. Up is positive.
        let angle = atan2(line.topRight.y - line.topLeft.y, line.topRight.x - line.topLeft.x)
        return (Int((angle / (.pi / 2)).rounded()) + 4) % 4
    }
}
