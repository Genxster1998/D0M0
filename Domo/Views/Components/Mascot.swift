//
//  Mascot.swift
//  Domo
//
//  The shapes of Domo's icon, measured from it: Android's mascot, and the USB
//  symbol above it. As outlines, they are sharp at any size.
//

import AppKit
import SwiftUI

/// Android's mascot looks over an edge. Everything is in parts of its width.
nonisolated struct Mascot: Shape {
    /// The eyes' radius, and the width of an antenna.
    var eye = 0.0413
    var antenna = 0.0367
    /// Of a line around it, instead of filling it.
    var outline: Double?
    /// 1 when its eyes are open, and 0 when they are shut.
    var openness = 1.0

    /// For less than 40 points, where finer parts would be lost.
    static let small = Mascot(eye: 0.067, antenna: 0.081)
    static let smallOutline = Mascot(eye: 0.062, antenna: 0.075, outline: 0.075)

    private static let dome = 0.4765
    private static let tip = CGPoint(x: 0.3161, y: 0.5682)
    private static let gaze = CGPoint(x: 0.2320, y: 0.2027)

    var animatableData: Double {
        get { openness }
        set { openness = newValue }
    }

    private var height: Double { Self.tip.y + antenna / 2 }

    /// The head alone, `inset` smaller on all sides, around the middle of its lower edge.
    func head(inset: Double) -> Path {
        let across = 0.5 - inset, up = Self.dome - inset * 2, corner = max(0.035 - inset, 0.004)
        var path = Path()
        path.addEllipse(in: CGRect(x: -across, y: -up - inset, width: across * 2, height: up * 2))
        let room = Path(roundedRect: CGRect(x: -across, y: -1, width: across * 2, height: 1 - inset), cornerRadius: corner)
        return path.intersection(room)
    }

    private func eyes(_ openness: Double) -> Path {
        var path = Path()
        let tall = eye * max(openness, 0.12)
        for side in [-1.0, 1.0] {
            path.addEllipse(in: CGRect(x: side * Self.gaze.x - eye, y: -Self.gaze.y - tall, width: eye * 2, height: tall * 2))
        }
        return path
    }

    private var antennas: Path {
        var path = Path()
        for side in [-1.0, 1.0] {
            // They lean out by 30 degrees, and end inside the head's edge.
            let length = outline == nil ? 0.24 : 0.17
            path.move(to: CGPoint(x: side * Self.tip.x, y: -Self.tip.y))
            path.addLine(to: CGPoint(x: side * (Self.tip.x - length * 0.5), y: -Self.tip.y + length * 0.866))
        }
        return path.strokedPath(StrokeStyle(lineWidth: antenna, lineCap: .round))
    }

    /// Fills the width or the height, whichever is less, and sits in the middle.
    private func placing(in rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width, rect.height / height)
        return CGAffineTransform(translationX: rect.midX, y: rect.midY + height * scale / 2).scaledBy(x: scale, y: scale)
    }

    func path(in rect: CGRect) -> Path {
        var path: Path
        if let outline {
            let inside = head(inset: outline)
            path = head(inset: 0).union(antennas).subtracting(inside).union(eyes(openness))
        } else {
            path = head(inset: 0).union(antennas).subtracting(eyes(openness))
        }
        path = path.applying(placing(in: rect))
        return path
    }

    /// Where the eyes are, for giving them a colour.
    func eyes(in rect: CGRect) -> Path { eyes(openness).applying(placing(in: rect)) }

    /// For the menu bar: filled while a phone is connected.
    @MainActor static let filledIcon = icon(.small)
    @MainActor static let outlinedIcon = icon(.smallOutline)

    private static func icon(_ mascot: Mascot) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // Its lower edge is on a whole point.
            let height = 18.6 * mascot.height
            context.addPath(mascot.path(in: CGRect(x: 0.7, y: 15 - height, width: 18.6, height: height)).cgPath)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The three-pronged USB symbol, in the icon's proportions.
nonisolated struct USBSymbol: Shape {
    static let size = CGSize(width: 389, height: 182.5)

    func path(in rect: CGRect) -> Path {
        var lines = Path()
        lines.move(to: CGPoint(x: 33, y: 94))
        lines.addLine(to: CGPoint(x: 332, y: 94))
        lines.move(to: CGPoint(x: 119.5, y: 94))
        lines.addCurve(to: CGPoint(x: 193.5, y: 33.8), control1: CGPoint(x: 138, y: 57), control2: CGPoint(x: 130.3, y: 33.8))
        lines.addLine(to: CGPoint(x: 225, y: 33.8))
        lines.move(to: CGPoint(x: 154.2, y: 94))
        lines.addCurve(to: CGPoint(x: 243.9, y: 155), control1: CGPoint(x: 174, y: 126.6), control2: CGPoint(x: 173.7, y: 155))
        lines.addLine(to: CGPoint(x: 262, y: 155))
        var arrow = Path()
        arrow.addLines([CGPoint(x: 325.5, y: 58.5), CGPoint(x: 386.5, y: 93.7), CGPoint(x: 325.5, y: 129)])
        arrow.closeSubpath()
        var path = lines.strokedPath(StrokeStyle(lineWidth: 22))
        for part in [
            Path(ellipseIn: CGRect(x: 0, y: 61.5, width: 66, height: 66)), Path(ellipseIn: CGRect(x: 192, y: 0.5, width: 66, height: 66)),
            Path(roundedRect: CGRect(x: 234, y: 125, width: 57, height: 57), cornerRadius: 3),
            arrow, arrow.strokedPath(StrokeStyle(lineWidth: 5, lineJoin: .round)),
        ] { path = path.union(part) }
        let scale = min(rect.width / Self.size.width, rect.height / Self.size.height)
        return path.applying(CGAffineTransform(translationX: rect.midX - Self.size.width * scale / 2, y: rect.midY - Self.size.height * scale / 2)
            .scaledBy(x: scale, y: scale))
    }
}

/// The icon's picture, without the tile behind it.
struct DomoLogo: View {
    var width: CGFloat = 84

    static let green = [Color(red: 0.090, green: 0.659, blue: 0.416), Color(red: 0.188, green: 0.702, blue: 0.518)]
    static let grey = [Color(red: 0.608, green: 0.667, blue: 0.722), Color(red: 0.776, green: 0.812, blue: 0.851)]

    var body: some View {
        VStack(spacing: width * 0.06) {
            USBSymbol()
                .fill(LinearGradient(colors: Self.grey, startPoint: .top, endPoint: .bottom))
                .frame(width: width * 0.446, height: width * 0.21)
            Mascot()
                .fill(LinearGradient(colors: Self.green, startPoint: .top, endPoint: .bottom))
                .background { GeometryReader { Mascot().eyes(in: CGRect(origin: .zero, size: $0.size)).fill(.white) } }
                .frame(width: width, height: width * 0.587)
        }
        .accessibilityHidden(true)
    }
}

/// The mascot while something is about to happen: it blinks now and then.
struct WaitingMascot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(MotionPreference.key) private var prefersStill = false

    var body: some View {
        if reduceMotion || prefersStill {
            Mascot()
        } else {
            Color.clear.phaseAnimator([1.0, 0.0]) { _, openness in
                Mascot(openness: openness)
            } animation: { openness in
                openness == 0 ? Animation.easeIn(duration: 0.09).delay(2.2) : Animation.easeOut(duration: 0.14)
            }
        }
    }
}

// MARK: - Alive

/// How the mascot looks at one moment. Lengths are shares of its width.
nonisolated struct MascotPose: Equatable {
    /// How far it's above the ground.
    var lift = 0.0
    /// Less than 1 when it lands, and more when it jumps.
    var tall = 1.0
    /// In degrees, like the antennas.
    var tilt = 0.0
    var leftAntenna = 0.0
    var rightAntenna = 0.0
    /// How far they have grown.
    var antennas = 1.0
    var openness = 1.0
    /// From -1 to 1, to the right and down.
    var look = CGPoint.zero
    /// Eyes that smile.
    var isGlad = false
    /// How much of the USB sign above it is there.
    var sign = 1.0

    enum Mood { case hello, searching, glad }
    /// On the last page it's made of two drops (`Arrival`), which takes a moment.
    static let arrives = 1.15

    /// Something soft that comes to rest. 1 at first, then around 0.
    private static func settle(_ time: Double, _ speed: Double, _ fade: Double) -> Double { time < 0 ? 0 : cos(time * speed) * exp(-time * fade) }
    /// From 0 to 1 and back within a time.
    private static func bump(_ time: Double, _ length: Double) -> Double { time <= 0 || time >= length ? 0 : sin(time / length * .pi) }

    static func still(_ mood: Mood) -> MascotPose { MascotPose(isGlad: mood == .glad) }

    /// `time` is since it came, and `gaze` where something interesting is.
    static func at(_ time: Double, _ mood: Mood, gaze: CGPoint?) -> MascotPose {
        var pose = MascotPose()
        // It breathes, and blinks when nobody expects it.
        pose.tall = 1 + 0.012 * sin(time * 2.2)
        let blink = time.truncatingRemainder(dividingBy: 3.7), again = time.truncatingRemainder(dividingBy: 11.1) - 0.3
        pose.openness = 1 - max(bump(blink - 3.4, 0.2), bump(again - 3.4, 0.2))
        switch mood {
        case .hello:
            let landing = 0.42, since = time - landing
            if since < 0 {
                // Falls in with its eyes shut.
                pose.lift = 1.3 * (1 - pow(time / landing, 2))
                pose.tall = 1.08
                pose.openness = 0
            } else {
                pose.tall -= 0.26 * settle(since, 17, 6)
                pose.openness = since < 0.5 ? 0 : since < 0.62 ? (since - 0.5) / 0.12 : pose.openness
            }
            let swing = 34 * settle(since, 15, 3.4)
            pose.leftAntenna = -swing
            pose.rightAntenna = swing
            pose.sign = since < 0.75 ? 0 : 1 - settle(since - 0.75, 13, 6)
            // Waves at first, and every now and then.
            let turn = since.truncatingRemainder(dividingBy: 8)
            if since > 0, turn > 1.3, turn < 2.7 {
                let strength = bump(turn - 1.3, 1.4)
                pose.rightAntenna += 26 * strength * sin(turn * 20)
                pose.tilt = 5 * strength
            }
        case .searching:
            pose.look = CGPoint(x: sin(time * 1.3), y: -0.35 + 0.25 * sin(time * 2.1))
            pose.leftAntenna = 9 * sin(time * 5)
            pose.rightAntenna = 9 * sin(time * 5 + 1.4)
            pose.sign = 0
        case .glad:
            pose.isGlad = true
            // Its antennas grow, its eyes open, and the sign comes last.
            let since = time - arrives
            pose.tall = 1 + 0.012 * sin(max(0, since) * 2.2)
            pose.antennas = since < 0 ? 0 : 1 - settle(since, 12, 7)
            pose.openness = max(0, min(1, (since - 0.12) / 0.22))
            pose.sign = since < 0.3 ? 0 : 1 - settle(since - 0.3, 11, 7)
            // Nods from time to time.
            let nod = bump(since.truncatingRemainder(dividingBy: 7) - 5, 0.9)
            pose.tilt = 4 * nod
            pose.leftAntenna = -9 * nod
            pose.rightAntenna = 9 * nod
        }
        if let gaze, mood != .glad { pose.look = gaze }
        return pose
    }
}

extension Mascot {
    /// Stands on the middle of the lower edge, as wide as `width`.
    func draw(_ pose: MascotPose, width: CGFloat, in space: GraphicsContext, size: CGSize) {
        var canvas = space
        canvas.translateBy(x: size.width / 2, y: size.height - pose.lift * width)
        canvas.scaleBy(x: width / pose.tall.squareRoot(), y: width * pose.tall)
        if pose.sign > 0.01 {
            var above = canvas
            above.translateBy(x: 0, y: -0.752)
            above.scaleBy(x: pose.sign, y: pose.sign)
            above.fill(USBSymbol().path(in: CGRect(x: -0.223, y: -0.105, width: 0.446, height: 0.21)),
                       with: .linearGradient(Gradient(colors: DomoLogo.grey), startPoint: CGPoint(x: 0, y: -0.105), endPoint: CGPoint(x: 0, y: 0.105)))
        }
        canvas.rotate(by: .degrees(pose.tilt))
        let green = GraphicsContext.Shading.linearGradient(Gradient(colors: DomoLogo.green), startPoint: CGPoint(x: 0, y: -height), endPoint: .zero)
        for (side, angle) in [(-1.0, pose.leftAntenna), (1.0, pose.rightAntenna)] where pose.antennas > 0.01 {
            // They turn around where they grow out of the head.
            let foot = CGPoint(x: side * (Self.tip.x - 0.12), y: -Self.tip.y + 0.208), way = angle * .pi / 180
            let along = CGPoint(x: side * 0.12 * pose.antennas, y: -0.208 * pose.antennas)
            var antenna = Path()
            antenna.move(to: foot)
            antenna.addLine(to: CGPoint(x: foot.x + along.x * cos(way) - along.y * sin(way), y: foot.y + along.x * sin(way) + along.y * cos(way)))
            canvas.stroke(antenna, with: green, style: StrokeStyle(lineWidth: self.antenna, lineCap: .round))
        }
        canvas.fill(head(inset: 0), with: green)
        for side in [-1.0, 1.0] {
            let middle = CGPoint(x: side * Self.gaze.x + pose.look.x * 0.045, y: -Self.gaze.y + pose.look.y * 0.04)
            if pose.isGlad {
                guard pose.openness > 0.02 else { continue }
                var smile = Path()
                smile.addArc(center: CGPoint(x: middle.x, y: middle.y + 0.02), radius: 0.05, startAngle: .degrees(270 - 70 * pose.openness), endAngle: .degrees(270 + 70 * pose.openness), clockwise: false)
                canvas.stroke(smile, with: .color(.white), style: StrokeStyle(lineWidth: 0.034, lineCap: .round))
            } else {
                let tall = eye * max(pose.openness, 0.12)
                canvas.fill(Path(ellipseIn: CGRect(x: middle.x - eye, y: middle.y - tall, width: eye * 2, height: tall * 2)), with: .color(.white))
            }
        }
    }
}

/// The mascot, which moves by itself for as long as it's shown. It has room to
/// jump above it.
struct LivingMascot: View {
    let mood: MascotPose.Mood
    var width: CGFloat = 84
    /// What it looks at, from -1 to 1 to the right and down.
    var gaze: CGPoint?
    @State private var came = Date()
    @State private var eyes = Eyes()

    /// They follow a little later, and don't jump.
    private final class Eyes {
        private var place = CGPoint.zero

        func follow(_ gaze: CGPoint?, from own: CGPoint) -> CGPoint {
            let goal = gaze ?? own
            place.x += (goal.x - place.x) * 0.22
            place.y += (goal.y - place.y) * 0.22
            return place
        }
    }

    var body: some View {
        CalmReader { isCalm in
            TimelineView(.animation(minimumInterval: 1.0 / 40, paused: isCalm)) { time in
                Canvas { canvas, size in
                    var pose = isCalm ? MascotPose.still(mood) : .at(time.date.timeIntervalSince(came), mood, gaze: gaze)
                    if mood == .searching { pose.sign = 0 }
                    if !isCalm { pose.look = eyes.follow(gaze, from: pose.look) }
                    Mascot().draw(pose, width: width, in: canvas, size: size)
                }
            }
        }
        .frame(width: width * 1.3, height: width * (mood == .searching ? 0.7 : mood == .glad ? 1.3 : 1.02))
        .accessibilityHidden(true)
    }
}
