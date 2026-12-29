//
//  PageCorners.swift
//  Domo
//
//  Where a page is in a picture, what it looks like from straight above, and
//  whether it lies still. Nothing but arithmetic.
//

import CoreGraphics
import Foundation
import simd

/// The four corners of a page, as shares of a picture's width and height. Zero
/// is at the top left, as on the screen.
nonisolated struct PageCorners: Equatable, Sendable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    /// All of the picture.
    static let whole = PageCorners(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 1, y: 0),
                                   bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))
}

nonisolated extension PageCorners {
    /// Four points in any order.
    init?(_ points: [CGPoint]) {
        guard points.count == 4 else { return nil }
        let x = points.reduce(CGFloat(0)) { $0 + $1.x } / 4, y = points.reduce(CGFloat(0)) { $0 + $1.y } / 4
        // Clockwise, as y goes down.
        let round = points.sorted { atan2($0.y - y, $0.x - x) < atan2($1.y - y, $1.x - x) }
        guard let first = round.indices.min(by: { round[$0].x + round[$0].y < round[$1].x + round[$1].y }) else { return nil }
        self.init(topLeft: round[first], topRight: round[(first + 1) % 4], bottomRight: round[(first + 2) % 4], bottomLeft: round[(first + 3) % 4])
    }

    /// Clockwise from the top left.
    var points: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// The same, by number.
    subscript(index: Int) -> CGPoint {
        get {
            switch index {
            case 0: topLeft
            case 1: topRight
            case 2: bottomRight
            default: bottomLeft
            }
        }
        set {
            switch index {
            case 0: topLeft = newValue
            case 1: topRight = newValue
            case 2: bottomRight = newValue
            default: bottomLeft = newValue
            }
        }
    }

    /// As a share of the picture.
    var area: CGFloat {
        let sum = (0..<4).reduce(CGFloat(0)) { sum, index in
            let a = self[index], b = self[(index + 1) % 4]
            return sum + a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// No corner points inward, and none is flat.
    var isConvex: Bool {
        (0..<4).allSatisfy { index in
            let a = self[index], b = self[(index + 1) % 4], c = self[(index + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.0005
        }
    }

    /// How far the corner that differs most is from the same one of the other.
    func distance(to other: PageCorners) -> CGFloat {
        (0..<4).reduce(CGFloat(0)) { max($0, hypot(self[$1].x - other[$1].x, self[$1].y - other[$1].y)) }
    }

    /// Part of the way to another place, from 0 to 1.
    func moved(towards other: PageCorners, by share: CGFloat) -> PageCorners {
        changed { index, point in CGPoint(x: point.x + (other[index].x - point.x) * share, y: point.y + (other[index].y - point.y) * share) }
    }

    /// Of a page that reaches out of the picture, what's in it.
    var inside: PageCorners { changed { _, point in CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1)) } }

    private func changed(_ change: (Int, CGPoint) -> CGPoint) -> PageCorners {
        PageCorners(topLeft: change(0, topLeft), topRight: change(1, topRight), bottomRight: change(2, bottomRight), bottomLeft: change(3, bottomLeft))
    }

    /// Where they are once the picture was turned clockwise by quarters.
    func turned(_ quarters: Int) -> PageCorners {
        func turn(_ point: CGPoint) -> CGPoint { CGPoint(x: 1 - point.y, y: point.x) }
        var corners = self
        for _ in 0..<((quarters % 4 + 4) % 4) {
            corners = PageCorners(topLeft: turn(corners.bottomLeft), topRight: turn(corners.topLeft),
                                  bottomRight: turn(corners.topRight), bottomLeft: turn(corners.bottomRight))
        }
        return corners
    }

    // MARK: - From straight above

    /// How much longer than its short side the long side of some papers is: A4
    /// and its relatives, Letter, Legal, and cards.
    private static let papers: [Double] = [297 / 210, 11 / 8.5, 14 / 8.5, 85.6 / 53.98]

    /// The page's size in the picture's pixels, seen from straight above. A
    /// page that lies at a slant looks shorter than it is; how much shorter
    /// depends on the lens. `focus` is its focal length, as a share of the
    /// picture's longer side.
    func pageSize(in picture: CGSize, focus: CGFloat = PageCorners.usualFocus) -> CGSize {
        func length(_ a: CGPoint, _ b: CGPoint) -> Double { Double(hypot((b.x - a.x) * picture.width, (b.y - a.y) * picture.height)) }
        let width = max(length(topLeft, topRight), length(bottomLeft, bottomRight), 1)
        let height = max(length(topLeft, bottomLeft), length(topRight, bottomRight), 1)
        var ratio = slantedRatio(in: picture, focus: focus) ?? height / width
        // It's most likely one of the usual papers, if it's nearly one of them.
        let long = max(ratio, 1 / ratio)
        if let paper = Self.papers.min(by: { abs($0 - long) < abs($1 - long) }), abs(paper / long - 1) < 0.025 { ratio = ratio > 1 ? paper : 1 / paper }
        // With the pixels of the side that is seen better.
        return height / width > ratio ? CGSize(width: (height / ratio).rounded(), height: height.rounded())
            : CGSize(width: width.rounded(), height: (width * ratio).rounded())
    }

    /// Of the main camera of nearly every phone, whose lens is about as wide as
    /// one of 26 mm on film.
    static let usualFocus: CGFloat = 0.75

    /// Height to width, from how its corners recede: the way Zhang and He found
    /// for photos of whiteboards.
    private func slantedRatio(in picture: CGSize, focus: CGFloat) -> Double? {
        let lens = Double(focus * max(picture.width, picture.height))
        func ray(_ point: CGPoint) -> SIMD3<Double> {
            SIMD3((Double(point.x) - 0.5) * Double(picture.width) / lens, (Double(point.y) - 0.5) * Double(picture.height) / lens, 1)
        }
        let a = ray(topLeft), b = ray(topRight), c = ray(bottomRight), d = ray(bottomLeft)
        // How far away the neighbours of the first corner are, compared to it.
        let right = simd_dot(simd_cross(a, c), d) / simd_dot(simd_cross(b, c), d)
        let below = simd_dot(simd_cross(a, c), b) / simd_dot(simd_cross(d, c), b)
        let ratio = simd_length(below * d - a) / simd_length(right * b - a)
        return ratio.isFinite && (0.05...20).contains(ratio) ? ratio : nil
    }
}

/// A very small picture of what's on a page, to tell another page from it.
nonisolated struct PagePrint: Equatable, Sendable {
    static let side = 32

    /// Around 0, and together of length 1. All 0 for an empty page.
    private let values: [Float]

    /// `grays` are `side` rows of as many.
    init?(_ grays: [UInt8]) {
        guard grays.count == Self.side * Self.side else { return nil }
        let mean = grays.reduce(Float(0)) { $0 + Float($1) } / Float(grays.count)
        let steps = grays.map { Float($0) - mean }
        let length = steps.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
        // Less than that is nothing but noise.
        values = length < Float(Self.side) * 3 ? steps.map { _ in 0 } : steps.map { $0 / length }
    }

    private var isEmpty: Bool { !values.contains { $0 != 0 } }

    /// 1 for two pictures of the same, and near 0 for two that have nothing in
    /// common.
    func likeness(to other: PagePrint) -> Float {
        if isEmpty || other.isEmpty { return isEmpty == other.isEmpty ? 1 : 0 }
        return zip(values, other.values).reduce(Float(0)) { $0 + $1.0 * $1.1 }
    }
}

/// Follows a page from picture to picture, and tells when it was held still for
/// long enough to be taken.
nonisolated struct PageWatch {
    /// Seconds it has to lie still.
    static let patience = 0.9
    /// How far its corners may move meanwhile.
    static let tolerance: CGFloat = 0.02
    /// Seconds without it until it's gone: a hand may be in between.
    static let grace = 0.45

    /// Where it is, without the jitter.
    private(set) var corners: PageCorners?
    /// How much of the time it has been lying still, from 0 to 1.
    private(set) var progress = 0.0
    private var seen = -Double.infinity
    private var rest: (corners: PageCorners, since: Double)?
    private var taken: (corners: PageCorners, print: PagePrint?, isGone: Bool)?
    /// Since when it looks like another one than the one that was taken.
    private var newSince: Double?

    /// This page has been taken, and is still there.
    var isDone: Bool { corners != nil && taken != nil }

    /// Takes what was found in a picture. `time` is in seconds.
    mutating func see(_ found: PageCorners?, print: PagePrint? = nil, at time: Double) {
        guard let found else {
            guard time - seen > Self.grace else { return }
            (corners, rest, progress, newSince) = (nil, nil, 0, nil)
            taken?.isGone = true
            return
        }
        seen = time
        if let before = corners, before.distance(to: found) < 0.08 { corners = before.moved(towards: found, by: 0.5) } else { corners = found }
        if taken != nil, !isAnother(found, print, at: time) {
            (rest, progress) = (nil, 0)
            return
        }
        taken = nil
        newSince = nil
        // Everything that fills the picture may be a table as well as a page.
        guard let rest, rest.corners.distance(to: found) <= Self.tolerance, found.area < 0.96 else {
            self.rest = (found, time)
            progress = 0
            return
        }
        progress = min((time - rest.since) / Self.patience, 1)
    }

    /// Whether this can't be the page that was taken last.
    private mutating func isAnother(_ found: PageCorners, _ print: PagePrint?, at time: Double) -> Bool {
        guard let taken else { return true }
        let likeness = print.flatMap { new in taken.print?.likeness(to: new) } ?? 1
        if taken.isGone {
            // Two pages of a book look much alike from afar.
            if likeness < 0.97 { return true }
            self.taken?.isGone = false
            return false
        }
        if taken.corners.distance(to: found) > 0.12 { return true }
        guard likeness < 0.8 else {
            newSince = nil
            return false
        }
        // Not while something only passes over it.
        guard let newSince else {
            self.newSince = time
            return false
        }
        return time - newSince > 0.5
    }

    /// It was taken. The next one is another page, or the same somewhere else.
    mutating func took(_ print: PagePrint?) {
        taken = corners.map { ($0, print, false) }
        (rest, progress, newSince) = (nil, 0, nil)
    }
}

#if DEBUG
nonisolated extension PageWatch {
    /// For screenshots, where no page moves.
    mutating func showDemo(_ corners: PageCorners?, progress: Double, isDone: Bool) {
        (self.corners, self.progress) = (corners, progress)
        if isDone { took(nil) }
    }
}
#endif
