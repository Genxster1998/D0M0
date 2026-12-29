//
//  FilesArt.swift
//  Domo
//
//  The drawing for FilesScene, as outlines, by day and by night.
//

import SwiftUI

nonisolated enum FilesArt {
    static let size = CGSize(width: 1440, height: 810)

    struct Colors: Sendable {
        var sky = (hex(0xDFE8EA), hex(0xE8EEF1))
        var far = hex(0xD3DDE1), middle = hex(0xDDE6E9), snow = hex(0xEEF2F7), shade = hex(0xDBE4EA)
        var line = hex(0xA3ADB8), tree = hex(0x8D98A3), shadow = hex(0xCFD8E2), flake = Color.white
        var limb = ink, limbEdge: Color?
        var white = Color.white, gray = hex(0xC9D1D8), paper = hex(0xFBFCFD), text = hex(0x8F99A3)
        var faceDark = hex(0xB3BFC9), faceLight = hex(0xDFE5EA), folder = hex(0xD5DFE1), folderBack = hex(0xC3CED2)
        var moon: Color?

        static let ink = hex(0x111316), orange = hex(0xEE6011), fold = hex(0xC94B08)
        static let day = Colors()
        static let night = Colors(
            sky: (hex(0x141A23), hex(0x222C39)),
            far: hex(0x263240), middle: hex(0x2B3847), snow: hex(0x34424F), shade: hex(0x2C3945),
            line: hex(0x5D6E7F), tree: hex(0x6B7C8D), shadow: hex(0x25303B), flake: hex(0xC6D3DF),
            limb: hex(0xE3E9EE), limbEdge: hex(0x12161B),
            white: hex(0xEEF2F5), gray: hex(0xB4BFC9), paper: hex(0xE9EEF1), text: hex(0x8F99A3),
            faceDark: hex(0x8798A6), faceLight: hex(0xCDD6DD), folder: hex(0xA9B8C0), folderBack: hex(0x8C9CA6),
            moon: hex(0xDFE7EC))

        private static func hex(_ value: Int) -> Color {
            Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
        }
    }

    // MARK: - The land

    private static let farHills = outline("M-20 348Q40 338 90 366Q190 372 320 356Q420 366 470 400Q620 410 790 388Q900 404 1000 398Q1110 330 1200 338Q1320 356 1460 340V560H-20Z")
    private static let hill = outline("M480 480Q700 400 860 404Q1000 416 1240 470L1100 560H560Z")
    private static let ground = outline("M-20 372Q110 376 200 410Q330 412 440 446Q640 500 830 494Q1050 470 1460 414V830H-20Z")
    private static let hollows = outline("M0 494Q200 480 412 524Q260 530 0 512Z M1010 606Q1200 560 1410 530Q1420 552 1250 598Z M0 656Q130 646 206 670Q90 684 0 668Z M640 536Q760 508 846 490Q800 540 700 548Z")
    private static let wind = outline("""
        M84 144C180 100 240 170 330 168M266 132Q310 152 370 148M138 190C220 180 260 226 342 220M368 162Q410 156 452 134\
        M660 138C770 190 850 100 972 110M750 178Q810 176 872 140M918 98Q980 82 1044 97M1060 178C1170 210 1230 116 1344 126\
        M1138 156Q1200 156 1240 122M1200 202C1280 180 1330 146 1414 174M1068 268C1140 270 1180 236 1250 218\
        M58 574C130 520 230 610 384 596M242 546Q280 570 334 570M284 612Q350 632 418 604M606 588C680 624 740 590 836 552\
        M640 536Q720 548 774 566M1086 568C1190 600 1240 540 1328 530M1176 556Q1270 540 1356 490M1020 606Q1130 610 1256 594\
        M112 680Q150 660 204 676M216 668Q240 656 264 668M758 634Q790 622 830 622M1084 696Q1120 682 1186 700M20 492Q220 480 412 524
        """)
    private static let tree = outline("M-9 0Q-3 -60 -3 -110L-6 -168M9 0Q3 -60 4 -100M0 -92L-34 -124L-36 -154M-20 -112L-44 -116M3 -84L40 -106L50 -90M26 -98L44 -134M-2 -120L24 -146L34 -150M-4 -140L-16 -158")
    private static let trees: [(x: Double, y: Double, scale: Double, side: Double)] = [(120, 414, 1, 1), (208, 414, 0.55, -1), (1346, 442, 0.95, -1), (1258, 440, 0.4, 1)]

    static func drawLand(in canvas: GraphicsContext, size: CGSize, colors: Colors) {
        var pen = Pen(canvas, size, colors)
        pen.canvas.fill(Path(CGRect(origin: .zero, size: Self.size)),
                        with: .linearGradient(Gradient(colors: [colors.sky.0, colors.sky.1]), startPoint: .zero, endPoint: CGPoint(x: 0, y: 810)))
        if let moon = colors.moon { pen.oval(1180, 110, 34, 34, moon) }
        pen.shape(farHills, colors.far, line: colors.line, 2.5)
        pen.shape(hill, colors.middle, line: colors.line, 2)
        pen.shape(ground, colors.snow, line: colors.line, 2.5)
        pen.shape(hollows, colors.shade)
        pen.stroke(wind, colors.line, 2.4)
        for place in trees {
            let transform = CGAffineTransform(translationX: place.x, y: place.y).scaledBy(x: place.scale * place.side, y: place.scale)
            pen.stroke(tree.applying(transform), colors.tree, 5.5 * place.scale)
        }
    }

    // MARK: - The two

    static func drawMeeting(_ pose: FilesPose, in canvas: GraphicsContext, size: CGSize, colors: Colors) {
        var pen = Pen(canvas, size, colors)
        for index in 0..<26 {
            let depth = Double(index % 3)
            let fallen = pose.snow * (120 + depth * 50)
            let x = Double((index * 389 + 70) % 1440) + fallen * 0.25
            let y = (Double(index * 173 + 24) + fallen).truncatingRemainder(dividingBy: 700)
            pen.oval(x, y, 2 + depth * 1.2, 2 + depth * 1.2, colors.flake.opacity(0.8))
        }

        var phone = pen, mac = pen
        phone.canvas.translateBy(x: -pose.away, y: 0)
        mac.canvas.translateBy(x: pose.away, y: 0)
        phone.oval(484, 728, 138, 17, colors.shadow)
        mac.oval(948, 729, 116, 16, colors.shadow)
        let phoneBob = legs(of: phone, hips: [CGPoint(x: 469, y: 536), CGPoint(x: 528, y: 536)], feet: [CGPoint(x: 442, y: 712), CGPoint(x: 550, y: 712)], lengths: (92, 90), away: pose.away, side: 1)
        let macBob = legs(of: mac, hips: [CGPoint(x: 962, y: 548), CGPoint(x: 922, y: 552)], feet: [CGPoint(x: 1006, y: 708), CGPoint(x: 900, y: 712)], lengths: (85, 83), away: pose.away, side: -1)
        phone.canvas.translateBy(x: 0, y: phoneBob)
        mac.canvas.translateBy(x: 0, y: macBob)

        drawPhone(phone, pose)
        drawMac(mac, pose)
        if !pose.isFiled { drawSheet(phone, pose) }

        phone.limb(from: CGPoint(x: 500, y: 388), to: pose.phoneHand, lengths: (118, 118), side: 1, width: 11)
        phone.hand(pose.phoneHand)
        mac.limb(from: CGPoint(x: 926, y: 368), to: pose.macHand, lengths: (108, 104), side: 1, width: 11)
        mac.hand(pose.macHand)
        if pose.handshake > 0 {
            pen.canvas.opacity = pose.handshake
            pen.canvas.translateBy(x: 0, y: pose.phoneHand.y - 472)
            pen.shape(clasp, colors.white, line: Colors.ink, 5)
            pen.shape(fingers, Colors.ink)
        }
    }

    /// Returns how much lower the body is.
    private static func legs(of pen: Pen, hips: [CGPoint], feet: [CGPoint], lengths: (Double, Double), away: Double, side: Double) -> Double {
        // A foot on the ground stays where it is while the body passes over it.
        let reach = 48.0, cycle = away / (reach * 4), walking = min(away / 110, 1)
        let bob = 7 * walking * abs(cos(cycle * 2 * .pi))
        for leg in 0..<2 {
            let part = (1 - cycle + 8 + Double(leg) / 2).truncatingRemainder(dividingBy: 1)
            var step = reach * (1 - part * 4), lift = 0.0
            if part >= 0.5 {
                let swing = (part - 0.5) * 2
                step = -reach * cos(swing * .pi)
                lift = 30 * sin(swing * .pi)
            }
            let middle = (hips[0].x + hips[1].x) / 2
            let x = feet[leg].x + (middle + step * side - feet[leg].x) * walking
            let ankle = CGPoint(x: x, y: feet[leg].y - lift * walking)
            pen.limb(from: CGPoint(x: hips[leg].x, y: hips[leg].y + bob), to: ankle, lengths: lengths, side: -side, width: 12)
            // At rest the left foot of the phone and the right one of the Mac point outwards.
            let turn = leg == 0 ? 38 * (1 - walking) + (part >= 0.5 ? 20 * walking * sin((part - 0.5) * 2 * .pi) : 0) : 0
            var foot = pen
            foot.canvas.translateBy(x: ankle.x, y: ankle.y)
            foot.canvas.scaleBy(x: side, y: 1)
            foot.canvas.rotate(by: .degrees(turn))
            foot.shape(shoe, pen.colors.limb, line: pen.colors.limbEdge ?? pen.colors.limb, 3)
        }
        return bob
    }

    private static let shoe = outline("M-7 -2Q6 -8 38 3Q43 13 22 14H-5Z")
    private static let clasp = outline("M700 478Q704 460 726 457Q748 460 752 476Q752 496 734 499Q708 500 700 478Z")
    private static let fingers = outline("M702 482Q712 478 728 490Q730 502 716 502Q702 496 702 482ZM722 464Q738 458 750 468Q752 478 742 476Q730 476 722 464Z")
    private static let sheet = outline("M-25 -36H15L26 -24V36H-25Z")
    private static let sheetText = outline("M15 -36V-24H26M-15 -20H4M-15 -8H15M-15 4H15M-15 16H8")

    private static func drawSheet(_ pen: Pen, _ pose: FilesPose) {
        var pen = pen
        pen.canvas.translateBy(x: pose.sheet.x, y: pose.sheet.y)
        pen.canvas.rotate(by: .degrees(pose.sheetAngle))
        pen.shape(sheet, pen.colors.paper, line: Colors.ink, 4.5)
        pen.stroke(sheetText, pen.colors.text, 3)
    }

    private static let scarfTail = outline("M466 372Q420 384 380 402L388 442Q440 440 470 408Z")
    private static let tailFringe = outline("M380 404L362 400M382 414L360 414M385 424L363 428M388 436L370 444")
    private static let phoneBody = outline("M456 372Q442 450 446 500Q452 548 508 548Q548 546 558 490Q568 430 574 372Z")
    private static let phoneSide = outline("M459 376Q445 450 449 498Q454 545 508 545Q532 544 545 524Q500 540 478 516Q460 470 476 376Z")
    private static let phonePapers = [
        outline("M664 408L692 432L628 532L610 524Z"), outline("M614 387L668 410L672 432L612 536L558 504Z"), outline("M668 410L656 426L674 432"),
    ]
    private static let phoneText = outline("M612 404L642 416M606 416L632 426M598 430L640 446M592 444L620 454M582 478L614 494M592 498L606 506")
    private static let scarfEnd = outline("M474 372Q478 420 466 464L508 472Q524 430 520 372Z")
    private static let endFringe = outline("M470 466L464 480M480 468L476 483M491 470L489 485M502 472L502 487")
    private static let scarfFold = outline("M496 392Q500 420 496 448")
    private static let antennas = outline("M483 170L500 214M607 178L586 214")
    private static let phoneHead = outline("M437 300Q438 192 546 190Q636 196 635 300Q632 322 604 330Q530 352 474 326Q440 314 437 300Z")
    private static let phoneCheek = outline("M441 299Q442 226 494 204Q452 250 468 306Q484 326 520 337Q494 334 474 322Q444 312 441 299Z")
    private static let scarf = outline("M462 326Q526 352 590 342Q594 366 584 380Q520 390 458 364Q454 340 462 326Z")
    private static let scarfLines = outline("M476 346Q490 354 504 357M560 366Q574 365 582 360")

    private static func drawPhone(_ pen: Pen, _ pose: FilesPose) {
        let colors = pen.colors
        let tail = pen.turned(pose.scarf, around: CGPoint(x: 468, y: 388))
        tail.shape(scarfTail, Colors.orange, line: Colors.ink, 5)
        tail.stroke(tailFringe, colors.limb, 4)
        pen.limb(from: CGPoint(x: 578, y: 382), to: CGPoint(x: 640, y: 486), lengths: (54, 72), side: 1, width: 10)
        pen.shape(phoneBody, colors.white, line: Colors.ink, 6)
        pen.shape(phoneSide, Colors.orange)
        for paper in phonePapers { pen.shape(paper, colors.paper, line: Colors.ink, 4.5) }
        pen.stroke(phoneText, colors.text, 3)
        pen.hand(CGPoint(x: 643, y: 492))
        pen.shape(scarfEnd, Colors.orange, line: Colors.ink, 5)
        pen.stroke(endFringe, Colors.ink, 4)
        pen.stroke(scarfFold, Colors.fold, 3)

        let head = pen.turned(pose.phoneTilt, around: CGPoint(x: 530, y: 340))
        head.stroke(antennas, Colors.ink, 19)
        head.stroke(antennas, colors.white, 9)
        head.shape(phoneHead, colors.white, line: Colors.ink, 6)
        head.shape(phoneCheek, colors.gray)
        head.oval(532, 262, 8.5, 12.5 * pose.phoneEyes, Colors.ink)
        head.oval(604, 262, 8, 12 * pose.phoneEyes, Colors.ink)
        head.mouth(from: CGPoint(x: 540, y: 301), to: CGPoint(x: 596, y: 301), depth: 10, laugh: pose.phoneLaugh)
        pen.shape(scarf, Colors.orange, line: Colors.ink, 6)
        pen.stroke(scarfLines, Colors.ink, 3)
    }

    private static let macPapers = [
        outline("M862 466L874 460L922 556L912 560Z"), outline("M866 446L930 420L962 460L930 560L914 552Z"), outline("M930 420L934 434L948 432"),
    ]
    private static let macText = outline("M884 450L920 436M890 462L926 448")
    private static let folderBack = outline("M960 456L990 440L1012 432L1020 440L1030 438L1043 520L930 566Z")
    private static let folder = outline("M898 482L912 476L916 466L952 454L964 464L1004 450L1000 540L926 566Z")
    private static let macHead = outline("M836 197L980 180Q994 180 996 194L1008 328Q1008 342 996 345L852 360Q836 360 834 346L819 214Q820 200 836 197Z")
    private static let macHalf = outline("M790 160H920Q894 214 892 283L922 281Q920 320 934 370H790Z")
    private static let macProfile = outline("M913 189Q893 230 892 283L922 281Q920 318 931 351")

    private static func drawMac(_ pen: Pen, _ pose: FilesPose) {
        let colors = pen.colors
        pen.limb(from: CGPoint(x: 928, y: 354), to: CGPoint(x: 940, y: 426), lengths: (37, 37), side: 1, width: 13)
        for paper in macPapers { pen.shape(paper, colors.paper, line: Colors.ink, 4.5) }
        pen.stroke(macText, colors.text, 3)
        pen.shape(folderBack, colors.folderBack, line: Colors.ink, 5)
        if pose.isFiled { drawSheet(pen, pose) }
        pen.shape(folder, colors.folder, line: Colors.ink, 5)
        pen.limb(from: CGPoint(x: 932, y: 362), to: CGPoint(x: 994, y: 536), lengths: (113, 95), side: -1, width: 11)
        pen.hand(CGPoint(x: 992, y: 541))

        let head = pen.turned(pose.macTilt, around: CGPoint(x: 928, y: 354))
        head.shape(macHead, colors.faceLight)
        var half = head
        half.canvas.clip(to: macHead)
        half.shape(macHalf, colors.faceDark)
        head.stroke(macHead, Colors.ink, 6)
        head.stroke(macProfile, Colors.ink, 5)
        head.mouth(from: CGPoint(x: 861, y: 303), to: CGPoint(x: 965, y: 291), depth: 21, laugh: pose.macLaugh)
        head.oval(866, 244, 6.5, 11.5 * pose.macEyes, Colors.ink)
        head.oval(941, 236, 6.5, 11.5 * pose.macEyes, Colors.ink)
    }

    // MARK: - Drawing

    private struct Pen {
        var canvas: GraphicsContext
        let colors: Colors

        init(_ canvas: GraphicsContext, _ size: CGSize, _ colors: Colors) {
            self.canvas = canvas
            self.colors = colors
            self.canvas.scaleBy(x: size.width / FilesArt.size.width, y: size.height / FilesArt.size.height)
        }

        func turned(_ degrees: Double, around point: CGPoint) -> Pen {
            var pen = self
            pen.canvas.translateBy(x: point.x, y: point.y)
            pen.canvas.rotate(by: .degrees(degrees))
            pen.canvas.translateBy(x: -point.x, y: -point.y)
            return pen
        }

        func stroke(_ path: Path, _ color: Color, _ width: Double) {
            canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }

        func shape(_ path: Path, _ color: Color, line: Color? = nil, _ width: Double = 0) {
            canvas.fill(path, with: .color(color))
            if let line { stroke(path, line, width) }
        }

        func oval(_ x: Double, _ y: Double, _ across: Double, _ up: Double, _ color: Color) {
            canvas.fill(Path(ellipseIn: CGRect(x: x - across, y: y - up, width: across * 2, height: up * 2)), with: .color(color))
        }

        func hand(_ point: CGPoint) {
            oval(point.x, point.y, 15, 15, Colors.ink)
            oval(point.x, point.y, 12, 12, colors.limb)
        }

        func limb(from start: CGPoint, to end: CGPoint, lengths: (Double, Double), side: Double, width: Double) {
            let bend = FilesArt.joint(from: start, to: end, lengths: lengths, side: side)
            let before = CGPoint(x: bend.x + (start.x - bend.x) * 0.25, y: bend.y + (start.y - bend.y) * 0.25)
            let after = CGPoint(x: bend.x + (end.x - bend.x) * 0.25, y: bend.y + (end.y - bend.y) * 0.25)
            var path = Path()
            path.move(to: start)
            path.addLine(to: before)
            path.addQuadCurve(to: after, control: bend)
            path.addLine(to: end)
            if let edge = colors.limbEdge { stroke(path, edge, width + 7) }
            stroke(path, colors.limb, width)
        }

        func mouth(from start: CGPoint, to end: CGPoint, depth: Double, laugh: Double) {
            let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            var path = Path()
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: middle.x, y: middle.y + depth * 2 + 26 * laugh))
            if laugh > 0.02 {
                path.addQuadCurve(to: start, control: CGPoint(x: middle.x, y: middle.y + depth * 2 * (1 - laugh)))
                canvas.fill(path, with: .color(Colors.ink))
            }
            stroke(path, Colors.ink, 5)
        }
    }

    /// The knee or elbow between two points. `side` is 1 if it's on the right, seen from the start.
    static func joint(from start: CGPoint, to end: CGPoint, lengths: (Double, Double), side: Double) -> CGPoint {
        let x = end.x - start.x, y = end.y - start.y
        let distance = max(hypot(x, y), 1)
        let along = min(max((lengths.0 * lengths.0 - lengths.1 * lengths.1 + distance * distance) / (2 * distance), 0), distance)
        let out = max(lengths.0 * lengths.0 - along * along, 0).squareRoot() * side
        return CGPoint(x: start.x + (x * along - y * out) / distance, y: start.y + (y * along + x * out) / distance)
    }

    /// Reads an outline as SVG writes it, with M, L, H, V, C, Q and Z.
    static func outline(_ text: String) -> Path {
        var path = Path(), command: Character = "M", numbers: [Double] = []
        func finish() {
            var last = path.currentPoint ?? .zero
            func point(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
            switch (command, numbers.count) {
            case ("M", 2): path.move(to: point(0))
            case ("L", 2): path.addLine(to: point(0))
            case ("H", 1): last.x = numbers[0]; path.addLine(to: last)
            case ("V", 1): last.y = numbers[0]; path.addLine(to: last)
            case ("Q", 4): path.addQuadCurve(to: point(2), control: point(0))
            case ("C", 6): path.addCurve(to: point(4), control1: point(0), control2: point(2))
            case ("Z", 0): path.closeSubpath()
            default: assertionFailure("Not an outline: \(command) \(numbers)")
            }
            numbers = []
        }
        var number = "", hasStarted = false
        for character in text + " " {
            if !number.isEmpty, character.isLetter || character.isWhitespace {
                numbers.append(Double(number) ?? 0)
                number = ""
            }
            if character.isLetter {
                if hasStarted { finish() }
                command = character
                hasStarted = true
            } else if !character.isWhitespace {
                number.append(character)
            }
        }
        if hasStarted { finish() }
        return path
    }
}
