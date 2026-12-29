//
//  DockTests.swift
//  DomoTests
//
//  The icons of phone windows in the Dock, the small apps behind them, and
//  links into Domo.
//

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Domo

struct DomoLinkTests {
    @Test func readsWhatItWrites() throws {
        let links: [DomoLink] = [.window(phone: "A1/B 2", package: "com.example.notes"), .window(phone: "x", package: nil), .window(phone: nil, package: nil),
                                   .app("Maps & More"), .errand(.scan), .section("messages")]
        for link in links { #expect(DomoLink(link.url) == link, "\(link.url)") }
        #expect(DomoLink.window(phone: "7", package: "com.example.notes").url.absoluteString == "domo://window?phone=7&app=com.example.notes")
    }

    @Test func whatPeopleType() throws {
        func link(_ text: String) throws -> DomoLink? { DomoLink(try #require(URL(string: text), "\(text)")) }
        #expect(try link("DOMO://Screen") == .errand(.screen))
        #expect(try link("domo://app/maps") == .app("maps"))
        #expect(try link("domo://open/Messages") == .section("messages"))
        // Not everything that comes from a web page is a link into Domo.
        for odd in ["domo://", "domo://window?app=com.example;reboot", "domo://app", "domo://open", "domo://nothing", "https://screen",
                    "domo://ring", "domo://clipboard"] {
            #expect(try link(odd) == nil, "\(odd)")
        }
    }
}

struct DockArtTests {
    /// 147 pixels wide, as phones have them.
    private func icon(_ draw: (CGContext, CGRect) -> Void) throws -> CGImage {
        let size = 147
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(context, CGRect(x: 0, y: 0, width: size, height: size))
        return try #require(context.makeImage())
    }

    /// Red, green, blue and alpha at a place that's counted from the top left, from 0 to 1.
    private func color(in image: CGImage, _ x: Double, _ y: Double) throws -> [Int] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let width = image.width, height = image.height
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let start = (min(Int(y * Double(height)), height - 1) * width + min(Int(x * Double(width)), width - 1)) * 4
        return pixels[start..<start + 4].map(Int.init)
    }

    private func isRed(_ color: [Int]) -> Bool { color[0] > 180 && color[1] < 90 && color[2] < 90 && color[3] > 240 }
    private func isBlue(_ color: [Int]) -> Bool { color[2] > 180 && color[0] < 90 && color[1] < 90 && color[3] > 240 }
    private func isWhite(_ color: [Int]) -> Bool { color.min() ?? 0 > 235 }

    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1), blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// The most common: a square, for whoever shows it to cut.
    @Test func squaresGetTheMacsShape() throws {
        let square = try icon { context, frame in
            context.setFillColor(red)
            context.fill(frame)
            context.setFillColor(blue)
            context.fill(frame.insetBy(dx: 45, dy: 45))
        }
        #expect(DockArt.Look(of: square).kind == .square)
        let picture = try #require(DockArt.picture(of: .icon(square), size: 512))
        #expect(picture.width == 512 && picture.height == 512)
        #expect(try color(in: picture, 0.03, 0.03)[3] == 0)         // Apple's margin
        #expect(try color(in: picture, 0.11, 0.11)[3] < 60)         // a round corner
        #expect(try isRed(color(in: picture, 0.14, 0.5)))
        #expect(try isRed(color(in: picture, 0.5, 0.86)))
        #expect(try isBlue(color(in: picture, 0.5, 0.5)))
    }

    /// Cut by the phone's launcher already. What's around it gets its colour.
    @Test func circlesGetTheirOwnColorAround() throws {
        let circle = try icon { context, frame in
            context.setFillColor(red)
            context.fillEllipse(in: frame.insetBy(dx: 4, dy: 4))
            context.setFillColor(blue)
            context.fill(frame.insetBy(dx: 55, dy: 55))
        }
        #expect(DockArt.Look(of: circle).kind == .cutOut)
        let picture = try #require(DockArt.picture(of: .icon(circle), size: 512))
        #expect(try isRed(color(in: picture, 0.18, 0.18)))
        #expect(try isRed(color(in: picture, 0.12, 0.5)))
        #expect(try isBlue(color(in: picture, 0.5, 0.5)))
    }

    /// A star, say, or something with many colours at its edge.
    @Test func othersGetAWhiteSheet() throws {
        let cross = try icon { context, frame in
            context.setFillColor(blue)
            context.fill(frame.insetBy(dx: 58, dy: 6))
            context.fill(frame.insetBy(dx: 6, dy: 58))
        }
        let halves = try icon { context, frame in
            context.addEllipse(in: frame.insetBy(dx: 4, dy: 4))
            context.clip()
            context.setFillColor(red)
            context.fill(frame)
            context.setFillColor(blue)
            context.fill(CGRect(x: 0, y: 0, width: frame.midX, height: frame.height))
        }
        #expect(DockArt.Look(of: cross).kind == .free && DockArt.Look(of: halves).kind == .free)
        let picture = try #require(DockArt.picture(of: .icon(cross), size: 512))
        #expect(try isWhite(color(in: picture, 0.14, 0.5)))
        #expect(try isBlue(color(in: picture, 0.5, 0.5)))
        // An icon with nothing in it is no reason to fail.
        let nothing = try icon { _, _ in }
        #expect(DockArt.Look(of: nothing).kind == .free && DockArt.picture(of: .icon(nothing), size: 64) != nil)
    }

    @Test func aFileWithAllSizes() throws {
        for subject in [DockArt.Subject.phone, .letter("Ä", hue: 0.4)] {
            let file = try #require(DockArt.icns(of: subject))
            #expect(file.prefix(4) == Data("icns".utf8) && file.count > 5000 && file.count < 400_000, "\(file.count) bytes")
            let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == "com.apple.icns")
            let widths = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil)?.width }
            #expect(Set(widths) == [32, 64, 128, 256, 512], "\(widths)")
        }
    }
}

struct DockAppTests {
    private func newFolder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("domo-dock-\(UUID().uuidString)", isDirectory: true) }

    @Test func names() {
        let app = DockApp(phone: "A1:B2/x", package: "com.example.notes", name: "Notes/To do: now")
        #expect(app.name == "Notes-To do- now")
        #expect(app.place == ["A1B2x", "com.example.notes"])
        #expect(DockApp(phone: "1", package: nil, name: " .. ").name == "Phone")
        // It stays the same app whatever it's called.
        #expect(app.identifier == DockApp(phone: "A1:B2/x", package: "com.example.notes", name: "Memos").identifier)
        #expect(app.identifier != DockApp(phone: "A1:B2/x", package: nil, name: "Notes").identifier)
        #expect(app.identifier.wholeMatch(of: #/com\.genx\.domo\.window\.[0-9a-f]{16}/#) != nil)
    }

    @Test func makesEachOnce() throws {
        let folder = newFolder(), files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        let app = DockApp(phone: "test", package: "com.example.notes", name: "Notes"), icon = try #require(DockArt.icns(of: .letter("N", hue: 0.3)))
        let place = try app.make(showing: icon, in: folder)
        #expect(place.lastPathComponent == "Notes.app" && files.isExecutableFile(atPath: place.appendingPathComponent("Contents/MacOS/DomoDock").path))
        let check = try Process.run(URL(fileURLWithPath: "/usr/bin/codesign"), arguments: ["--verify", "--strict", place.path])
        check.waitUntilExit()
        #expect(check.terminationStatus == 0)
        let list = try #require(NSDictionary(contentsOf: place.appendingPathComponent("Contents/Info.plist")))
        #expect(list["CFBundleIdentifier"] as? String == app.identifier)
        #expect(list["DomoWindow"] as? String == "domo://window?phone=test&app=com.example.notes")

        func number(_ url: URL) throws -> Int? { try files.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int }
        let first = try number(place)
        #expect(try number(app.make(showing: icon, in: folder)) == first)
        // Another icon, and then another name.
        #expect(try number(app.make(showing: try #require(DockArt.icns(of: .phone)), in: folder)) != first)
        let renamed = try DockApp(phone: "test", package: "com.example.notes", name: "Memos").make(showing: icon, in: folder)
        #expect(try files.contentsOfDirectory(atPath: renamed.deletingLastPathComponent().path) == ["Memos.app"])
    }

    @Test func whatWasInFrontBefore() {
        let (notes, maps) = (NSObject(), NSObject())
        let recent: [DockIcons.Place] = [.window(ObjectIdentifier(notes)), .app(1), .window(ObjectIdentifier(maps)), .app(2)]
        #expect(DockIcons.place(behind: .window(ObjectIdentifier(notes)), in: recent) { _ in true } == .app(1))
        #expect(DockIcons.place(behind: .window(ObjectIdentifier(notes)), in: recent) { $0 != .app(1) } == .window(ObjectIdentifier(maps)))
        // Whoever comes from elsewhere wants the window itself.
        #expect(DockIcons.place(behind: .window(ObjectIdentifier(maps)), in: recent) { _ in true } == nil)
        #expect(DockIcons.place(behind: .window(ObjectIdentifier(notes)), in: [.window(ObjectIdentifier(notes))]) { _ in true } == nil)
    }
}

/// With real apps in the Dock.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct DockIconTests {
    private func phoneWindow(_ content: MirrorSession.Content) throws -> MirrorWindowController {
        let settings = MirrorSettings(defaults: try #require(UserDefaults(suiteName: "domo-window-tests")))
        settings.resetWindows()
        let session = MirrorSession(link: MirrorDemo.show(), content: content, settings: settings)
        return MirrorWindowController(session: session, frame: CGRect(x: 480, y: 60, width: 320, height: 560), settings: settings)
    }

    @Test func anIconForEachWindow() async throws {
        let icons = DockIcons(settings: MirrorSettings(defaults: try #require(UserDefaults(suiteName: "domo-dock-tests"))))
        icons.start()
        defer { icons.stop() }
        NSApp.setActivationPolicy(.regular)
        let notes = try phoneWindow(.app(MirrorDemo.app("Notes"))), screen = try phoneWindow(.screen)
        for window in [notes, screen] {
            window.showDemo()
            icons.windowOpened(window)
        }
        defer { [notes, screen].forEach { $0.window.close() } }
        try #require(await eventually { icons.running.count == 2 && icons.running.allSatisfy(\.isFinishedLaunching) })
        let app = try #require(icons.running.first { $0.localizedName == "Notes" })
        #expect(icons.running.contains { $0.localizedName == "Pixel 9 Pro" })
        #expect(icons.running.allSatisfy { $0.activationPolicy == .regular && !$0.isActive })

        // A click brings its window to the front.
        screen.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if await eventually(within: 4, { NSApp.isActive && screen.window.isKeyWindow }) {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current, options: [])
            let came = await eventually(within: 6) { NSApp.isActive && notes.window.isKeyWindow }
            print("[dock] the window came to the front: \(came)")
            #expect(came)
        } else {
            print("[dock] the tests may not come to the front here")
        }

        // The icon goes with the window.
        icons.windowClosed(notes)
        #expect(await eventually(within: 5) { app.isTerminated })
        #expect(icons.running.count == 1)
    }

    /// Quit in the icon's menu closes the window.
    @Test func quittingClosesTheWindow() async throws {
        let icons = DockIcons(settings: MirrorSettings(defaults: try #require(UserDefaults(suiteName: "domo-dock-tests"))))
        icons.start()
        defer { icons.stop() }
        let window = try phoneWindow(.app(MirrorDemo.app("Maps")))
        window.showDemo()
        window.onClose = { icons.windowClosed($0) }
        icons.windowOpened(window)
        try #require(await eventually { icons.running.first?.isFinishedLaunching == true })
        let app = try #require(icons.running.first)
        app.terminate()
        #expect(await eventually(within: 6) { !window.window.isVisible })
        #expect(await eventually(within: 6) { app.isTerminated })
    }

    /// Without Domo there's no window, and so no icon either. Another icon's
    /// app plays Domo here.
    @Test func theIconEndsWithDomo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-dock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let icon = try #require(DockArt.icns(of: .phone))
        let domo = try await DockIcons.launch(DockApp(phone: "test", package: nil, name: "Pretend").make(showing: icon, in: folder))
        defer { domo.forceTerminate() }
        try #require(await eventually { domo.isFinishedLaunching })
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["-DomoPid", "\(domo.processIdentifier)"]
        let place = try DockApp(phone: "test", package: "com.example.clock", name: "Clock").make(showing: icon, in: folder)
        let app = try await NSWorkspace.shared.openApplication(at: place, configuration: configuration)
        defer { app.forceTerminate() }
        try #require(await eventually { app.isFinishedLaunching })
        try await Task.sleep(for: .milliseconds(500))
        #expect(!app.isTerminated)
        domo.forceTerminate()
        #expect(await eventually(within: 5) { app.isTerminated })
    }
}
