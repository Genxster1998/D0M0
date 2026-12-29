//
//  AppIconTests.swift
//  DomoTests
//
//  Names and icons of apps from a phone without root.
//

import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Domo

struct AndroidIconTests {
    /// The way the program on the phone writes it.
    static func answer(_ apps: [(component: String, name: String, icon: Data)]) -> Data {
        apps.reduce(into: Data()) { answer, app in
            for block in [Data(app.component.utf8), Data(app.name.utf8), app.icon] {
                withUnsafeBytes(of: UInt32(block.count).bigEndian) { answer.append(contentsOf: $0) }
                answer.append(block)
            }
        }
    }

    @Test func readsTheAnswer() {
        let icon = Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2])
        let answer = Self.answer([("com.example.notes/.Main", "Notizen 📝\n", icon), ("com.example.plain/com.example.Other", "", Data())])
        let notes = LauncherIcon(package: "com.example.notes", activity: "com.example.notes.Main", name: "Notizen 📝", icon: icon)
        #expect(AndroidIcons.parse(answer) == [notes, LauncherIcon(package: "com.example.plain", activity: "com.example.Other", name: "", icon: nil)])
        // The connection broke off, or the phone says something else.
        #expect(AndroidIcons.parse(answer.dropLast(3)) == [notes])
        #expect(AndroidIcons.parse(answer.prefix(30)).isEmpty && AndroidIcons.parse(Data()).isEmpty)
        #expect(AndroidIcons.parse(Data("Error: Could not find or load main class".utf8)).isEmpty)
    }

    @Test func theProgramComesWithTheApp() throws {
        let program = try #require(AndroidIcons.program)
        #expect(program.checksum.count == 64)
        let file = try #require(program.bundledFile)
        // A zip file with Android's code in it.
        let data = try Data(contentsOf: file)
        #expect(data.starts(with: Array("PK".utf8)) && data.range(of: Data("classes.dex".utf8)) != nil)
        #expect(AndroidIcons.command(for: ["com.example.notes", "com.x';reboot"], with: program).hasSuffix(
            "] || exit 42; export CLASSPATH=/data/local/tmp/domo-app-icons.jar; exec app_process / domo.AppIcons 'com.example.notes' 'com.x'\\'';reboot'"))
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct AppCatalogTests {
    private func picture(_ size: Int, isOpaque: Bool) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return try #require(context.makeImage())
    }

    private func alpha(_ image: CGImage, _ x: Int, _ y: Int) throws -> CGFloat {
        try #require(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)).alphaComponent
    }

    /// Full squares get small corners, and others stay as they are.
    @Test func shapes() throws {
        let square = AppCatalog.shaped(try picture(110, isOpaque: true))
        #expect(square.width == 125 && square.height == 125)
        let (rim, corner, side, middle) = (try alpha(square, 2, 62), try alpha(square, 9, 9), try alpha(square, 9, 62), try alpha(square, 62, 62))
        #expect(rim == 0 && corner < 0.1 && side > 0.9 && middle == 1)
        #expect(AppCatalog.shaped(try picture(96, isOpaque: false)).width == 96)
        #expect(AppCatalog.shaped(try picture(192, isOpaque: false)).width == 128)
        #expect(AppCatalog.shaped(try picture(192, isOpaque: true)).width == 145)
    }

    /// No launcher can be read, so the program goes to the phone and asks.
    @Test func withoutRoot() async throws {
        let bench = try Bench(), folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-apps-\(UUID().uuidString)", isDirectory: true)
        defer {
            bench.close()
            try? FileManager.default.removeItem(at: folder)
        }
        let png = try #require(NSBitmapImageRep(cgImage: try picture(192, isOpaque: true)).representation(using: .png, properties: [:]))
        bench.phone.answers = [("category.HOME", "com.example.launcher/.Home\n"), ("category.LAUNCHER", "com.example.notes/.Main\ncom.example.my_days/.Main\n")]
        bench.phone.appIcons = AndroidIconTests.answer([("com.example.notes/.Main", "Notizen", png), ("com.example.my_days/.Main", "Tage", Data())])
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link(), catalog = AppCatalog(link: link, client: bench.phone.client, folder: folder)
        catalog.refresh()
        try #require(await eventually { !catalog.isLoading && !catalog.apps.isEmpty })
        #expect(catalog.apps.map(\.name) == ["Notizen", "Tage"])
        #expect(catalog.icon(for: "com.example.notes") != nil && catalog.icon(for: "com.example.my_days") == nil)
        #expect(catalog.picture(for: "com.example.notes")?.width == 192)
        // Brought to the phone once, and then found there.
        func asked() -> [String] { bench.phone.requests.filter { $0.contains("domo.AppIcons") } }
        #expect(asked().count == 2 && asked()[0].hasSuffix("domo.AppIcons 'com.example.my_days' 'com.example.notes'"))

        // Names and icons that are here aren't asked for again, unless somebody
        // wants everything anew.
        let again = AppCatalog(link: link, client: bench.phone.client, folder: folder)
        #expect(again.apps == catalog.apps)
        again.refresh()
        try #require(await eventually { !again.isLoading && asked().count == 3 })
        #expect(asked()[2].hasSuffix("domo.AppIcons 'com.example.my_days'"))
        catalog.refresh(force: true)
        try #require(await eventually { !catalog.isLoading && asked().count == 4 })
        #expect(asked()[3].hasSuffix("'com.example.notes'"))
    }
}
