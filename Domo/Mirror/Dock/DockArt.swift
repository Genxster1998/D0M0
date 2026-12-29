//
//  DockArt.swift
//  Domo
//
//  Pictures for a phone's windows in the Dock: the icon from the phone, in the
//  shape that the Mac's have, and with a small phone on it. The Mac may well
//  have a calendar of its own next to it.
//

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum DockArt {
    nonisolated enum Subject: @unchecked Sendable {
        /// An app's icon, as the phone has it.
        case icon(CGImage)
        /// For an app whose icon isn't known.
        case letter(String, hue: Double)
        case phone
    }

    /// Icons are drawn on a sheet of this size. Apple leaves a margin around
    /// their shape.
    private static let sheet: CGFloat = 1024
    private static let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private static func canvas(_ size: Int) -> CGContext? {
        CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // MARK: - Drawing

    static func picture(of subject: Subject, size: Int) -> CGImage? {
        guard let context = canvas(size) else { return nil }
        let scale = CGFloat(size) / sheet
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .high
        let shape = RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: plate).cgPath
        let look: Look? = if case .icon(let image) = subject { Look(of: image) } else { nil }
        let ground = switch subject {
        case .icon: look?.ground ?? color(1, 1, 1)
        case .letter(_, let hue): Color(hue: hue, saturation: 0.5, brightness: 0.6).resolve(in: EnvironmentValues()).cgColor
        case .phone: color(0.12, 0.66, 0.44)
        }

        context.saveGState()
        // Shadows don't follow the scale.
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 22 * scale, color: color(0, 0, 0, 0.3))
        context.addPath(shape)
        context.setFillColor(ground)
        context.fillPath()
        context.restoreGState()

        context.saveGState()
        context.addPath(shape)
        context.clip()
        switch subject {
        case .icon(let image):
            if let look { context.draw(image, in: look.frame(on: plate)) }
        case .letter(let letter, let hue):
            fill(with: Color(hue: hue, saturation: 0.45, brightness: 0.70), Color(hue: hue, saturation: 0.52, brightness: 0.50), in: context)
            write(letter, in: context)
        case .phone:
            fill(with: Color(red: 0.27, green: 0.80, blue: 0.58), Color(red: 0.06, green: 0.55, blue: 0.35), in: context)
            draw(phone: CGRect(x: 512 - 158, y: 512 - 300, width: 316, height: 600), edge: 26, in: context)
        }
        // A light icon on a light Dock still has an edge.
        context.addPath(shape)
        context.setStrokeColor(color(0, 0, 0, 0.12))
        context.setLineWidth(6)
        context.strokePath()
        context.restoreGState()

        if case .phone = subject {} else {
            let badge = CGRect(x: plate.maxX - 62 - 140, y: plate.minY + 52, width: 140, height: 250)
            context.addPath(CGPath(roundedRect: badge.insetBy(dx: -15, dy: -15), cornerWidth: 45, cornerHeight: 45, transform: nil))
            context.setFillColor(color(1, 1, 1))
            context.fillPath()
            draw(phone: badge, edge: 14, in: context)
        }
        return context.makeImage()
    }

    private static func fill(with top: Color, _ bottom: Color, in context: CGContext) {
        let colors = [top, bottom].map { $0.resolve(in: EnvironmentValues()).cgColor }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: plate.maxY), end: CGPoint(x: 512, y: plate.minY), options: [])
    }

    private static func draw(phone frame: CGRect, edge: CGFloat, in context: CGContext) {
        let radius = frame.width * 0.22
        context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(color(0.09, 0.10, 0.13))
        context.fillPath()
        let screen = frame.insetBy(dx: edge, dy: edge), inner = radius - edge * 0.7
        context.saveGState()
        context.addPath(CGPath(roundedRect: screen, cornerWidth: inner, cornerHeight: inner, transform: nil))
        context.clip()
        context.setFillColor(color(1, 1, 1))
        context.fill(screen)
        // The mascot looks in from below, like in Domo's own icon.
        let head = CGRect(x: screen.minX - screen.width * 0.04, y: 0, width: screen.width * 1.08, height: screen.width * 0.66)
        context.translateBy(x: 0, y: screen.minY + head.height + screen.height * 0.10)
        context.scaleBy(x: 1, y: -1)
        context.addPath(Mascot.small.path(in: head).cgPath)
        context.addRect(CGRect(x: screen.minX, y: head.maxY - 1, width: screen.width, height: screen.height * 0.12))
        context.setFillColor(color(0.12, 0.68, 0.45))
        context.fillPath()
        context.restoreGState()
        // The bar to swipe from.
        let bar = CGRect(x: frame.midX - frame.width * 0.17, y: screen.minY + edge * 0.7, width: frame.width * 0.34, height: edge * 0.42)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2, transform: nil))
        context.setFillColor(color(1, 1, 1, 0.9))
        context.fillPath()
    }

    private static func write(_ letter: String, in context: CGContext) {
        guard let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, 470, nil) else { return }
        let text = NSAttributedString(string: letter, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                  NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(1, 1, 1)])
        let line = CTLineCreateWithAttributedString(text), bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: plate.midX - bounds.midX, y: plate.midY - bounds.midY)
        CTLineDraw(line, context)
    }

    // MARK: - Icons from the phone

    /// Phones cut icons into a circle or whatever shape their owner likes, or
    /// leave that for later and have a full square.
    nonisolated struct Look {
        nonisolated enum Kind { case square, cutOut, free }

        let kind: Kind
        /// What the Mac's shape is filled with around it.
        let ground: CGColor
        /// The part of the picture that something is in, from 0 to 1.
        let content: CGRect

        init(of image: CGImage) {
            let size = 96
            var pixels = [UInt8](repeating: 0, count: size * size * 4)
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                        space: DockArt.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            }
            func alpha(_ x: Int, _ y: Int) -> Int { (0..<size).contains(x) && (0..<size).contains(y) ? Int(pixels[(y * size + x) * 4 + 3]) : 0 }

            var (left, right, top, bottom) = (size, -1, size, -1)
            var rim: [SIMD3<Double>] = []
            for y in 0..<size {
                for x in 0..<size where alpha(x, y) > 40 {
                    (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
                    // Two pixels in, where nothing shines through any more.
                    guard alpha(x, y) > 245, [(3, 0), (-3, 0), (0, 3), (0, -3)].contains(where: { alpha(x + $0.0, y + $0.1) < 100 }) else { continue }
                    let start = (y * size + x) * 4
                    rim.append(SIMD3(Double(pixels[start]), Double(pixels[start + 1]), Double(pixels[start + 2])) / 255)
                }
            }
            // Rows are counted from the top here, and from the bottom when drawing.
            content = right < left ? CGRect(x: 0, y: 0, width: 1, height: 1)
                : CGRect(x: Double(left) / Double(size), y: 1 - Double(bottom + 1) / Double(size), width: Double(right - left + 1) / Double(size), height: Double(bottom - top + 1) / Double(size))

            let corners = [(2, 2), (size - 3, 2), (2, size - 3), (size - 3, size - 3)]
            let mean = rim.isEmpty ? SIMD3(repeating: 1) : rim.reduce(SIMD3(repeating: 0), +) / Double(rim.count)
            let odd = rim.count { color in (color - mean).max() > 0.07 || (mean - color).max() > 0.07 }
            // Something with a shape of its own fills little of the square around it.
            let covered = (0..<size * size).count { pixels[$0 * 4 + 3] > 200 }
            let isCompact = Double(covered) > 0.74 * content.width * content.height * Double(size * size)
            if corners.allSatisfy({ alpha($0.0, $0.1) > 240 }) {
                kind = .square
                ground = DockArt.color(mean.x, mean.y, mean.z)
            } else if isCompact, !rim.isEmpty, Double(odd) < 0.12 * Double(rim.count) {
                kind = .cutOut
                ground = DockArt.color(mean.x, mean.y, mean.z)
            } else {
                kind = .free
                ground = DockArt.color(1, 1, 1)
            }
        }

        /// Where the whole picture goes, so that what's in it has the right size.
        func frame(on plate: CGRect) -> CGRect {
            guard kind != .square else { return plate }
            let side = plate.width * (kind == .cutOut ? 1.01 : 0.74) / max(content.width, content.height)
            return CGRect(x: plate.midX - side * content.midX, y: plate.midY - side * content.midY, width: side, height: side)
        }
    }

    // MARK: - Files

    /// The Mac's icon format: a PNG for each size. These are for 16 to 256
    /// points on sharp displays, and 128 on others.
    private static let sizes: [(type: String, size: Int)] = [("ic11", 32), ("ic12", 64), ("ic07", 128), ("ic13", 256), ("ic14", 512)]

    static func icns(of subject: Subject) -> Data? {
        var body = Data()
        for (type, size) in sizes {
            guard let image = picture(of: subject, size: size), let png = png(image) else { return nil }
            body.append(Data(type.utf8) + length(png.count + 8) + png)
        }
        return Data("icns".utf8) + length(body.count + 8) + body
    }

    private static func length(_ count: Int) -> Data { withUnsafeBytes(of: UInt32(count).bigEndian) { Data($0) } }

    private static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
