//
//  ScanWindowTests.swift
//  DomoTests
//
//  The camera of a pretend phone, and the scan window from the first picture to
//  the file.
//

import AppKit
import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import Domo

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ScanCameraTests {
    private let usb = "A1B2C3D4E5F", tailscale = "100.90.1.2:5555"

    private func newCamera(on bench: Bench, at serial: String? = nil) async throws -> ScanCamera {
        bench.phone.plugIn(serial ?? usb, usb: serial == nil)
        return ScanCamera(link: try await bench.link(), client: bench.phone.client, settings: bench.settings)
    }

    @Test func showsWhatTheCameraSees() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let camera = try await newCamera(on: bench)
        #expect(camera.phase == .off && !camera.isOn)
        camera.start()
        #expect(camera.phase == .starting)
        try #require(await eventually { camera.isLive })
        #expect(camera.size == CGSize(width: 1280, height: 960) && camera.output.picture != nil && camera.route?.kind == .usb)
        let options = try #require(bench.phone.newestOptions)
        #expect(options["video_source"] == "camera" && options["camera_facing"] == "back" && options["camera_ar"] == "4:3")
        #expect(options["video_codec"] == "h265" && options["max_size"] == "4096" && options["max_fps"] == "15")
        #expect(options["audio"] == "false" && options["keep_active"] != "true" && options["power_on"] != "true" && options["camera_torch"] == nil)
        camera.stop()
        #expect(camera.phase == .off)
        try #require(await eventually { bench.phone.runningServers == 0 })
    }

    /// Less of everything over a connection that carries less.
    @Test func lighterFromAfar() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let camera = try await newCamera(on: bench, at: tailscale)
        camera.start()
        try #require(await eventually { camera.isLive })
        #expect(bench.phone.newestOptions?["max_size"] == "2560" && bench.phone.newestOptions?["video_bit_rate"] == "10000000")
        camera.stop()
    }

    @Test func lightAndZoom() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let camera = try await newCamera(on: bench)
        camera.start()
        try #require(await eventually { camera.isLive })
        camera.setLight(true)
        camera.zoom(by: 3)
        camera.zoom(by: -5)
        #expect(camera.isLit && camera.zoomSteps == 0 && camera.magnification == 1)
        camera.zoom(by: 100)
        #expect(camera.zoomSteps == ScanCamera.zoomRange.upperBound && camera.magnification > 7)
        try #require(await eventually { bench.phone.messages(19).count == 3 + camera.zoomSteps })
        #expect(bench.phone.messages(18) == [Data([1])] && bench.phone.messages(20).count == 3)
        camera.zoom(by: 4 - camera.zoomSteps)

        // A lost connection comes back the way it was.
        bench.phone.unplug(usb)
        try #require(await eventually { camera.phase == .waiting })
        bench.phone.plugIn(usb, usb: true)
        try #require(await eventually { camera.isLive })
        #expect(bench.phone.newestOptions?["camera_torch"] == "true" && bench.phone.newestOptions?["camera_zoom"] == "1.274")

        // The one in front has no light.
        camera.turnAround()
        #expect(camera.isFront && !camera.isLit && camera.zoomSteps == 0 && camera.phase == .starting)
        try #require(await eventually { camera.isLive })
        #expect(bench.phone.newestOptions?["camera_facing"] == "front" && bench.phone.newestOptions?["camera_zoom"] == nil)
        #expect(bench.phone.runningServers == 1)
        camera.stop()
    }

    @Test func volumeButtons() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let camera = try await newCamera(on: bench)
        var presses = 0
        camera.onButton = { presses += 1 }
        camera.start()
        try #require(await eventually { camera.isLive && bench.phone.hasButtonListener })
        bench.phone.press("KEY_VOLUMEUP")
        bench.phone.press("KEY_POWER")
        bench.phone.press("KEY_VOLUMEDOWN")
        try #require(await eventually { presses == 2 })
        camera.buzz()
        try #require(await eventually { bench.phone.requests.contains { $0.contains("vibrator_manager") } })
        camera.stop()
        bench.phone.press("KEY_VOLUMEUP")
        try await Task.sleep(for: .milliseconds(200))
        #expect(presses == 2)
        #expect(!VolumeButtons.isPress("/dev/input/event2: EV_KEY       KEY_VOLUMEUP         UP") && !VolumeButtons.isPress(""))
    }

    /// A phone that never sends a picture, and one that is too old.
    @Test func givesUp() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.isBlank = true
        let camera = try await newCamera(on: bench)
        camera.patience = 0.2
        camera.start()
        try #require(await eventually(within: 20) { if case .failed = camera.phase { true } else { false } })
        #expect(!camera.isOn)
        bench.phone.isBlank = false
        camera.start()
        try #require(await eventually { camera.isLive })
        // It might have been the codec.
        #expect(bench.phone.newestOptions?["video_codec"] == "h264")
        camera.stop()
    }

    @Test func whatWentWrong() {
        #expect(ScanCamera.explanation(for: "java.io.IOException: Camera error: 1").contains("Another app"))
        #expect(ScanCamera.explanation(for: "CameraAccessException: CAMERA_IN_USE (4)").contains("Another app"))
        #expect(ScanCamera.explanation(for: "Camera error: 3").contains("doesn't let"))
        #expect(ScanCamera.explanation(for: "Camera error: 5").contains("doesn't work"))
        #expect(ScanCamera.explanation(for: "No matching camera found").contains("doesn't have"))
        #expect(ScanCamera.explanation(for: "Something else") == "Something else")
        #expect(!ScanCamera.explanation(for: nil).isEmpty)
    }
}

/// A scan with a pretend phone, which files into a folder of its own.
@MainActor
private final class ScanBench {
    let bench: Bench
    let model: ScanModel
    let folder: URL

    /// `page` lies on the table in front of the phone's camera.
    init(_ page: SamplePage?, isAutomatic: Bool, mode: ScanMode = .document) async throws {
        bench = try Bench()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-scan-\(UUID().uuidString)", isDirectory: true)
        bench.settings.chosenFolder = folder
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let settings = ScanSettings(defaults: bench.defaults)
        (settings.isAutomatic, settings.clicks, settings.mode) = (isAutomatic, false, mode)
        try bench.phone.point(at: ScanBench.scene(page))
        model = ScanModel(camera: ScanCamera(link: try await bench.link(), client: bench.phone.client, settings: bench.settings), settings: settings, storage: bench.settings)
        model.isVisible = true
        model.open()
        try #require(await eventually(within: 10) { self.model.camera.isLive })
    }

    static func scene(_ page: SamplePage?) throws -> SampleVideo {
        let size = CGSize(width: 960, height: 1280), corners = SamplePage.corners(tilt: 12, spin: 4, distance: 370, in: size)
        let photo = try page.map { try $0.photo(at: corners, size: size) } ?? SamplePage.table(size: size)
        return try SampleVideo(of: [SamplePage.picture(of: photo)])
    }

    /// Takes a picture and waits for the page.
    func take() async throws {
        let count = model.count
        #expect(model.press(.shoot))
        try #require(await eventually(within: 10) { self.model.count == count + 1 })
        await model.settle()
        try #require(model.pages.count == count + 1)
    }

    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    func close() {
        model.close()
        bench.close()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
struct ScanModelTests {
    /// Nobody touches anything until the file is saved.
    @Test func scansByItself() async throws {
        let scan = try await ScanBench(.agreement, isAutomatic: true), model = scan.model
        defer { scan.close() }
        let start = Date()
        try #require(await eventually(within: 20) { model.count == 1 }, "the page wasn't taken")
        print("[scan] taken after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        await model.settle()
        print("[scan] read: \(model.text().replacingOccurrences(of: "\n", with: " | "))")
        // It isn't taken again as long as it lies there.
        try await Task.sleep(for: .seconds(2.5))
        #expect(model.count == 1 && model.watch.isDone && model.flashes == 1 && model.hint?.hasPrefix("Got it") == true)
        #expect(model.text().contains("Rental"))

        // The next one on top of it.
        try scan.bench.phone.point(at: ScanBench.scene(.menu))
        try #require(await eventually(within: 20) { model.count == 2 }, "the second page wasn't taken")
        await model.settle()
        #expect(model.hasUnsaved && !model.isSaved)
        #expect(await model.save())
        #expect(model.isSaved && !model.hasUnsaved)
        let name = try #require(scan.files.first), file = try #require(PDFDocument(url: scan.folder.appendingPathComponent(name)))
        #expect(scan.files.count == 1 && name.hasPrefix("Scan 20") && name.hasSuffix(".pdf"))
        #expect(file.pageCount == 2 && file.page(at: 0)?.string?.contains("Rental") == true && file.page(at: 1)?.string?.contains("Lunch") == true)
        #expect(scan.bench.phone.requests.contains { $0.contains("vibrator") })
    }

    /// The first page may be there before macOS can read, and is turned then.
    @Test func turnsAPageLater() async throws {
        let scan = try await ScanBench(nil, isAutomatic: false), model = scan.model
        defer { scan.close() }
        let size = CGSize(width: 960, height: 1280), corners = SamplePage.corners(tilt: 12, spin: 4, distance: 370, in: size)
        let photo = try SamplePage.agreement.photo(at: corners, size: size).oriented(PageFinder.orientation(1))
        let page = try #require(PageMaker.page(from: photo, mode: .document, outline: corners.turned(1), look: .color, focus: PageCorners.usualFocus, way: nil))
        #expect(!page.isTurnSure && page.turns == 0)
        model.showDemo([page])
        let before = try #require(model.faces[page.id])
        #expect(before.size.width > before.size.height)
        await model.settle()
        let after = try #require(model.faces[page.id]), turned = try #require(model.pages.first)
        #expect(turned.isTurnSure && after.size.width < after.size.height)
        // The quick way knows that it lies on its side, but not on which one.
        if PageReader.way == .exact { #expect(turned.turns == 3 && model.text().contains("Rental")) } else { #expect(turned.turns % 2 == 1) }
        // Turned by hand, it's left as it is.
        model.turn(page.id, by: 1)
        await model.settle()
        #expect(model.pages.first?.turns == (turned.turns + 1) % 4)
    }

    @Test func pagesCanBeChanged() async throws {
        let scan = try await ScanBench(nil, isAutomatic: false), model = scan.model
        defer { scan.close() }
        for _ in 0..<3 { try await scan.take() }
        let ids = model.pages.map(\.id), first = ids[0]
        // Without a page to be seen, it's all of the picture.
        #expect(model.pages.allSatisfy { $0.corners == .whole } && model.faces.count == 3 && model.selection == nil)

        model.move(first, to: ids[2])
        #expect(model.pages.map(\.id) == [ids[1], ids[2], first])
        #expect(model.press(.previous) && model.selection == first)
        #expect(model.press(.previous) && model.selection == ids[2])
        #expect(model.press(.delete) && model.selection == first && model.count == 2)
        #expect(model.press(.undo) && model.selection == ids[2] && model.pages.map(\.id) == [ids[1], ids[2], first])
        #expect(model.press(.escape) && model.selection == nil && !model.press(.escape) && !model.press(.delete))

        // Turned, it's as wide as it was high.
        let before = try #require(model.faces[first]?.size)
        model.select(first)
        #expect(model.press(.turn))
        model.setLook(.ink, of: first)
        await model.settle()
        #expect(model.faces[first]?.size == CGSize(width: before.height, height: before.width) && model.faces[first]?.type == .png)

        // Half of the photo, chosen on its side.
        model.startCrop()
        try #require(await eventually { model.crop?.image != nil })
        let half = PageCorners(topLeft: .zero, topRight: CGPoint(x: 1, y: 0), bottomRight: CGPoint(x: 1, y: 0.5), bottomLeft: CGPoint(x: 0, y: 0.5))
        model.setCrop(half)
        #expect(model.press(.shoot) && model.crop == nil)
        #expect(model.pages.last?.corners?.turned(1).distance(to: half) ?? 1 < 1e-6)
        model.startCrop()
        model.setCrop(.whole)
        #expect(model.press(.escape) && model.crop == nil && model.selection == first && model.pages.last?.corners != .whole)
    }

    /// One file, as long as nobody else changes it.
    @Test func savingAgain() async throws {
        let scan = try await ScanBench(nil, isAutomatic: false, mode: .photo), model = scan.model
        defer { scan.close() }
        #expect(model.format == .jpeg && !model.hasUnsaved)
        try await scan.take()
        #expect(await model.save())
        #expect(scan.files.count == 1 && scan.files[0].hasPrefix("Photo 20") && scan.files[0].hasSuffix(".jpg"))
        let old = scan.files
        try await scan.take()
        #expect(model.hasUnsaved)
        #expect(await model.save())
        // Two now, and the one from before is in the Trash.
        #expect(scan.files.count == 2 && scan.files.allSatisfy { !old.contains($0) } && scan.files[1].hasSuffix(" 2.jpg"))
        #expect(model.note?.files.count == 2)

        model.format = .pdf
        #expect(model.hasUnsaved)
        #expect(await model.save())
        let pdf = try #require(scan.files.first { $0.hasSuffix(".pdf") }), place = scan.folder.appendingPathComponent(pdf)
        try Data("Notes from somebody else".utf8).write(to: place)
        model.turn(model.pages[0].id, by: 1)
        #expect(await model.save())
        #expect(scan.files.filter { $0.hasSuffix(".pdf") }.count == 2)
        let notes = try String(contentsOf: place, encoding: .utf8)
        #expect(notes == "Notes from somebody else")

        // Saved, it goes without a question.
        model.startNew()
        #expect(!model.hasPages && model.saved == nil && !model.hasUnsaved)
    }

    /// The camera only runs while somebody looks at its picture.
    @Test func rests() async throws {
        let scan = try await ScanBench(nil, isAutomatic: false), model = scan.model, phone = scan.bench.phone
        defer { scan.close() }
        #expect(MacPower.shared.isSet(.scanning))
        model.restsAfter = 0.3
        model.isVisible = false
        #expect(model.camera.isOn && !MacPower.shared.isSet(.scanning))
        try #require(await eventually { !model.camera.isOn && phone.runningServers == 0 })
        model.isVisible = true
        try #require(await eventually { model.camera.isLive })
        // Neither while a page is shown.
        try await scan.take()
        model.select(model.pages[0].id)
        try #require(await eventually { !model.camera.isOn })
        model.select(nil)
        try #require(await eventually { model.camera.isLive })
        // The Mac sleeps.
        model.isMacAsleep = true
        #expect(!model.camera.isOn)
        model.isMacAsleep = false
        try #require(await eventually { model.camera.isLive })
        // Nobody did anything for a while.
        model.pausesAfter = 0.4
        model.toggleLight()
        model.isVisible = false
        model.isVisible = true
        try #require(await eventually { model.isPaused && !model.camera.isOn })
        model.pausesAfter = 300
        #expect(model.press(.shoot) && !model.isPaused && model.count == 1)
        try #require(await eventually { model.camera.isLive })
        // The phone's own button does what the shutter does.
        try #require(await eventually { phone.hasButtonListener })
        phone.press("KEY_VOLUMEDOWN")
        try #require(await eventually(within: 10) { model.count == 2 })
        model.close()
        #expect(!model.camera.isOn && model.hasPages)
    }
}

@MainActor
@Suite(.serialized)
struct ScanWindowTests {
    private func press(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], repeats: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeats, keyCode: code))
    }

    @Test func keys() throws {
        let known: [(NSEvent, ScanKey?)] = [
            (try press(" ", 49), .shoot), (try press("\r", 36), .shoot), (try press("\u{1b}", 53), .escape), (try press("\u{7f}", 51), .delete),
            (try press("\u{F700}", 126, [.function, .numericPad]), .previous), (try press("\u{F703}", 124, [.function, .numericPad]), .next),
            (try press("s", 1, .command), .save), (try press("c", 8, .command), .copy), (try press("n", 45, .command), .new), (try press("z", 6, .command), .undo),
            (try press("r", 15, .command), .turn), (try press("=", 24, .command), .zoomIn), (try press("+", 24, [.command, .shift]), .zoomIn),
            (try press("-", 27, .command), .zoomOut), (try press("w", 13, .command), nil), (try press("s", 1, [.command, .shift]), nil), (try press("s", 1), nil),
        ]
        for (event, key) in known { #expect(ScanWindowController.key(for: event) == key, "\(event)") }
    }

    @Test func opensInTheMiddle() throws {
        let screen = try #require(NSScreen.main).visibleFrame, suite = "DomoScanWindow", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ScanModel(camera: ScanCamera(link: MirrorDemo.show()), settings: ScanSettings(defaults: defaults), storage: MirrorSettings(defaults: defaults))
        let controller = ScanWindowController(model: model)
        controller.put(at: MirrorCenter.shared.place(for: controller.sizes), animated: false)
        #expect(controller.isWherePut && screen.contains(controller.frame), "\(controller.frame) in \(screen)")
        #expect(abs(controller.frame.midX - screen.midX) < 2 && abs(controller.frame.midY - screen.midY) < 2, "\(controller.frame) in \(screen)")
        #expect(controller.sizes.count > 2 && controller.sizes.allSatisfy { $0.width >= 620 && $0.height >= 420 })
        #expect(!controller.takesRoom)
    }

    /// What's in the window never changes its size.
    @Test func keepsItsSize() async throws {
        let suite = "DomoScanWindowSize", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ScanModel(camera: ScanCamera(link: MirrorDemo.show()), settings: ScanSettings(defaults: defaults), storage: MirrorSettings(defaults: defaults))
        let size = CGSize(width: 960, height: 1280), corners = SamplePage.corners(tilt: 12, distance: 370, in: size)
        let photo = try SamplePage.agreement.photo(at: corners, size: size)
        let page = try #require(PageMaker.page(from: photo, mode: .document, outline: corners, look: .color, focus: PageCorners.usualFocus))
        model.camera.showDemo(try SamplePage.picture(of: photo))
        let controller = ScanWindowController(model: model), place = CGRect(x: 90, y: 90, width: 640, height: 480)
        defer { controller.window.close() }
        controller.put(at: place, animated: false)
        controller.show()
        #expect(controller.takesRoom)
        for pages in [[], [page]] {
            model.showDemo(pages, corners: corners, progress: 0.5, selecting: pages.isEmpty ? nil : 0)
            try await Task.sleep(for: .milliseconds(500))
            print("[scan] the window with \(pages.count) pages: \(controller.frame)")
            #expect(controller.frame == place)
        }
    }
}
