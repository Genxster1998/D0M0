//
//  MirrorWindowTests.swift
//  DomoTests
//
//  Typing, buttons and window places.
//

import AppKit
import Testing
@testable import Domo

struct TypingTests {
    @Test func plainText() {
        #expect(TypedText.parts(of: "Hello, World!") == [.keys("Hello, World!")])
        #expect(TypedText.parts(of: "one\ntwo\tthree") == [.keys("one"), .enter, .keys("two"), .tab, .keys("three")])
        #expect(TypedText.parts(of: "").isEmpty)
    }

    /// Android's injected keyboard knows accents but no other scripts.
    @Test func otherText() {
        #expect(TypedText.parts(of: "héé 👍 ok") == [.keys("héé "), .paste("👍"), .keys(" ok")])
        #expect(TypedText.parts(of: "नमस्ते") == [.paste("नमस्ते")])
        // An accent typed as a separate mark is the same letter.
        #expect(TypedText.parts(of: "e\u{301}") == [.keys("é")])
    }

    @Test func pastedTextIsKnownForAWhile() {
        let pasted = PastedText()
        pasted.remember("👍")
        #expect(pasted.contains("👍"))
        #expect(!pasted.contains("something copied on the phone"))
    }

    private func stroke(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ characters: String? = nil) -> KeyMap.Stroke? {
        KeyMap.stroke(keyCode: code, modifiers: modifiers, characters: characters)
    }

    @Test func keys() {
        #expect(stroke(36) == .init(key: .enter))
        #expect(stroke(51) == .init(key: .backspace))
        #expect(stroke(123, .shift) == .init(key: .left, meta: .shift))
        // Text goes through the Mac's input methods.
        #expect(stroke(0, [], "a") == nil)
        #expect(stroke(0, .option, "å") == nil)
    }

    @Test func macHabits() {
        #expect(stroke(123, .option) == .init(key: .left, meta: .control))
        #expect(stroke(51, .option) == .init(key: .backspace, meta: .control))
        #expect(stroke(123, .command) == .init(key: .moveHome))
        #expect(stroke(124, [.command, .shift]) == .init(key: .moveEnd, meta: .shift))
        #expect(stroke(126, .command) == .init(key: .moveHome, meta: .control))
        #expect(stroke(8, .control, "c") == .init(key: AndroidKey(31), meta: .control))
        #expect(stroke(8, [.command, .control], "c") == nil)
    }
}

@MainActor
struct RailTests {
    private let kinds = MirrorSession.Kind.allCases

    private func all(_ kind: MirrorSession.Kind) -> [[MirrorAction]] {
        MirrorAction.rail(for: kind, showing: Set(MirrorAction.allCases))
    }

    @Test(arguments: [40.0, 60, 90, 120, 200, 300, 500, 900], ButtonSize.allCases)
    func buttonsFit(room: Double, size: ButtonSize) {
        for kind in kinds {
            for look in ButtonLook.allCases {
                let layout = RailLayout(all(kind), button: size.side, spacing: look.spacing, room: room)
                // The menu with everything stays, however short the window is.
                if room > size.side + 2 * RailLayout.padding { #expect(layout.size.height <= room) }
                #expect(!layout.groups.contains { $0.isEmpty })
                // The last one to go.
                if let first = layout.groups.first { #expect(first.first == .back) }
            }
        }
    }

    /// Three buttons, a line, two buttons, a line, and the menu.
    @Test func heightCountsEverything() {
        let groups: [[MirrorAction]] = [[.back, .home, .recents], [.volumeUp, .volumeDown]]
        #expect(RailLayout(groups, button: 24, room: 500).size.height == 6 * 24 + 2 * RailLayout.gap + 2 * RailLayout.padding)
        #expect(RailLayout(groups, button: 24, spacing: 3, room: 500).size.height == 6 * 24 + 3 * 3 + 2 * RailLayout.gap + 2 * RailLayout.padding)
        #expect(RailLayout([], button: 24, spacing: 3, room: 500).size.height == 24 + 2 * RailLayout.padding)
    }

    @Test func allButtonsWithRoom() {
        #expect(MirrorAction.fitting(all(.screen), height: 1000, button: 24, spacing: 3, gap: 9) == all(.screen))
        #expect(MirrorAction.fitting(all(.screen), height: 0, button: 24, spacing: 3, gap: 9).isEmpty)
    }

    @Test func onlyWhatAppliesCanBeChosen() {
        for kind in kinds {
            let choices = MirrorAction.choices(for: kind).flatMap { $0 }
            #expect(Set(choices).count == choices.count)
            for action in MirrorAction.allCases { #expect(choices.contains(action) == action.applies(to: kind), "\(action) in \(kind)") }
            #expect(MirrorAction.usual(for: kind).isSubset(of: choices))
            #expect(MirrorAction.usual(for: kind).isSuperset(of: [.copyScreenshot, .saveScreenshot, .record, .power]))
        }
    }

    @Test func buttonsCanBeLeftOut() throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MirrorSettings(defaults: defaults)
        settings.setShows(false, .power, in: .app)
        settings.setShows(true, .startOver, in: .app)
        #expect(settings.shows(.power, in: .screen) && !settings.shows(.power, in: .app))
        let again = MirrorSettings(defaults: defaults)
        #expect(!again.shows(.power, in: .app) && again.shows(.startOver, in: .app) && again.shows(.power, in: .screen))
        let shown = MirrorAction.rail(for: .app, showing: again.buttons[.app] ?? []).flatMap { $0 }
        #expect(shown.last == .startOver && !shown.contains(.power))
        again.resetWindows()
        #expect(MirrorSettings(defaults: defaults).buttons[.app] == MirrorAction.usual(for: .app))
    }

    /// Buttons chosen in a version that had no recordings yet.
    @Test func newButtonsJoinTheChosenOnes() throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["back", "power"], forKey: "mirror_buttons_app")
        let settings = MirrorSettings(defaults: defaults)
        #expect(settings.buttons[.app] == [.back, .power, .record])
        #expect(settings.buttons[.screen] == MirrorAction.usual(for: .screen))
        // Left out by choice, it doesn't come back.
        settings.setShows(false, .record, in: .app)
        #expect(MirrorSettings(defaults: defaults).buttons[.app] == [.back, .power])
    }

    /// Two actions of the same kind of window can't share a shortcut, nor take
    /// the ones the window needs itself.
    @Test func shortcutsAreFree() {
        for kind in kinds {
            let used = MirrorAction.allCases.filter { $0.applies(to: kind) }.compactMap(\.shortcut).map { "\($0.shifted ? "shift-" : "")\($0.key)" }
            #expect(Set(used).count == used.count)
            #expect(Set(used).isDisjoint(with: ["w", "m", "q", "c", "x", "v", "a", "z", "shift-s", ","]))
        }
    }
}

@MainActor
struct WindowLayoutTests {
    private func layout(_ bar: MirrorLayout.Place, _ rail: MirrorLayout.Place, _ side: RailSide) -> MirrorLayout {
        MirrorLayout(size: CGSize(width: 400, height: 700), bar: bar, rail: rail, side: side, railSize: CGSize(width: 34, height: 300))
    }

    @Test(arguments: RailSide.allCases)
    func everythingHasItsPlace(side: RailSide) {
        for bar in [MirrorLayout.Place.beside, .over, .away] {
            for rail in [MirrorLayout.Place.beside, .over, .away] {
                let layout = layout(bar, rail, side)
                let window = CGRect(origin: .zero, size: layout.size)
                #expect(window.contains(layout.picture))
                #expect(layout.picture.width + layout.room.width == 400 && layout.picture.height + layout.room.height == 700)
                switch bar {
                case .beside: #expect(layout.barFrame.minY == layout.picture.maxY && layout.barFrame.maxY == 700)
                case .over: #expect(layout.picture.contains(layout.picture.intersection(layout.barFrame)) && layout.barFrame.maxY == 700)
                case .away: #expect(!layout.barFrame.intersects(window))
                }
                switch rail {
                case .beside: #expect(!layout.railFrame.intersects(layout.picture) && window.contains(layout.railFrame))
                case .over: #expect(layout.picture.contains(layout.railFrame))
                case .away: #expect(!layout.railFrame.intersects(window))
                }
                if rail != .away { #expect((layout.railFrame.midX < 200) == (side == .left)) }
            }
        }
    }

    @Test func titleBarIsAsTallAsTheMacs() {
        #expect((22...60).contains(MirrorMetrics.barHeight))
    }

    @Test func filesAreNamedAfterTheWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 21, minute: 4, second: 33)))
        let first = MirrorSettings.newFile(for: "Clock: 1/2", type: "png", in: folder, at: date)
        #expect(first.lastPathComponent == "Clock- 1-2 2026-12-25 at 21.04.33.png")
        try Data().write(to: first)
        #expect(MirrorSettings.newFile(for: "Clock: 1/2", type: "png", in: folder, at: date).lastPathComponent == "Clock- 1-2 2026-12-25 at 21.04.33 2.png")
        #expect(MirrorSettings.newFile(for: "Clock: 1/2", type: "mp4", in: folder, at: date).lastPathComponent == "Clock- 1-2 2026-12-25 at 21.04.33.mp4")
    }

    @Test func filmsTellHowLongTheyAre() {
        #expect(RecordingMark.time(0) == "0:00" && RecordingMark.time(7.1) == "0:07")
        #expect(RecordingMark.time(750) == "12:30" && RecordingMark.time(3723) == "1:02:03")
    }

    @Test func screenshotsGoToPicturesAndFilmsToMovies() throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MirrorSettings(defaults: defaults)
        #expect(settings.screenshotFolder == .picturesDirectory && settings.recordingFolder == .moviesDirectory)
        settings.chosenFolder = URL(fileURLWithPath: "/tmp", isDirectory: true)
        let again = MirrorSettings(defaults: defaults)
        #expect(again.screenshotFolder.path == "/tmp" && again.recordingFolder.path == "/tmp")
        settings.chosenFolder = nil
        #expect(MirrorSettings(defaults: defaults).screenshotFolder == .picturesDirectory)
    }
}

struct PlacementTests {
    private let room = CGRect(x: 0, y: 0, width: 1440, height: 860)
    private let size = CGSize(width: 390, height: 780)

    /// Opens one window after the other, the way the app does, and moves the
    /// earlier ones when it's told to.
    private func open(_ sizes: [CGSize], in rooms: [CGRect]? = nil) -> [CGRect] {
        var frames: [CGRect] = []
        for size in sizes {
            let plan = MirrorPlacement.plan(for: [size], beside: frames.map { .init(frame: $0) }, in: rooms ?? [room])
            for (index, frame) in plan.moves { frames[index] = frame }
            frames.append(plan.frame)
        }
        return frames
    }

    private func overlap(_ frames: [CGRect]) -> Bool {
        frames.indices.contains { first in frames.indices.contains { $0 > first && frames[$0].intersects(frames[first]) } }
    }

    @Test func theFirstWindowIsInTheMiddle() {
        #expect(open([size]) == [CGRect(x: 525, y: 40, width: 390, height: 780)])
    }

    /// The next one goes right next to it, then one to its other side.
    @Test func theOthersGoNextToIt() {
        let frames = open([size, size, size])
        #expect(frames.map(\.minX) == [525, 923, 127] && frames.allSatisfy { $0.minY == 40 })
        #expect(!overlap(frames) && frames.allSatisfy(room.contains))
    }

    /// One in the middle leaves no gap wide enough at either side, so it moves
    /// a little.
    @Test func windowsMakeRoom() {
        let frames = open([size, CGSize(width: 600, height: 780)])
        #expect(frames == [CGRect(x: 221, y: 40, width: 390, height: 780), CGRect(x: 619, y: 40, width: 600, height: 780)])
    }

    /// Nobody likes a window that jumps away from where they put it.
    @Test func aChosenPlaceIsKept() {
        let first = CGRect(x: 420, y: 40, width: 470, height: 780)
        let plan = MirrorPlacement.plan(for: [CGSize(width: 560, height: 780), size], beside: [.init(frame: first, isFixed: true)], in: [room])
        #expect(plan.moves.isEmpty)
        // Rather smaller than on top of it.
        #expect(plan.frame.size == size && !plan.frame.intersects(first))
    }

    @Test func anotherScreenHasRoom() {
        let other = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let first = CGRect(x: 200, y: 20, width: 1000, height: 820)
        let plan = MirrorPlacement.plan(for: [size], beside: [.init(frame: first, isFixed: true)], in: [room, other])
        #expect(other.contains(plan.frame) && plan.frame.midX == other.midX)
    }

    /// With no room left anywhere, the title bars below stay in sight.
    @Test func aFullScreenHidesNoTitleBar() {
        let first = CGRect(x: 0, y: 0, width: 1440, height: 860)
        let plan = MirrorPlacement.plan(for: [size], beside: [.init(frame: first, isFixed: true)], in: [room])
        #expect(room.contains(plan.frame) && plan.frame.size == size)
        #expect(plan.frame.maxY <= first.maxY - MirrorPlacement.handle)
    }

    /// Next to Domo's main window if there's room, and otherwise in front of
    /// it, in the middle and as large as ever.
    @Test func theMainWindowIsSparedIfPossible() {
        let main = CGRect(x: 120, y: 60, width: 1000, height: 680), wide = CGRect(x: 0, y: 0, width: 2048, height: 1018)
        let beside = MirrorPlacement.plan(for: [size], beside: [], sparing: [main], in: [wide])
        #expect(beside == .init(frame: CGRect(x: 1128, y: 119, width: 390, height: 780)))
        let next = MirrorPlacement.plan(for: [size], beside: [.init(frame: beside.frame)], sparing: [main], in: [wide])
        #expect(!next.frame.intersects(main) && !next.frame.intersects(beside.frame) && next.moves.isEmpty)
        #expect(MirrorPlacement.plan(for: [size], beside: [], sparing: [main], in: [room]).frame == open([size])[0])
    }

    @Test func aSpotNearAPoint() throws {
        let taken = CGRect(x: 600, y: 200, width: 300, height: 400)
        let spot = try #require(MirrorPlacement.spot(for: CGSize(width: 200, height: 200), near: CGPoint(x: 700, y: 400), beside: [taken], in: room))
        #expect(!spot.intersects(taken) && room.contains(spot))
        #expect(spot.maxX == taken.minX - MirrorPlacement.gap)
        #expect(MirrorPlacement.spot(for: CGSize(width: 1441, height: 10), beside: [], in: room) == nil)
    }

    @Test func rows() {
        let sizes = Array(repeating: size, count: 3) + [CGSize(width: 500, height: 300)]
        func scaled(_ scale: CGFloat) -> [CGSize] { sizes.map { CGSize(width: ($0.width * scale).rounded(), height: ($0.height * scale).rounded()) } }
        let three = MirrorPlacement.rows(in: room) { Array(scaled($0).prefix(3)) }
        #expect(three.map(\.size) == Array(repeating: size, count: 3) && three[1].midX == room.midX)
        #expect(three[1].minX == three[0].maxX + 8 && three[2].minX == three[1].maxX + 8)
        // No room for the fourth: a second row, and all of them smaller.
        let four = MirrorPlacement.rows(in: room, sizes: scaled)
        #expect(four.count == 4 && !overlap(four) && four.allSatisfy(room.insetBy(dx: -1, dy: -1).contains), "\(four)")
        #expect(four[0].width < size.width)
        // Far too many are still in reach.
        let many = MirrorPlacement.rows(in: room) { scale in (0..<40).map { _ in CGSize(width: 390 * scale, height: 780 * scale) } }
        #expect(many.count == 40 && many.allSatisfy(room.insetBy(dx: -1, dy: -1).contains))
        #expect(MirrorPlacement.rows(in: room) { _ in [] }.isEmpty)
    }
}

struct LagTests {
    /// The phone's clock started at another moment than the Mac's.
    private let offset = 5000.0

    @Test func steadyPicturesAreFine() {
        var meter = LagMeter()
        for number in 0..<3000 {
            let time = Double(number) / 60
            // Up to a quarter of a second late, now and then.
            let late = number % 100 < 5 ? 0.25 : 0.02
            let isBehind = meter.isBehind(sent: time, received: time + offset + late)
            #expect(!isBehind)
        }
    }

    @Test func aShortStallIsForgiven() {
        var meter = LagMeter()
        for number in 0..<900 {
            let time = Double(number) / 60
            let late = (300..<400).contains(number) ? 2.0 : 0.02
            let isBehind = meter.isBehind(sent: time, received: time + offset + late)
            #expect(!isBehind)
        }
    }

    @Test func aConnectionThatCannotKeepUpIsNoticed() {
        var meter = LagMeter()
        var noticed: Double?
        for number in 0..<1800 where noticed == nil {
            let time = Double(number) / 60
            // Each picture later than the one before.
            if meter.isBehind(sent: time, received: time * 1.3 + offset) { noticed = time }
        }
        #expect(noticed != nil)
    }
}
