//
//  ScanFile.swift
//  Domo
//
//  Scanned pages as files: one PDF whose text can be searched, or pictures.
//

import CoreGraphics
import CoreText
import Foundation
import UniformTypeIdentifiers

nonisolated enum ScanFormat: String, CaseIterable, Identifiable, Sendable {
    case pdf, jpeg, png

    var id: Self { self }
    var title: String { rawValue.uppercased() }
    var type: UTType {
        switch self {
        case .pdf: .pdf
        case .jpeg: .jpeg
        case .png: .png
        }
    }
    var ending: String { self == .jpeg ? "jpg" : rawValue }
}

nonisolated enum ScanFile {
    nonisolated struct Page: Sendable {
        let face: PageFace
        var lines: [PageLine] = []
    }

    nonisolated enum Failure: LocalizedError {
        case nothing
        case exists(String)

        var errorDescription: String? {
            switch self {
            case .nothing: "The pages couldn't be put into a file."
            case .exists(let name): "There's a file called “\(name)” already."
            }
        }
    }

    /// Writes the pages and returns the files: a single one, or a picture for
    /// each page, numbered. `place` is what a single one is called, and may be
    /// written over. The numbered ones only replace `old` ones.
    static func write(_ pages: [Page], as format: ScanFormat, to place: URL, replacing old: [URL] = []) throws -> [URL] {
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        if format == .pdf {
            guard let data = pdf(of: pages, title: place.deletingPathExtension().lastPathComponent) else { throw Failure.nothing }
            try data.write(to: place, options: .atomic)
            return [place]
        }
        let files = names(for: pages.count, at: place)
        if files.count > 1, let taken = files.first(where: { !old.contains($0) && FileManager.default.fileExists(atPath: $0.path) }) {
            throw Failure.exists(taken.lastPathComponent)
        }
        for (page, file) in zip(pages, files) {
            guard let data = picture(of: page.face, as: format) else { throw Failure.nothing }
            try data.write(to: file, options: .atomic)
        }
        return files
    }

    /// "Scan.jpg", or "Scan 1.jpg", "Scan 2.jpg" and so on.
    static func names(for count: Int, at place: URL) -> [URL] {
        guard count > 1 else { return [place] }
        let folder = place.deletingLastPathComponent(), name = place.deletingPathExtension().lastPathComponent, ending = place.pathExtension
        return (1...count).map { folder.appendingPathComponent("\(name) \($0)").appendingPathExtension(ending) }
    }

    static func picture(of face: PageFace, as format: ScanFormat) -> Data? {
        face.type == format.type ? face.data : PageMaker.encoded(face.image, as: format.type, quality: 0.9)
    }

    // MARK: - PDF

    /// Each page as its picture, with the text that was read on it behind that:
    /// invisible, but there to be found, selected and copied.
    static func pdf(of pages: [Page], title: String) -> Data? {
        let data = NSMutableData()
        guard !pages.isEmpty, let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Domo"] as CFDictionary) else { return nil }
        for page in pages {
            var box = CGRect(origin: .zero, size: paper(for: page.face.size))
            context.beginPage(mediaBox: &box)
            context.interpolationQuality = .high
            context.draw(page.face.image, in: box)
            for line in page.lines { write(line, on: box, in: context) }
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A page's size in points. Letter and Legal are as large as the real ones,
    /// and everything else is as long as A4.
    static func paper(for pixels: CGSize) -> CGSize {
        let long = max(pixels.width, pixels.height), short = max(min(pixels.width, pixels.height), 1), ratio = long / short
        let length: CGFloat = abs(ratio - 11 / 8.5) < 0.02 ? 792 : abs(ratio - 14 / 8.5) < 0.02 ? 1008 : 842
        return CGSize(width: length * pixels.width / long, height: length * pixels.height / long)
    }

    private static func write(_ line: PageLine, on page: CGRect, in context: CGContext) {
        let frame = CGRect(x: line.frame.minX * page.width, y: (1 - line.frame.maxY) * page.height,
                           width: line.frame.width * page.width, height: line.frame.height * page.height)
        guard frame.width > 1, frame.height > 1 else { return }
        let font = CTFontCreateWithName("Helvetica" as CFString, frame.height * 0.8, nil)
        let text = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(text, nil, &descent, nil)
        guard width > 1 else { return }
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        // As wide as in the picture, whatever the letters there look like.
        context.translateBy(x: frame.minX, y: frame.minY + descent)
        context.scaleBy(x: frame.width / CGFloat(width), y: 1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(text, context)
        context.restoreGState()
    }
}
