//
//  ScanTests.swift
//  DomoTests
//
//  Scanning with the phone's camera: finding a page, making it look like one,
//  and saving it. Lines that start with [scan] tell how well that went.
//

import AppKit
import CoreImage
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Domo

// MARK: - Arithmetic

struct PageCornersTests {
    private let page = PageCorners(topLeft: CGPoint(x: 0.2, y: 0.1), topRight: CGPoint(x: 0.8, y: 0.15),
                                   bottomRight: CGPoint(x: 0.9, y: 0.9), bottomLeft: CGPoint(x: 0.1, y: 0.85))

    @Test func anyOrder() {
        let points = page.points
        for order in [[0, 1, 2, 3], [2, 0, 3, 1], [3, 2, 1, 0], [1, 3, 0, 2]] { #expect(PageCorners(order.map { points[$0] }) == page) }
        #expect(PageCorners(Array(points.prefix(3))) == nil)
    }

    @Test func turning() {
        #expect(page.turned(4) == page && page.turned(0) == page)
        #expect(page.turned(1).turned(-1).distance(to: page) < 1e-9)
        // What was at the bottom left comes to the top left.
        #expect(abs(page.turned(1).topLeft.x - 0.15) < 1e-9 && abs(page.turned(1).topLeft.y - 0.1) < 1e-9)
        #expect(PageCorners.whole.turned(1) == .whole)
        #expect(abs(page.turned(3).area - page.area) < 1e-9)
    }

    @Test func shape() {
        #expect(page.isConvex && PageCorners.whole.isConvex && abs(PageCorners.whole.area - 1) < 1e-9)
        var folded = page
        folded.topLeft = CGPoint(x: 0.7, y: 0.7)
        #expect(!folded.isConvex)
        var outside = page
        outside.topLeft.x = -0.2
        #expect(outside.inside.topLeft == CGPoint(x: 0, y: 0.1))
        #expect(page.moved(towards: .whole, by: 1).distance(to: .whole) < 1e-9 && page.moved(towards: .whole, by: 0) == page)
    }

    /// Whatever the slant, A4 comes out as A4, and an unusual shape as itself.
    @Test(arguments: [0.0, 15, 30, 42], [0.0, 12, -25])
    func sizeFromAbove(tilt: Double, spin: Double) {
        let picture = CGSize(width: 3000, height: 4000)
        let a4 = SamplePage.corners(tilt: tilt, spin: spin, distance: 420, in: picture).pageSize(in: picture)
        #expect(abs(a4.height / a4.width - SamplePage.ratio) < 0.002, "\(a4)")
        let odd = SamplePage.corners(tilt: tilt, spin: spin, distance: 420, paper: CGSize(width: 200, height: 236), in: picture).pageSize(in: picture)
        #expect(abs(odd.height / odd.width - 1.18) < 0.004, "\(odd)")
        // Zoomed in, the lens is longer.
        let near = SamplePage.corners(tilt: tilt, spin: spin, distance: 840, focus: 1.5, in: picture).pageSize(in: picture, focus: 1.5)
        #expect(abs(near.height / near.width - SamplePage.ratio) < 0.002, "\(near)")
    }
}

struct PageWatchTests {
    private let page = SamplePage.corners(tilt: 10, in: CGSize(width: 3000, height: 4000))
    private func print(_ seed: Int) -> PagePrint { PagePrint((0..<PagePrint.side * PagePrint.side).map { UInt8(($0 * seed * 7919 >> 3) & 0xFF) })! }

    /// Shows the same for a while, about eight times a second.
    private func hold(_ page: PageCorners?, _ print: PagePrint? = nil, for seconds: Double, in watch: inout PageWatch, at time: inout Double, shaking: CGFloat = 0) {
        for step in 0..<Int((seconds / 0.12).rounded()) {
            var corners = page
            corners?.topLeft.x += step % 2 == 0 ? shaking : -shaking
            watch.see(corners, print: print, at: time)
            time += 0.12
        }
    }

    @Test func prints() {
        #expect(print(3).likeness(to: print(3)) > 0.999)
        #expect(abs(print(3).likeness(to: print(5))) < 0.4)
        let empty = PagePrint([UInt8](repeating: 240, count: 1024))!
        #expect(empty.likeness(to: empty) == 1 && empty.likeness(to: print(3)) == 0)
        #expect(PagePrint([1, 2, 3]) == nil)
    }

    @Test func holdingStill() {
        var watch = PageWatch(), time = 100.0
        hold(page, for: 0.6, in: &watch, at: &time, shaking: 0.003)
        #expect(watch.progress > 0.3 && watch.progress < 1 && watch.corners != nil)
        hold(page, for: 0.6, in: &watch, at: &time, shaking: 0.003)
        #expect(watch.progress == 1)
        // A hand in between for a moment, then for longer.
        hold(nil, for: 0.3, in: &watch, at: &time)
        #expect(watch.corners != nil)
        hold(nil, for: 0.4, in: &watch, at: &time)
        #expect(watch.corners == nil && watch.progress == 0)
    }

    @Test func movingAndFillingThePicture() {
        var watch = PageWatch(), time = 0.0
        hold(page, for: 3, in: &watch, at: &time, shaking: 0.03)
        #expect(watch.progress < 0.5 && watch.corners != nil)
        hold(.whole, for: 3, in: &watch, at: &time)
        #expect(watch.progress == 0)
    }

    @Test func everyPageOnce() {
        var watch = PageWatch(), time = 0.0
        let first = print(3), second = print(5)
        hold(page, first, for: 1.2, in: &watch, at: &time)
        watch.took(first)
        #expect(watch.isDone && watch.progress == 0)
        hold(page, first, for: 3, in: &watch, at: &time)
        #expect(watch.isDone && watch.progress == 0)
        // Taken away and put back.
        hold(nil, for: 1, in: &watch, at: &time)
        #expect(!watch.isDone)
        hold(page, first, for: 2, in: &watch, at: &time)
        #expect(watch.isDone)
        // Another one on top of it.
        hold(page, second, for: 2, in: &watch, at: &time)
        #expect(watch.progress == 1)
        watch.took(second)
        // The next one beside it.
        var next = page
        for index in 0..<4 { next[index].x += 0.2 }
        hold(next, second, for: 1.5, in: &watch, at: &time)
        #expect(watch.progress == 1)
    }
}

// MARK: - Files

struct ScanFileTests {
    private func newFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func finished(_ page: SamplePage, look: PageLook = .original) throws -> PageFace {
        let photo = try #require(PageMaker.photo(of: CIImage(cgImage: try page.sheet())))
        return try #require(PageMaker.face(of: ScanPage(photo: photo.data, size: photo.size, look: look)))
    }

    @Test func paperSizes() {
        #expect(ScanFile.paper(for: CGSize(width: 2550, height: 3300)) == CGSize(width: 612, height: 792))
        #expect(ScanFile.paper(for: CGSize(width: 3300, height: 2550)) == CGSize(width: 792, height: 612))
        #expect(ScanFile.paper(for: CGSize(width: 2550, height: 4200)) == CGSize(width: 612, height: 1008))
        let a4 = ScanFile.paper(for: CGSize(width: 2100, height: 2970))
        #expect(a4.height == 842 && abs(a4.width - 595.3) < 0.5)
    }

    /// The text goes where the picture has it, and is found there.
    @Test func searchablePDF() throws {
        let face = try finished(.agreement)
        let line = PageLine(text: "Rental Agreement", frame: CGRect(x: 0.1, y: 0.14, width: 0.6, height: 0.05))
        let data = try #require(ScanFile.pdf(of: [.init(face: face, lines: [line]), .init(face: face)], title: "Test"))
        let file = try #require(PDFDocument(data: data))
        #expect(file.pageCount == 2 && file.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Test")
        #expect(file.page(at: 0)?.string?.contains("Rental Agreement") == true && file.page(at: 1)?.string?.contains("Rental") != true)
        let found = try #require(file.findString("Agreement", withOptions: .caseInsensitive).first), page = try #require(file.page(at: 0))
        let box = page.bounds(for: .mediaBox), place = found.bounds(for: page)
        #expect(abs(place.maxX - box.width * 0.7) < 12 && place.midX > box.width * 0.4, "\(place)")
        #expect(abs(place.midY - box.height * 0.835) < box.height * 0.03, "\(place)")
        // No larger than the pictures in it.
        #expect(data.count < face.data.count * 2 + 40_000)
        #expect(ScanFile.pdf(of: [], title: "") == nil)
    }

    @Test func pictures() throws {
        let folder = try newFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pages = [ScanFile.Page(face: try finished(.agreement)), ScanFile.Page(face: try finished(.menu, look: .ink))]
        let place = folder.appendingPathComponent("Scan.png")
        let one = try ScanFile.write([pages[0]], as: .png, to: place), two = try ScanFile.write(pages, as: .png, to: place)
        #expect(one == [place])
        #expect(two.map(\.lastPathComponent) == ["Scan 1.png", "Scan 2.png"])
        for file in two {
            let type = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceGetType($0) } as String?
            #expect(type == UTType.png.identifier)
        }
        // Not over what somebody else put there, but over its own.
        #expect(throws: ScanFile.Failure.self) { try ScanFile.write(pages, as: .png, to: place) }
        let again = try ScanFile.write(pages, as: .png, to: place, replacing: two)
        #expect(again == two)
    }

    /// Nothing but black and white is a small file.
    @Test func looks() throws {
        let color = try finished(.menu, look: .color), gray = try finished(.menu, look: .gray), ink = try finished(.menu, look: .ink)
        #expect(color.type == .jpeg && gray.type == .jpeg && ink.type == .png)
        #expect(gray.image.colorSpace?.model == .monochrome && ink.image.colorSpace?.model == .monochrome && color.image.colorSpace?.model == .rgb)
        #expect(ink.data.count < color.data.count)
        #expect(max(color.thumbnail.width, color.thumbnail.height) == 320)
        #expect(PageMaker.copy(of: color)?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
    }
}

// MARK: - Seeing

@Suite(.serialized)
struct PageFinderTests {
    private let size = CGSize(width: 3000, height: 4000)

    /// In what the camera sends, and exactly in the photo.
    @Test(arguments: [(0.0, 0.0), (20, 8), (32, -14)])
    func findsAPage(tilt: Double, spin: Double) throws {
        let corners = SamplePage.corners(tilt: tilt, spin: spin, distance: 400, in: size), photo = try SamplePage.agreement.photo(at: corners, size: size)
        let start = Date()
        let seen = PageFinder.corners(in: try SamplePage.picture(of: photo), turns: 1), time = Date().timeIntervalSince(start)
        let taken = try #require(PageMaker.photo(of: photo)), image = try #require(PageMaker.image(from: taken.data, .jpeg))
        let found = PageFinder.corners(in: image), exact = found.map { PageFinder.refined($0, in: image) }
        print("[scan] tilt \(tilt) spin \(spin): off by \(seen?.distance(to: corners) ?? -1) in the picture, \(found?.distance(to: corners) ?? -1) in the photo, "
            + "\(exact?.distance(to: corners) ?? -1) refined; \(Int(time * 1000)) ms")
        #expect(seen.map { $0.distance(to: corners) < 0.04 } == true)
        #expect(exact.map { $0.distance(to: corners) < 0.025 } == true)
        let table = try SamplePage.picture(of: SamplePage.table(size: size))
        #expect(PageFinder.corners(in: table, turns: 1) == nil)
    }

    /// From any side, the page ends up upright, in the shape it really has, and
    /// can be read.
    @Test(arguments: 0..<4)
    func makesAPage(turns: Int) throws {
        let corners = SamplePage.corners(tilt: 22, spin: 6, distance: 400, in: size)
        let photo = try SamplePage.agreement.photo(at: corners, size: size).oriented(PageFinder.orientation(turns)), way = PageReader.prepare(), start = Date()
        let page = try #require(PageMaker.page(from: photo, mode: .document, outline: corners.turned(turns), look: .color, focus: PageCorners.usualFocus))
        let face = try #require(PageMaker.face(of: page)), made = Date().timeIntervalSince(start)
        let lines = PageReader.lines(in: face.image), read = Date().timeIntervalSince(start) - made
        print("[scan] turned by \(turns): \(page.turns), \(Int(face.size.width))x\(Int(face.size.height)), made in \(Int(made * 1000)) ms, read in \(Int(read * 1000)) ms: "
            + lines.map(\.text).joined(separator: " | "))
        #expect(abs(face.size.height / face.size.width - SamplePage.ratio) < 0.02, "\(face.size)")
        let isUpright = page.turns == (4 - turns) % 4
        if way == .quick {
            // Which can't tell what is upside down.
            #expect(page.turns % 2 == turns % 2 && (turns != 0 || isUpright))
        } else {
            #expect(isUpright)
        }
        if isUpright {
            let title = try #require(lines.first { $0.text.contains("Rental") })
            #expect(title.frame.midY < 0.3 && title.frame.width > 0.4, "\(title.frame)")
            #expect(lines.contains { $0.text.contains("three months notice") })
        }
        // Paper is white again, although the light came from the side.
        let grays = try #require(PageFinder.grays(of: CIImage(cgImage: face.image), width: 40, height: 56))
        let edge = (0..<56).map { grays[$0 * 40 + 38] }
        print("[scan] paper at the edge: \(edge.min() ?? 0) to \(edge.max() ?? 0)")
        #expect(edge.allSatisfy { $0 > 200 })
    }

    /// What each way to read makes of a page, also of one that is upside down.
    @Test func reads() throws {
        let sheet = try SamplePage.agreement.sheet(), other = CIImage(cgImage: sheet).oriented(.down)
        let turned = try #require(PageFinder.context.createCGImage(other, from: other.extent))
        let way = PageReader.prepare()
        for way in PageReader.Way.allCases {
            let start = Date(), lines = PageReader.lines(in: sheet, by: way), read = Date().timeIntervalSince(start)
            let turns = PageReader.turns(for: turned, by: way), time = Date().timeIntervalSince(start) - read
            print("[scan] \(way) reads \(lines.count) lines in \(Int(read * 1000)) ms, and turns by \(turns) in \(Int(time * 1000)) ms: \(lines.first?.text ?? "nothing")")
        }
        print("[scan] the best way here is \(way)")
        let lines = PageReader.lines(in: sheet)
        #expect(PageReader.way == way && lines.count > 5 && lines.contains { $0.text == "Rental Agreement" }, "\(lines)")
        #expect(PageReader.turns(for: sheet, by: way) == 0)
        if way == .exact { #expect(PageReader.turns(for: turned, by: way) == 2) }
    }

    @Test func sharpnessAndPrints() throws {
        let corners = SamplePage.corners(tilt: 15, distance: 400, in: size), sharp = try SamplePage.agreement.photo(at: corners, size: size)
        let blurred = sharp.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: sharp.extent)
        #expect(PageFinder.sharpness(of: sharp, at: corners) > PageFinder.sharpness(of: blurred, at: corners) * 2)
        let other = try SamplePage.menu.photo(at: corners, size: size), moved = SamplePage.corners(tilt: 5, spin: 10, distance: 430, in: size)
        let first = try #require(PageFinder.print(of: corners, in: sharp)), second = try #require(PageFinder.print(of: corners, in: other))
        let again = try #require(PageFinder.print(of: moved, in: try SamplePage.agreement.photo(at: moved, size: size)))
        print("[scan] prints: \(first.likeness(to: again)) for the same page from elsewhere, \(first.likeness(to: second)) for another")
        #expect(first.likeness(to: again) > 0.9 && first.likeness(to: second) < 0.8)
    }

    @Test func aPhotoStaysWhole() throws {
        let photo = try SamplePage.menu.photo(at: SamplePage.corners(tilt: 10, distance: 400, in: size), size: size)
        let page = try #require(PageMaker.page(from: photo, mode: .photo, outline: nil, look: .original, focus: 0.75))
        #expect(page.corners == nil && page.turns == 0)
        #expect(PageMaker.face(of: page)?.size == size)
    }
}
