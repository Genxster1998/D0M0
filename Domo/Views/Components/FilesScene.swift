//
//  FilesScene.swift
//  Domo
//
//  A phone and a Mac meet in the snow, and a sheet of paper changes hands. It
//  plays once and rests on the handshake.
//

import SwiftUI

struct FilesScene: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?
    @State private var isOver = false

    var body: some View {
        let colors: FilesArt.Colors = colorScheme == .dark ? .night : .day
        ZStack {
            // Apart from what moves, so it's drawn only once.
            Canvas { canvas, size in FilesArt.drawLand(in: canvas, size: size, colors: colors) }
            TimelineView(.animation(paused: isOver || reduceMotion)) { timeline in
                let time = isOver || reduceMotion ? FilesPose.end : start.map { timeline.date.timeIntervalSince($0) } ?? 0
                Canvas { canvas, size in FilesArt.drawMeeting(FilesPose(at: time), in: canvas, size: size, colors: colors) }
            }
        }
        .aspectRatio(FilesArt.size.width / FilesArt.size.height, contentMode: .fit)
        .mask(LinearGradient(stops: Self.fade, startPoint: .leading, endPoint: .trailing))
        .mask(LinearGradient(stops: Self.fade, startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
        .task {
            guard !isOver else { return }
            start = .now
            try? await Task.sleep(for: .seconds(FilesPose.end))
            isOver = true
        }
    }

    private static let fade: [Gradient.Stop] = [
        .init(color: .clear, location: 0), .init(color: .black, location: 0.12),
        .init(color: .black, location: 0.88), .init(color: .clear, location: 1),
    ]
}

/// Where everything is at a moment.
nonisolated struct FilesPose {
    static let end = 4.6

    /// How far each still has to walk.
    let away: Double
    let phoneHand, macHand, sheet: CGPoint
    let sheetAngle: Double
    /// The sheet is behind the front of the folder.
    let isFiled: Bool
    let handshake: Double
    let phoneLaugh, macLaugh: Double
    let phoneEyes, macEyes: Double
    let phoneTilt, macTilt: Double
    let scarf: Double
    let snow: Double

    init(at time: Double) {
        let time = min(max(time, 0), Self.end)
        let walked = min(time / 1.6, 1)
        // Even at first, then slower until they stand.
        away = 640 * (walked < 0.6 ? 1 - walked * 1.25 : 1.5625 * pow(1 - walked, 2))

        let give = Self.ease(time, 1.75, 2.2), take = Self.ease(time, 2.0, 2.4)
        let file = Self.ease(time, 2.55, 3.05), shake = Self.ease(time, 3.15, 3.55)
        // Two nods of the hands, that fade out.
        let nod = time > 3.55 ? sin((time - 3.55) * 13) * 13 * pow(max(0, 1 - (time - 3.55) / 0.95), 1.5) : 0
        let swing = sin(away / 208 * 2 * .pi) * 20 * min(away / 120, 1)

        var hand = Self.mix(CGPoint(x: 604, y: 474), CGPoint(x: 706, y: 466), give)
        hand = Self.mix(hand, CGPoint(x: 650, y: 482), file)
        phoneHand = Self.mix(hand, CGPoint(x: 712, y: 472 + nod), shake)

        hand = Self.mix(CGPoint(x: 884 + swing, y: 512), CGPoint(x: 748, y: 466), take)
        hand = Self.mix(hand, CGPoint(x: 902, y: 462), file)
        macHand = Self.mix(hand, CGPoint(x: 742, y: 472 + nod), shake)

        sheet = Self.mix(Self.mix(CGPoint(x: 616, y: 462), CGPoint(x: 727, y: 458), give), CGPoint(x: 906, y: 482), file)
        sheetAngle = 26 - 34 * give - 16 * file
        isFiled = file > 0.5

        handshake = Self.ease(time, 3.45, 3.6)
        phoneLaugh = Self.ease(time, 1.45, 1.65) - Self.ease(time, 2.5, 2.7)
        macLaugh = Self.ease(time, 2.85, 3.05) - Self.ease(time, 3.95, 4.15)
        phoneEyes = Self.blink(time, at: 1.4) * Self.blink(time, at: 3.1)
        macEyes = Self.blink(time, at: 2.1) * Self.blink(time, at: 3.7)
        phoneTilt = 4 * (Self.ease(time, 1.6, 2.0) - Self.ease(time, 2.6, 3.1))
        macTilt = -4 * (Self.ease(time, 2.0, 2.4) - Self.ease(time, 3.0, 3.4))
        let rest = 1 - time / Self.end
        scarf = sin(time * 8) * 7 * min(1, rest * 2)
        snow = 1 - rest * rest
    }

    private static func ease(_ time: Double, _ from: Double, _ to: Double) -> Double {
        let part = min(max((time - from) / (to - from), 0), 1)
        return part * part * (3 - 2 * part)
    }

    private static func blink(_ time: Double, at moment: Double) -> Double { min(1, max(0.1, abs(time - moment) / 0.09)) }

    private static func mix(_ from: CGPoint, _ to: CGPoint, _ part: Double) -> CGPoint {
        CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
    }
}

#Preview {
    FilesScene().frame(width: 480).padding()
}
