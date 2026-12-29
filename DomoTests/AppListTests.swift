import AppKit
import Foundation
import Testing
@testable import Domo

@MainActor
struct PhoneAppListTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("domo-listed-\(UUID().uuidString)", isDirectory: true)
    }

    private func png() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 192, pixelsHigh: 192, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    /// Names become file names, so nothing gets in that isn't one.
    @Test func readsOnlyProperEntries() {
        #expect(ListedApp(["component": "org.example.app/org.example.app.Main", "name": "Example", "updated": 7]) ==
            ListedApp(component: "org.example.app/org.example.app.Main", name: "Example", updated: 7))
        #expect(ListedApp(["component": "org.example.app/../../x", "name": ""]) == nil)
        #expect(ListedApp(["component": "org.example.app", "name": ""]) == nil)
        #expect(ListedApp(["name": "Example"]) == nil)
    }

    @Test func asksOnlyForNewIcons() throws {
        let place = folder()
        defer { try? FileManager.default.removeItem(at: place) }
        let notes = ListedApp(component: "org.example.notes/org.example.notes.Main", name: "Notes", updated: 1)
        let chat = ListedApp(component: "org.example.chat/org.example.chat.Main", name: "Chat", updated: 1)
        let apps = ListedApps(folder: place)
        #expect(apps.take([notes, chat]) == [notes.component, chat.component])
        let icon = LauncherIcon(package: notes.package, activity: notes.activity, name: "Notes", icon: try png())
        apps.take([icon], for: [notes.component, chat.component])
        #expect(apps.icon(for: "org.example.notes") != nil)
        #expect(apps.picture(for: "org.example.notes")?.width == 192)
        #expect(apps.icon(for: "org.example.chat") == nil)

        // One that has none isn't asked for again, not even by another Domo.
        let later = ListedApps(folder: place)
        #expect(later.apps == [notes, chat])
        #expect(later.take([notes, chat]).isEmpty)
        #expect(later.icon(for: "org.example.notes") != nil)

        // An update may have brought another icon.
        var newer = notes
        newer.updated = 2
        #expect(later.take([newer]) == [notes.component])
        #expect(later.reader().map(\.name) == ["Notes"])
        #expect(later.take([]).isEmpty)
        #expect(later.icon(for: "org.example.notes") == nil)
    }

    @Test func tellsWhatTheArtworkIs() {
        var item = PhoneNotification(id: "0|com.example.app|1|null|1", deviceId: "a", appName: "Example", title: "", text: "", date: Date(),
                                     replyId: nil, isDismissable: true)
        #expect(item.package == "com.example.app")
        item.packageName = "com.example.other"
        #expect(item.package == "com.example.other")
        item.imageKind = .symbol
        #expect(item.imageIsGlyph)
        item.imageKind = .app
        #expect(!item.imageIsGlyph)
    }
}
