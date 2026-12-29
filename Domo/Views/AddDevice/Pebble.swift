//
//  Pebble.swift
//  Domo
//
//  Soft shapes in the manner of Google's Material design, which turn into each
//  other.
//

import SwiftUI

nonisolated struct Pebble: Shape {
    nonisolated enum Kind: CaseIterable {
        case pebble, teardrop, circle, squircle, sixEdged, clover, cookie

        /// Those that devices take turns with.
        static let ofDevices: [Kind] = [.pebble, .teardrop, .circle, .squircle, .sixEdged, .clover]

        /// How far the edge is from the middle in that direction.
        func reach(_ way: Double) -> Double {
            /// Between a circle (2) and a square.
            func square(_ power: Double) -> Double { pow(pow(abs(cos(way)), power) + pow(abs(sin(way)), power), -1 / power) }
            return switch self {
            case .pebble: 0.92 * (1 + 0.07 * cos(2 * way + 0.5) + 0.045 * cos(3 * way + 1.2))
            // Round, but for the corner at the top right.
            case .teardrop: cos(way) > 0 && sin(way) < 0 ? square(7) * 0.95 : 0.95
            case .circle: 0.97
            case .squircle: 0.92 * square(4)
            case .sixEdged: 0.93 * (1 + 0.075 * cos(6 * way))
            case .clover: 0.95 * (1 - 0.105 * cos(4 * way))
            case .cookie: 0.945 * (1 + 0.055 * cos(8 * way))
            }
        }
    }

    var kind: Kind
    /// What it's turning into, and how far that has come.
    var next: Kind?
    var share = 0.0
    /// In degrees.
    var turn = 0.0

    func path(in space: CGRect) -> Path {
        let radius = min(space.width, space.height) / 2, steps = 180, angle = turn * .pi / 180
        var path = Path()
        for step in 0..<steps {
            let way = Double(step) / Double(steps) * 2 * .pi
            let from = kind.reach(way), length = radius * (from + ((next ?? kind).reach(way) - from) * share)
            let point = CGPoint(x: space.midX + length * cos(way + angle), y: space.midY + length * sin(way + angle))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    // MARK: - Taking turns

    /// As many as there are shapes in a usual search, so that the next search
    /// goes on where the last one ended.
    private static let stay = DeviceScan.usualLength / Double(Kind.ofDevices.count)
    private static let change = 0.6

    /// The shape of a device some time into a search. Not all change at once.
    static func ofDevice(_ index: Int, after elapsed: TimeInterval) -> Pebble {
        let kinds = Kind.ofDevices, place = elapsed / stay + Double(index % 3) * 0.24 + 0.26
        let turns = Int(place), into = (place - Double(turns)) * stay
        let old = kinds[(index + turns + kinds.count - 1) % kinds.count], new = kinds[(index + turns) % kinds.count]
        guard into < change else { return Pebble(kind: new) }
        // A little too far at first, like something soft.
        let way = into / change - 1, share = 1 + 2.2 * way * way * way + 1.2 * way * way
        return Pebble(kind: old, next: new, share: share)
    }
}

extension View {
    /// Lies on a panel of glass. Glass on glass would hardly show.
    func pebble(_ shape: Pebble) -> some View {
        background {
            shape.fill(.primary.opacity(0.13))
            shape.fill(LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .top, endPoint: .bottom))
            shape.stroke(.primary.opacity(0.2), lineWidth: 0.8)
        }
    }
}
