//
//  SamplePage.swift
//  DomoTests
//
//  Sheets of paper that nobody ever printed, and what a camera would see of
//  them on a table.
//

import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Testing
@testable import Domo

struct SamplePage {
    var title: String
    var lines: [String]
    var color: NSColor

    static let agreement = SamplePage(title: "Rental Agreement", lines: [
        "between Maya Fernandes and Marcus Lind", "", "The studio on the second floor is let from", "the first of March. The rent is due on the",
        "third working day of every month.", "", "Both sides may end this agreement with", "three months notice, in writing.",
    ], color: .systemBlue)
    static let menu = SamplePage(title: "Lunch Menu", lines: [
        "", "Tomato soup with basil", "", "Potato dumplings, brown butter and sage", "", "Grilled mackerel on fennel salad", "", "Plum cake with whipped cream", "",
        "Coffee, tea and lemonade",
    ], color: .systemRed)

    /// A4, with 150 dots to the inch.
    static let size = CGSize(width: 1240, height: 1754)
    static let ratio: CGFloat = 297 / 210

    /// The sheet itself.
    func sheet() throws -> CGImage {
        let size = Self.size
        let canvas = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(origin: .zero, size: size))
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        defer { NSGraphicsContext.current = before }
        func write(_ text: String, _ font: NSFont, at y: CGFloat) {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black]).draw(at: CGPoint(x: 120, y: y))
        }
        color.setFill()
        CGRect(x: 120, y: size.height - 190, width: 220, height: 22).fill()
        write(title, .systemFont(ofSize: 84, weight: .bold), at: size.height - 330)
        for (index, line) in lines.enumerated() { write(line, .systemFont(ofSize: 44), at: size.height - 460 - CGFloat(index) * 78) }
        return try #require(canvas.makeImage())
    }

    /// Where its corners are for a camera that is held at a slant. Lengths are
    /// in millimeters, and angles in degrees.
    static func corners(tilt: Double, spin: Double = 0, distance: Double = 330, paper: CGSize = CGSize(width: 210, height: 297), focus: Double = 0.75,
                        in picture: CGSize) -> PageCorners {
        let wide = Double(picture.width), high = Double(picture.height), lens = focus * max(wide, high)
        let slant = tilt * .pi / 180, turn = spin * .pi / 180
        func place(_ x: Double, _ y: Double) -> CGPoint {
            let right = x * Double(paper.width) / 2, down = y * Double(paper.height) / 2
            let across = right * cos(turn) - down * sin(turn), along = right * sin(turn) + down * cos(turn)
            // Its top is farther away.
            let depth = distance - along * sin(slant)
            return CGPoint(x: 0.5 + across / depth * lens / wide, y: 0.5 + along * cos(slant) / depth * lens / high)
        }
        return PageCorners(topLeft: place(-1, -1), topRight: place(1, -1), bottomRight: place(1, 1), bottomLeft: place(-1, 1))
    }

    /// The sheet on a dark table, in light that comes from one side.
    func photo(at corners: PageCorners, size: CGSize) throws -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        func point(_ corner: CGPoint) -> CGPoint { CGPoint(x: corner.x * size.width, y: (1 - corner.y) * size.height) }
        let lay = CIFilter.perspectiveTransform()
        lay.inputImage = CIImage(cgImage: try sheet())
        lay.topLeft = point(corners.topLeft)
        lay.topRight = point(corners.topRight)
        lay.bottomRight = point(corners.bottomRight)
        lay.bottomLeft = point(corners.bottomLeft)
        let light = CIFilter.linearGradient()
        light.point0 = CGPoint(x: 0, y: size.height)
        light.point1 = CGPoint(x: size.width, y: 0)
        light.color0 = CIColor(red: 1, green: 1, blue: 1)
        light.color1 = CIColor(red: 0.62, green: 0.6, blue: 0.58)
        let table = CIImage(color: CIColor(red: 0.23, green: 0.15, blue: 0.1)).cropped(to: frame)
        let lit = CIFilter.multiplyCompositing()
        lit.inputImage = light.outputImage
        lit.backgroundImage = try #require(lay.outputImage).composited(over: table)
        return try #require(lit.outputImage).cropped(to: frame)
    }

    /// A photo the way the phone has it, whose sensor lies on its side.
    static func picture(of photo: CIImage, turns: Int = 1) throws -> CVPixelBuffer {
        let turned = photo.oriented(PageFinder.orientation(-turns)), frame = turned.extent
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(frame.width), Int(frame.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()] as CFDictionary, &created)
        let picture = try #require(created)
        PageFinder.context.render(turned.transformed(by: CGAffineTransform(translationX: -frame.minX, y: -frame.minY)), to: picture)
        return picture
    }

    /// Nothing but the table.
    static func table(size: CGSize) -> CIImage {
        CIImage(color: CIColor(red: 0.23, green: 0.15, blue: 0.1)).cropped(to: CGRect(origin: .zero, size: size))
    }
}
