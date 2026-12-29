//
//  Arrival.swift
//  Domo
//
//  A device is connected: two drops, this Mac and the device, become one, and
//  that one becomes the mascot. A single wave of light goes out from it, and
//  shines on the panel's edge where it passes. It happens once.
//

import SwiftUI

/// How it looks at one moment. Lengths are in points.
nonisolated struct Arrival: Equatable {
    static let mascotWidth: CGFloat = 78
    static let size = CGSize(width: 300, height: mascotWidth * 1.3)
    /// The drops' middle, above the lower edge.
    static let middle: CGFloat = 36
    static let radius: CGFloat = 21
    /// When they touch, when the mascot is complete, and when the light is gone.
    static let meets = 0.62, isMascot = MascotPose.arrives, ends = 2.4

    /// Of each drop from the middle.
    var gap: CGFloat = 0
    var opacity = 1.0
    /// Of the pictures in the drops.
    var symbols = 0.0
    /// How much of the way from a drop to the mascot's head is done.
    var head = 0.0
    /// Wider than high, or the other way round, right after they met.
    var wobble = 0.0
    /// The wave's distance, and how bright it is.
    var wave: CGFloat = 0
    var light = 0.0

    /// From 0 to 1, starting and ending softly.
    static func ease(_ time: Double, from start: Double, to end: Double) -> Double {
        let share = max(0, min(1, (time - start) / (end - start)))
        return share * share * share * (share * (share * 6 - 15) + 10)
    }

    static func at(_ time: Double) -> Arrival {
        var now = Arrival()
        now.gap = 118 * (1 - ease(time, from: 0, to: meets + 0.16))
        now.opacity = ease(time, from: 0, to: 0.25)
        now.symbols = ease(time, from: 0.05, to: 0.3) * (1 - ease(time, from: 0.42, to: 0.62))
        now.head = ease(time, from: meets + 0.1, to: isMascot)
        let since = time - meets
        if since > 0 { now.wobble = 0.16 * sin(since * 13) * exp(-since * 5) }
        let share = max(0, min(1, (time - meets - 0.1) / (ends - meets - 0.1)))
        // Fast at first, and slower the farther it gets.
        now.wave = 470 * (1 - pow(1 - share, 2))
        now.light = share == 0 ? 0 : pow(1 - share, 1.3)
        return now
    }

    /// The drops, for as long as there's no mascot.
    func draw(symbols pictures: [GraphicsContext.ResolvedImage], in space: GraphicsContext, size: CGSize) {
        var canvas = space
        canvas.opacity = opacity
        let middle = CGPoint(x: size.width / 2, y: size.height - Self.middle)
        let colors = Gradient(colors: DomoLogo.green)
        // Both have the same surface: blurred, and then cut where it's half there.
        var body = canvas
        body.clipToLayer { mask in
            mask.addFilter(.alphaThreshold(min: 0.5))
            mask.addFilter(.blur(radius: 8 - 7 * head))
            mask.drawLayer { drops in
                if gap < 0.5 {
                    drops.fill(joined(around: middle), with: .color(.black))
                } else {
                    // One drop has as much in it as the two together.
                    let radius = Self.radius * (1 + 0.41 * (1 - min(1, gap / Self.radius)))
                    let wide = radius * (1 + wobble), tall = radius * (1 - wobble)
                    for side in [-1.0, 1.0] {
                        drops.fill(Path(ellipseIn: CGRect(x: middle.x + side * gap - wide, y: middle.y - tall, width: wide * 2, height: tall * 2)), with: .color(.black))
                    }
                }
            }
        }
        body.fill(Path(CGRect(origin: .zero, size: size)),
                  with: .linearGradient(colors, startPoint: CGPoint(x: 0, y: size.height - Self.mascotWidth * 0.587), endPoint: CGPoint(x: 0, y: size.height)))
        guard symbols > 0.01 else { return }
        canvas.opacity = opacity * symbols
        for (side, picture) in zip([-1.0, 1.0], pictures) {
            canvas.draw(picture, at: CGPoint(x: middle.x + side * gap, y: middle.y))
        }
    }

    /// Between a drop and the mascot's head: each point of the outline goes
    /// straight from one to the other.
    private func joined(around middle: CGPoint) -> Path {
        let drop = Self.radius * 1.41, width = Self.mascotWidth
        // The head's middle is this far above its flat edge.
        let below = 0.2 * width, across = 0.5 * width, up = 0.4765 * width
        let center = CGPoint(x: middle.x, y: middle.y + (Self.middle - below) * head)
        var path = Path()
        for step in 0..<180 {
            let way = Double(step) / 180 * 2 * .pi, x = cos(way), y = sin(way)
            // From there to the dome, which is half an ellipse, or to the edge below.
            let a = x * x / (across * across) + y * y / (up * up), b = y * below / (up * up), c = below * below / (up * up) - 1
            var far = (b + (b * b - a * c).squareRoot()) / a
            if y > 0 { far = min(far, below / y) }
            let reach = drop + (far - drop) * head
            let point = CGPoint(x: center.x + x * reach * (1 + wobble), y: center.y + y * reach * (1 - wobble))
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }

    /// The wave, from `source`, and its light on `edge`.
    func drawWave(from source: CGPoint, edge: Path, in canvas: GraphicsContext) {
        guard light > 0.01, wave > 1 else { return }
        func circle(_ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: source.x - radius, y: source.y - radius, width: radius * 2, height: radius * 2)) }
        var inside = canvas
        inside.clip(to: edge)
        // Soft behind its front.
        let glow = Gradient(colors: [.clear, DomoLogo.green[1].opacity(0.16 * light)])
        inside.fill(circle(wave), with: .radialGradient(glow, center: source, startRadius: max(0, wave - 70), endRadius: wave))
        inside.stroke(circle(wave), with: .color(.white.opacity(0.2 * light)), lineWidth: 0.8)
        // It shines most where the wave is, and a little behind it.
        let reach = wave + 26, tail = max(0, (wave - 130) / reach)
        let shine = Gradient(stops: [
            .init(color: .clear, location: tail), .init(color: DomoLogo.green[1].opacity(0.75 * light), location: (tail + wave / reach) / 2),
            .init(color: .white.opacity(0.95 * light), location: wave / reach), .init(color: .clear, location: 1),
        ])
        canvas.stroke(edge, with: .radialGradient(shine, center: source, startRadius: 0, endRadius: reach), lineWidth: 1.5)
    }
}

/// Takes the place of the mascot on the last page.
struct ArrivingMascot: View {
    let symbol: String
    @State private var came = Date()
    @State private var isNew = true

    var body: some View {
        CalmReader { isCalm in
            TimelineView(.animation(minimumInterval: isNew ? nil : 1.0 / 40, paused: isCalm)) { time in
                Canvas { canvas, size in
                    let now = time.date.timeIntervalSince(came)
                    if isCalm || now >= Arrival.isMascot {
                        Mascot().draw(isCalm ? .still(.glad) : .at(now, .glad, gaze: nil), width: Arrival.mascotWidth, in: canvas, size: size)
                    } else {
                        Arrival.at(now).draw(symbols: Self.pictures(symbol, in: canvas), in: canvas, size: size)
                    }
                }
            }
        }
        .frame(width: Arrival.size.width, height: Arrival.size.height)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(Arrival.ends))
            isNew = false
        }
    }

    static func pictures(_ symbol: String, in canvas: GraphicsContext) -> [GraphicsContext.ResolvedImage] {
        ["laptopcomputer", symbol].map { name in
            var picture = canvas.resolve(Image(systemName: name))
            picture.shading = .color(.white)
            return picture
        }
    }
}

/// Lies over the whole panel.
struct ArrivalWave: View {
    let radius: CGFloat
    /// The drops' middle, from the panel's top.
    let top: CGFloat
    @State private var came = Date()
    @State private var isOver = false

    var body: some View {
        CalmReader { isCalm in
            if !isCalm, !isOver {
                TimelineView(.animation) { time in
                    Canvas { canvas, size in
                        let edge = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius, style: .continuous)
                        Arrival.at(time.date.timeIntervalSince(came)).drawWave(from: CGPoint(x: size.width / 2, y: top), edge: edge, in: canvas)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(Arrival.ends))
            isOver = true
        }
    }
}
