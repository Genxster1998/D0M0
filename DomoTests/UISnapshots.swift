//
//  UISnapshots.swift
//  DomoTests
//
//  Renders the main screens to PNG for design review. Skipped unless the
//  DOMO_SNAPSHOT_DIR environment variable is set, e.g.
//
//    TEST_RUNNER_DOMO_SNAPSHOT_DIR=/tmp/shots xcodebuild test ... -only-testing:DomoTests/UISnapshots
//
//  .github/workflows/build.yml shows how to get pictures of the display.
//

import Testing
import SwiftUI
import AppKit
import CoreImage
import CoreVideo
import ImageIO
import ScreenCaptureKit
import UserNotifications
@testable import Domo

/// Without a title bar, but in use like any other. Otherwise its controls are
/// all gray.
private final class BareWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
@Suite(.serialized) struct UISnapshots {
    static let outputDirectory = ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_DIR"]

    private enum Chrome {
        /// The main window: its header is under the title bar's buttons.
        case hiddenTitle
        case titled, none
    }

    private var folder: URL {
        get throws {
            let folder = URL(fileURLWithPath: Self.outputDirectory!)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
    }

    private func showDemoPhotos() {
        let colors: [Color] = [.orange, .teal, .indigo, .pink, .green, .blue, .brown, .mint]
        let photos: [PhonePhoto] = (0..<64).map { index in
            let isVideo = index % 9 == 4
            let taken = Date().addingTimeInterval(-112_000 * Double(index))
            return PhonePhoto(id: isVideo ? "v\(index)" : "i\(index)", taken: taken, changed: 1, width: 4000, height: 3000, size: 4_000_000,
                              duration: isVideo ? 37 : 0, name: "IMG_\(index).jpg", album: index % 5 == 0 ? "Screenshots" : "Camera")
        }
        let pictures = photos.enumerated().compactMap { index, photo -> (String, CGImage)? in
            // The last ones didn't come yet.
            guard index < 40 else { return nil }
            let pair = [colors[index % 8], colors[(index * 3 + 1) % 8]]
            let gradient = LinearGradient(colors: pair, startPoint: .topLeading, endPoint: .bottomTrailing)
            let renderer = ImageRenderer(content: gradient.frame(width: 320, height: 240))
            return renderer.cgImage.map { (photo.key, $0) }
        }
        let store = DomoService.shared.photosPlugin.store(for: "mock_phone")
        if let image = pictures.first?.1, let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]) { store.showDemo(preview: jpeg, of: photos[0]) }
        store.showDemo(photos, pictures: Dictionary(uniqueKeysWithValues: pictures))
    }

    /// The scene in the empty Files tab at some moments, by day and by night.
    @Test(.enabled(if: outputDirectory != nil))
    func filesSceneMoves() throws {
        let times = [0.3, 0.7, 1.0, 1.3, 1.6, 2.0, 2.3, 2.7, 2.9, 3.3, 3.65, FilesPose.end]
        for (name, colors) in [("day", FilesArt.Colors.day), ("night", .night)] {
            let view = Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<4, id: \.self) { row in
                    GridRow {
                        ForEach(0..<3, id: \.self) { column in
                            Canvas { canvas, size in
                                FilesArt.drawLand(in: canvas, size: size, colors: colors)
                                FilesArt.drawMeeting(FilesPose(at: times[row * 3 + column]), in: canvas, size: size, colors: colors)
                            }
                            .frame(width: 560, height: 315)
                            .clipped()
                        }
                    }
                }
            }
            let image = try #require(ImageRenderer(content: view).cgImage)
            let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: try folder.appendingPathComponent("files-scene-\(name).png"))
        }
    }

    /// The mascot at some moments, one beside the other.
    @Test(.enabled(if: outputDirectory != nil))
    func mascotMoves() async throws {
        let rows: [(MascotPose.Mood, [Double])] = [
            (.hello, [0.1, 0.3, 0.44, 0.6, 0.85, 1.0, 1.25, 1.6, 2.2, 2.6]),
            (.searching, [0, 0.4, 0.8, 1.2, 1.6, 2, 2.4, 2.8, 3.2, 3.5]),
            (.glad, [1.15, 1.2, 1.25, 1.3, 1.4, 1.5, 1.6, 1.8, 2.5, 6.6]),
        ]
        let view = VStack {
            ForEach(rows.indices, id: \.self) { row in
                HStack {
                    ForEach(rows[row].1, id: \.self) { time in
                        Canvas { canvas, size in Mascot().draw(.at(time, rows[row].0, gaze: nil), width: 74, in: canvas, size: size) }
                            .frame(width: 96, height: 110)
                    }
                }
            }
        }
        .padding()
        .background(Color(white: 0.16))
        let image = try #require(ImageRenderer(content: view).cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: try folder.appendingPathComponent("mascot.png"))

        let times = [0.1, 0.3, 0.45, 0.55, 0.62, 0.7, 0.78, 0.86, 0.95, 1.05, 1.14, 1.3, 1.6, 2.0, 2.3]
        let arrival = VStack(spacing: 8) {
            ForEach(0..<5, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(times[row * 3..<row * 3 + 3], id: \.self) { time in
                        Canvas { canvas, size in
                            let edge = Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75), cornerRadius: 14, style: .continuous)
                            canvas.fill(edge, with: .color(Color(white: 0.2)))
                            Arrival.at(time).drawWave(from: CGPoint(x: size.width / 2, y: 8 + Arrival.size.height - Arrival.middle), edge: edge, in: canvas)
                            var stage = canvas
                            stage.translateBy(x: (size.width - Arrival.size.width) / 2, y: 8)
                            if time < Arrival.isMascot {
                                Arrival.at(time).draw(symbols: ArrivingMascot.pictures("iphone.gen3", in: stage), in: stage, size: Arrival.size)
                            } else {
                                Mascot().draw(.at(time, .glad, gaze: nil), width: Arrival.mascotWidth, in: stage, size: Arrival.size)
                            }
                        }
                        .frame(width: AddDevicePanel.width, height: 230)
                    }
                }
            }
        }
        .padding()
        .background(Color(white: 0.1))
        let frames = try #require(ImageRenderer(content: arrival).cgImage)
        try #require(NSBitmapImageRep(cgImage: frames).representation(using: .png, properties: [:])).write(to: try folder.appendingPathComponent("arrival.png"))
    }

    @Test(.enabled(if: outputDirectory != nil))
    func openedPhoto() async throws {
        let dir = URL(fileURLWithPath: try #require(Self.outputDirectory), isDirectory: true)
        showDemoPhotos()
        let store = DomoService.shared.photosPlugin.store(for: "mock_phone")
        try await render(PhotoViewer(store: store, photos: store.photos, shown: .constant(store.photos[0])) { _ in }, size: NSSize(width: 800, height: 560), dark: true, chrome: .none,
                         isReal: true, to: dir.appendingPathComponent("photo-opened.png"))
    }

    @Test(.enabled(if: outputDirectory != nil))
    func mainWindow() async throws {
        let dir = try folder
        let size = CGSize(width: 900, height: 620)
        PhoneFilesController.shared.showDemoDrive(for: "mock_phone")
        MirrorDemo.show()
        showDemoPhotos()

        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            for section in DeviceSection.allCases {
                try await render(MainWindowView(appModel: .mock(), initialSection: section),
                                 size: size, dark: dark, chrome: .hiddenTitle, isReal: [.messages, .contacts, .photos].contains(section), to: dir.appendingPathComponent("main-\(section.rawValue)-\(suffix).png"))
            }
            if let phone = DomoAppModel.mock().connectedDevices.first(where: { $0.id == "mock_phone" }) {
                try await render(MessagesPane(device: phone, startsComposing: true), size: CGSize(width: 820, height: 480),
                                 dark: dark, chrome: .none, isReal: true, to: dir.appendingPathComponent("messages-compose-\(suffix).png"))

                // Gone to from the search in the menu bar panel, far up in a long one.
                let thread = phone.smsThreads[0], start = Date().addingTimeInterval(-86400 * 6)
                phone.smsThreads[0].messages = (0..<90).map { index in
                    SMSMessage(body: index == 24 ? "The boat leaves from pier 9, not from pier 6" : "Message \(index), " + String(repeating: "and so on ", count: index % 7),
                               addresses: thread.addresses, date: start.addingTimeInterval(Double(index) * 5400), type: index % 3 == 0 ? 2 : 1, threadId: thread.threadId, read: true)
                }
                let wanted = phone.smsThreads[0].messages[24]
                phone.wantedMessage = FoundMessage(threadId: thread.threadId, addresses: thread.addresses, date: wanted.date, isOutgoing: wanted.isOutgoing, body: wanted.body)
                try await render(MessagesPane(device: phone), size: CGSize(width: 820, height: 480), dark: dark, chrome: .none,
                                 to: dir.appendingPathComponent("messages-found-\(suffix).png"))
                #expect(phone.wantedMessage == nil)
            }
        }

        // As small as it gets, and with the rail in its other shapes.
        try await render(MainWindowView(appModel: .mock(), initialSection: .overview), size: CGSize(width: 560, height: 380), dark: true,
                         chrome: .hiddenTitle, to: dir.appendingPathComponent("main-small-dark.png"))
        try await with([TabBarStyle.settingKey: TabBarStyle.labels.rawValue]) {
            try await render(MainWindowView(appModel: .mock(), initialSection: .screen), size: size, dark: true,
                             chrome: .hiddenTitle, to: dir.appendingPathComponent("main-named-rail-dark.png"))
        }
        try await with([RailMode.sectionsKey: RailMode.hidden.rawValue]) {
            try await render(MainWindowView(appModel: .mock(), initialSection: .screen), size: CGSize(width: 640, height: 460), dark: false,
                             chrome: .hiddenTitle, to: dir.appendingPathComponent("main-no-rail-light.png"))
        }

        try await render(MainWindowView(appModel: .mockEmpty()), size: size, dark: false, chrome: .hiddenTitle,
                         to: dir.appendingPathComponent("main-onboarding-light.png"))

        let nearby = DomoAppModel.mock()
        nearby.selectedDeviceId = "mock_available"
        try await render(MainWindowView(appModel: nearby), size: size, dark: false, chrome: .hiddenTitle,
                         to: dir.appendingPathComponent("main-nearby-light.png"))

        let offline = DomoAppModel.mock()
        offline.selectedDeviceId = "mock_offline"
        try await render(MainWindowView(appModel: offline), size: size, dark: true, chrome: .hiddenTitle,
                         to: dir.appendingPathComponent("main-offline-dark.png"))

        // Before adb has the phone.
        PhoneLinkCenter.shared.showDemo([])
        try await render(MainWindowView(appModel: .mock(), initialSection: .screen), size: size, dark: false, chrome: .hiddenTitle,
                         to: dir.appendingPathComponent("main-screen-setup-light.png"))
        PhoneLinkCenter.shared.showDemo([], adb: .noTool)
        try await render(MainWindowView(appModel: .mock(), initialSection: .screen), size: size, dark: true, chrome: .hiddenTitle,
                         to: dir.appendingPathComponent("main-screen-no-adb-dark.png"))
    }

    /// A phone that was paired anew, and hasn't let this Mac in again.
    @Test(.enabled(if: outputDirectory != nil))
    func asking() async throws {
        let dir = try folder, plugin = DomoService.shared.shizukuPlugin
        let link = PhoneLink(known: KnownPhone(id: "anew", name: "Pixel 9 Pro", model: "Pixel 9 Pro", deviceId: "mock_phone", usesShizuku: true), center: .shared)
        PhoneLinkCenter.shared.showDemo([link])
        MirrorCenter.shared.catalog(for: link).showDemo((1...60).map { PhoneApp(package: "org.example.app\($0)", activity: "", name: "App \($0)") }, icons: [:], recents: [])
        plugin.showDemo(ShizukuState(), for: "mock_phone")
        plugin.sendQuestion = { _ in true }
        for hasAsked in [false, true] {
            if hasAsked { plugin.ask("mock_phone") }
            try await render(MainWindowView(appModel: .mock(), initialSection: .screen), size: CGSize(width: 900, height: 620), dark: !hasAsked, chrome: .hiddenTitle,
                             to: dir.appendingPathComponent("main-screen-\(hasAsked ? "asked" : "unasked").png"))
        }
        plugin.showDemo(nil, for: "mock_phone")
        PhoneLinkCenter.shared.showDemo([])
    }

    /// Without a colour, everything still has to be readable with each kind of button.
    /// Those are 96 pictures, so only when DOMO_SNAPSHOT_COLORLESS asks for them.
    @Test(.enabled(if: outputDirectory != nil && ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_COLORLESS"] != nil))
    func withoutAColor() async throws {
        let dir = try folder, size = CGSize(width: 900, height: 620)
        PhoneFilesController.shared.showDemoDrive(for: "mock_phone")
        MirrorDemo.show()
        for buttons in ButtonLook.allCases {
            try await looking({ $0.tint = .pure; $0.buttons = buttons; $0.material = .frosted }) {
                for dark in [true, false] {
                    let suffix = "\(buttons.rawValue)-\(dark ? "dark" : "light")"
                    for section in DeviceSection.allCases where section != .photos {
                        try await render(MainWindowView(appModel: .mock(), initialSection: section), size: size, dark: dark, chrome: .hiddenTitle,
                                         to: dir.appendingPathComponent("none-\(section.rawValue)-\(suffix).png"))
                    }
                    let find = DomoAppModel.mock()
                    find.startSetup(at: .find)
                    try await render(MainWindowView(appModel: find), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("none-add-\(suffix).png"))
                    find.endSetup()
                    try await render(MenuBarView(appModel: .mockPairRequest()), size: nil, dark: dark, chrome: .none, to: dir.appendingPathComponent("none-panel-\(suffix).png"))
                    for tab in SettingsTab.allCases {
                        let model = SettingsViewModel.mock()
                        model.tab = tab
                        try await render(SettingsView(viewModel: model), size: SettingsView.size, dark: dark, chrome: .titled,
                                         to: dir.appendingPathComponent("none-settings-\(tab.rawValue)-\(suffix).png"))
                    }
                }
            }
        }
    }

    @Test(.enabled(if: outputDirectory != nil))
    func addingADevice() async throws {
        let dir = try folder, size = CGSize(width: 900, height: 620)
        PhoneLinkCenter.shared.showDemo([])
        let material = Appearance.shared.material
        defer { Appearance.shared.material = material }
        if ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_QUIET"] != nil { Appearance.shared.material = .solid }
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            try await render(MainWindowView(appModel: .mockEmpty()), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("main-no-devices-\(suffix).png"))
            let welcome = DomoAppModel.mockEmpty()
            welcome.startSetup(at: .welcome)
            try await render(MainWindowView(appModel: welcome), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("add-welcome-\(suffix).png"))

            let find = DomoAppModel.mock()
            find.availableDevices += [("Galaxy Tab", DeviceType.tablet), ("Work Laptop", .laptop)].map {
                DeviceViewModel(id: $0.0, name: $0.0, deviceType: $0.1, status: .available)
            }
            find.startSetup(at: .find)
            try await render(MainWindowView(appModel: find), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("add-find-\(suffix).png"))
            try await render(MenuBarView(appModel: find), size: nil, dark: dark, chrome: .none, to: dir.appendingPathComponent("menubar-scan-\(suffix).png"))
            let few = DomoAppModel.mockEmpty()
            few.availableDevices = Array(find.availableDevices.prefix(2))
            few.scan.start()
            try await render(MenuBarView(appModel: few), size: nil, dark: dark, chrome: .none, to: dir.appendingPathComponent("menubar-scan-few-\(suffix).png"))
            few.scan.stop()
            find.setup?.showsCode = true
            try await render(MainWindowView(appModel: find), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("add-code-\(suffix).png"))
            find.setup?.showsCode = false
            find.availableDevices[0].isAwaitingPairing = true
            find.availableDevices[0].pairingCode = "54DC916E"
            // As small as the window gets.
            try await render(MainWindowView(appModel: find), size: CGSize(width: 560, height: 380), dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("add-pairing-\(suffix).png"))
            find.startSetup(at: .done("mock_phone"))
            try await render(MainWindowView(appModel: find), size: size, dark: dark, chrome: .hiddenTitle, to: dir.appendingPathComponent("add-done-\(suffix).png"))
            find.endSetup()
        }
    }

    @Test(.enabled(if: outputDirectory != nil))
    func unlocking() async throws {
        let dir = try folder
        let material = Appearance.shared.material
        defer { Appearance.shared.material = material }
        if ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_QUIET"] != nil { Appearance.shared.material = .solid }
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            func picture(_ name: String, _ window: UnlockWindow) async throws {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                // The window itself, from the size it starts with.
                window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
                window.orderBack(nil)
                try await Task.sleep(for: .milliseconds(900))
                print("[unlock] \(name) \(window.frame.size)")
                try await save(window, to: dir.appendingPathComponent("unlock-\(name)-\(suffix).png"))
            }
            let attempt = UnlockAttempt(name: "Galaxy S20 FE", canSave: true)
            let asking = UnlockWindow(attempt)
            try await picture("ask", asking)
            attempt.submit("0000")
            try await picture("check", asking)
            attempt.refuse()
            try await picture("wrong", asking)
            attempt.open()
            try await picture("open", asking)
            let saved = UnlockAttempt(name: "Galaxy S20 FE", canSave: true)
            saved.check(saved: true)
            let touching = UnlockWindow(saved)
            try await picture("saved", touching)
            saved.open()
            try await picture("saved-open", touching)
            let failed = UnlockAttempt(name: "Galaxy S20 FE", canSave: true)
            failed.fail("This needs adb, or Shizuku with full control allowed on the phone.")
            let refusing = UnlockWindow(failed)
            try await picture("failed", refusing)
        }
    }

    @Test(.enabled(if: outputDirectory != nil))
    func smallWindows() async throws {
        let dir = try folder
        PhoneFilesController.shared.showDemoDrive(for: "mock_phone")
        MirrorDemo.show()

        let wasInStep = UserDefaults.standard.object(forKey: QuietSync.syncKey)
        UserDefaults.standard.set(true, forKey: QuietSync.syncKey)
        try await render(Form { QuietSettings() }.formStyle(.compact), size: CGSize(width: 520, height: 330), dark: true, chrome: .none,
                         to: dir.appendingPathComponent("settings-quiet.png"))
        UserDefaults.standard.set(wasInStep, forKey: QuietSync.syncKey)
        try await render(Form { PanelSettings() }.formStyle(.compact), size: CGSize(width: 520, height: 260), dark: true, chrome: .none,
                         to: dir.appendingPathComponent("settings-panel.png"))

        for tab in SettingsTab.allCases {
            let model = SettingsViewModel.mock()
            model.tab = tab
            try await render(SettingsView(viewModel: model), size: SettingsView.size, dark: tab == .screen || tab == .appearance, chrome: .titled,
                             to: dir.appendingPathComponent("settings-\(tab.rawValue).png"))
        }
        // All of it, without scrolling.
        try await render(AppearanceSettings().windowLook(), size: CGSize(width: 480, height: 1010), dark: true, chrome: .none,
                         to: dir.appendingPathComponent("settings-appearance-all.png"))
        for (page, height) in [(ScreenPage.general, 820.0), (.picture, 1160), (.sound, 620), (.control, 640), (.phone, 660), (.expert, 620)] {
            try await render(ScreenSettings(page: .constant(page)).windowLook(), size: CGSize(width: 480, height: height), dark: page != .picture, chrome: .none,
                             to: dir.appendingPathComponent("settings-screen-\(page.rawValue)-all.png"))
        }

        let request = DomoAppModel.mockPairRequest().incomingPairRequest!
        try await render(PairRequestSheet(request: request, onAccept: {}, onDecline: {}), size: nil,
                         dark: false, chrome: .none, to: dir.appendingPathComponent("pair-request-light.png"))
        try await render(ConnectByIPSheet { _ in true }, size: nil,
                         dark: false, chrome: .none, to: dir.appendingPathComponent("connect-ip-light.png"))
        for dark in [false, true] {
            let suffix = dark ? "dark" : "light"
            for tab in PanelTab.allCases {
                try await render(MenuBarView(appModel: .mock(), tab: tab), size: nil, dark: dark, chrome: .none, isReal: tab == .notifications,
                                 to: dir.appendingPathComponent("menubar-\(tab.rawValue)-\(suffix).png"))
            }
            try await render(RingingView(deviceName: "Pixel 9 Pro") {}, size: nil, dark: dark, chrome: .none, to: dir.appendingPathComponent("ringing-\(suffix).png"))
            try await render(calls, size: nil, dark: dark, chrome: .none, isReal: true, to: dir.appendingPathComponent("calls-\(suffix).png"))
        }
        try await render(MenuBarView(appModel: .mockPairRequest()), size: nil, dark: false, chrome: .none, to: dir.appendingPathComponent("menubar-pair-light.png"))
        // What's found, and what the chosen row offers.
        for (name, row, isDark) in [("app", "app/com.example.mail", true), ("person", "person/maya", true), ("person", "person/maya", false),
                                    ("call", "person/marcus", true), ("writing", "person/maya", true), ("writing", "person/maya", false),
                                    ("message", "message", true), ("notification", "notification/mock_phone/0|com.example.mail|3|null|10102", false)] {
            let model = DomoAppModel.mock(), search = PanelSearch("ma")
            var row = row
            if row == "message" {
                let found = FoundMessage.search(model.connectedDevices[0].smsThreads, for: search.words)
                row = SearchHit.message(try #require(found.first)).id
            }
            search.showDemo(lit: row, isArmed: name == "call", writer: name == "writing" ? model.connectedDevices[0] : nil)
            try await render(MenuBarView(appModel: model, tab: .phone, search: search), size: nil, dark: isDark, chrome: .none, isReal: true,
                             to: dir.appendingPathComponent("menubar-search-\(name)-\(isDark ? "dark" : "light").png"))
        }
        // Two phones that send texts.
        let both = DomoAppModel.mock(), second = DeviceViewModel(id: "mock_second", name: "Redmi Note 13", batteryPercent: 64), writing = PanelSearch("ma")
        second.canText = true
        second.contacts = ContactBook(["max": Contact(name: "Max Winter", numbers: ["+1 646 555 0155"], photo: nil)])
        second.smsThreads = [SMSConversation(threadId: 104, addresses: ["+1 646 555 0155"], messages: [
            SMSMessage(body: "The market is on Saturday this time", addresses: ["+1 646 555 0155"], date: Date().addingTimeInterval(-7200), type: 1, threadId: 104, read: true),
        ])]
        both.connectedDevices.append(second)
        writing.showDemo(lit: "person/maya", writer: both.connectedDevices[0])
        try await render(MenuBarView(appModel: both, tab: .phone, search: writing), size: nil, dark: true, chrome: .none, isReal: true,
                         to: dir.appendingPathComponent("menubar-search-phones-dark.png"))
        try await render(MenuBarView(appModel: .mock(), tab: .phone, search: PanelSearch("+1 415 555 0")), size: nil, dark: true, chrome: .none, isReal: true,
                         to: dir.appendingPathComponent("menubar-search-number-dark.png"))
        let wereChosen = UserDefaults.standard.object(forKey: PanelButton.key)
        UserDefaults.standard.set(PanelButton.store([.screen, .ring, .clipboard, .files, .scan]), forKey: PanelButton.key)
        try await render(MenuBarView(appModel: .mock()), size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("menubar-buttons.png"))
        UserDefaults.standard.set(wereChosen, forKey: PanelButton.key)
        try await looking({ $0.theme = .black }) {
            try await render(MenuBarView(appModel: .mock()), size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("menubar-black.png"))
        }
        // What the phone keeps to itself can't be searched without adb.
        PhoneLinkCenter.shared.showDemo([PhoneLink(known: KnownPhone(id: "away", name: "Pixel 9 Pro", model: "Pixel 9 Pro", deviceId: "mock_phone"), center: .shared)])
        try await render(MenuBarView(appModel: .mock(), tab: .phone, search: PanelSearch("zebra")), size: nil, dark: false, chrome: .none,
                         to: dir.appendingPathComponent("menubar-search-away-light.png"))
        // Only adb has the phone, and then nothing has.
        MirrorDemo.show(for: "nobody", over: .usb)
        try await render(MenuBarView(appModel: .mockEmpty()), size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("menubar-adb-only-dark.png"))
        PhoneLinkCenter.shared.showDemo([])
        try await render(MenuBarView(appModel: .mockEmpty()), size: nil, dark: false, chrome: .none, to: dir.appendingPathComponent("menubar-empty-light.png"))
        try await render(MenuBarView(appModel: .mock(), tab: .apps), size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("menubar-no-adb-dark.png"))
    }

    /// The card for calls in all its states.
    private var calls: some View {
        let caller = CallCard.Caller(name: "Maya Fernandes", isContact: true, number: "+1 415 555 0134", photo: nil, deviceName: "Pixel 9 Pro")
        let answered = Date().addingTimeInterval(-83)
        func card(_ phase: CallCard.Phase, waiting: CallControl.Order? = nil, problem: String? = nil, isControlled: Bool = true) -> CallCardView {
            CallCardView(caller: caller, phase: phase, waiting: waiting, problem: problem, isControlled: { isControlled }, give: { _ in }, silence: {}, dismiss: {})
        }
        return HStack(alignment: .top, spacing: 16) {
            card(.ringing(silenced: false, isSecond: false))
            card(.ringing(silenced: true, isSecond: false), isControlled: false)
            card(.ringing(silenced: false, isSecond: true), waiting: .answer)
            VStack(spacing: 10) {
                card(.onCall(since: answered))
                card(.onCall(since: answered), waiting: .hangUp)
                card(.onCall(since: answered), problem: "Another call is still on")
                card(.onCall(since: answered), isControlled: false)
            }
        }
        .padding(20)
    }

    /// Windows with a phone's picture in them.
    @Test(.enabled(if: outputDirectory != nil))
    func phoneWindows() async throws {
        let dir = try folder
        let link = MirrorDemo.show(over: .usb)
        let suite = "DomoSnapshots"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MirrorSettings(defaults: defaults)
        let wall = try wallpaper()
        defer { wall.close() }

        // Nothing else holds on to them here.
        var controllers: [MirrorWindowController] = []
        /// `size` is the picture's, and `x` where the window starts. All have
        /// their top at the same height.
        func open(_ content: MirrorSession.Content, _ picture: CVPixelBuffer?, phase: MirrorSession.Phase = .live, size: CGSize, x: CGFloat = 60, dark: Bool = true,
                  railOut: Bool = false, barOut: Bool = false, note: MirrorWindowModel.Note? = nil, isRecorded: Bool = false) async throws -> NSWindow {
            let room = CGSize(width: settings.railMode == .pinned ? Appearance.shared.buttonSize.side + 2 * RailLayout.padding : 0,
                              height: settings.barMode == .pinned ? MirrorMetrics.barHeight : 0)
            let session = MirrorSession(link: link, content: content, settings: settings)
            if isRecorded { session.showRecording(since: Date().addingTimeInterval(-83)) }
            let height = size.height + room.height
            let frame = CGRect(x: x, y: 708 - height, width: size.width + room.width, height: height)
            let controller = MirrorWindowController(session: session, frame: frame, settings: settings)
            controller.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            controller.showDemo(railOut: railOut, barOut: barOut, note: note)
            session.showDemo(picture, phase: phase)
            controller.window.contentView?.needsLayout = true
            try await Task.sleep(for: .milliseconds(700))
            session.showDemo(picture, phase: phase)
            try await Task.sleep(for: .milliseconds(300))
            controllers.append(controller)
            return controller.window
        }
        func show(_ content: MirrorSession.Content, _ picture: CVPixelBuffer?, phase: MirrorSession.Phase = .live, size: CGSize, dark: Bool = true,
                  railOut: Bool = false, barOut: Bool = false, note: MirrorWindowModel.Note? = nil, isRecorded: Bool = false, name: String) async throws {
            let window = try await open(content, picture, phase: phase, size: size, dark: dark, railOut: railOut, barOut: barOut, note: note, isRecorded: isRecorded)
            defer { window.close() }
            try await save([wall, window], to: dir.appendingPathComponent("phone-\(name).png"))
        }

        let notes = MirrorSession.Content.app(MirrorDemo.app("Notes")), music = MirrorSession.Content.app(MirrorDemo.app("Music"))
        let notesPicture = DemoScreens.notes(width: 720, height: 1280), musicPicture = DemoScreens.music(width: 640, height: 1120)
        settings.railMode = .pinned
        try await show(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), name: "screen-pinned-dark")
        try await show(notes, notesPicture, size: CGSize(width: 342, height: 608), dark: false, name: "app-pinned-light")
        try await looking({ $0.theme = .black }) {
            try await show(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), name: "screen-pinned-black")
        }
        try await looking({ $0.buttons = .glass; $0.buttonSize = .medium; $0.tint = .purple; $0.tintsWindows = true; $0.corners = .round }) {
            try await show(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), name: "screen-pinned-glass-purple")
        }
        try await show(notes, notesPicture, size: CGSize(width: 342, height: 608), isRecorded: true, name: "app-recorded-dark")
        settings.railMode = .autoHide
        try await show(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), railOut: true, name: "screen-rail-out-dark")
        try await show(notes, notesPicture, size: CGSize(width: 342, height: 608), dark: false, railOut: true, name: "app-rail-out-light")
        try await looking({ $0.buttons = .glass; $0.buttonSize = .medium }) {
            try await show(music, musicPicture, size: CGSize(width: 320, height: 560), railOut: true, name: "app-rail-out-glass-dark")
        }
        try await looking({ $0.buttons = .tinted; $0.buttonSize = .large; $0.tint = .orange; $0.material = .solid }) {
            try await show(music, musicPicture, size: CGSize(width: 320, height: 560), railOut: true, name: "app-rail-out-tinted-dark")
        }
        settings.barMode = .autoHide
        try await show(music, musicPicture, size: CGSize(width: 320, height: 560), barOut: true, name: "app-bar-out-dark")
        try await show(music, musicPicture, size: CGSize(width: 320, height: 560), note: .init(text: "Saved to Pictures", symbol: "checkmark"), name: "app-bare-dark")
        try await show(music, musicPicture, size: CGSize(width: 320, height: 560), railOut: true,
                       note: .init(text: "Recording saved to Movies", symbol: "checkmark"), isRecorded: true, name: "app-bare-recorded-dark")
        settings.barMode = .pinned
        try await show(music, nil, phase: .connecting, size: CGSize(width: 320, height: 560), name: "app-connecting-dark")
        try await show(.screen, DemoScreens.home(link), phase: .reconnecting, size: CGSize(width: 270, height: 600), name: "screen-reconnecting-dark")
        try await show(notes, nil, phase: .failed("The phone keeps ending the connection."), size: CGSize(width: 320, height: 420), dark: false, name: "app-failed-light")

        // A button's name next to it, and numbers over the picture.
        for (dark, side) in [(true, RailSide.right), (false, .left)] {
            settings.railMode = .pinned
            settings.railSide = side
            let window = try await open(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), dark: dark)
            defer { window.close() }
            controllers.last?.session.showNumbers(.init(codec: .h264, width: 1080, height: 2400, rate: 59.8, megabits: 7.6, decoding: 2.9))
            let buttons = HoverLabelPanel.anchors.allObjects.filter { $0.view?.window === window && $0.title.contains("Screenshot") }
            let button = try #require(buttons.first, "there's no button to name")
            HoverLabelPanel.shared.show(button)
            #expect(HoverLabelPanel.shared.isShown && window.frame.insetBy(dx: -24, dy: 0).contains(HoverLabelPanel.shared.frame))
            try await save([wall, window], to: dir.appendingPathComponent("phone-label-\(dark ? "dark" : "light").png"))
            HoverLabelPanel.shared.hide()
        }
        settings.railSide = .right

        try await render(AppPicker(link: link) { _ in }, size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("app-picker-dark.png"))

        // For the README, where the app itself would put them.
        wall.close()
        let calm = try wallpaper(isCalm: true)
        defer { calm.close() }
        let three = [
            try await open(.screen, DemoScreens.home(link), size: CGSize(width: 252, height: 560)),
            try await open(notes, notesPicture, size: CGSize(width: 288, height: 512)),
            try await open(music, musicPicture, size: CGSize(width: 288, height: 504)),
        ]
        defer { three.forEach { $0.close() } }
        let sizes = three.map { $0.frame.size }, desk = try #require(NSScreen.main).frame
        let places = MirrorPlacement.rows(in: desk) { _ in sizes }
        for (window, place) in zip(three, places) { window.setFrameOrigin(place.origin) }
        try await Task.sleep(for: .milliseconds(300))
        try await save([calm] + three, to: dir.appendingPathComponent("docs-windows.png"))

        // Full screen, where the title bar comes with the Mac's menu bar, and back.
        settings.railMode = .pinned
        let big = try await open(.screen, DemoScreens.home(link), size: CGSize(width: 279, height: 620), x: 34)
        defer { big.close() }
        let controller = try #require(controllers.last), before = big.frame
        big.toggleFullScreen(nil)
        try #require(await eventually(within: 12) { controller.model.isFullScreen }, "the window didn't go full screen")
        #expect(controller.model.bar == .away && controller.model.rail == .away)
        try await save([calm, big], to: dir.appendingPathComponent("phone-full-screen-dark.png"))
        big.toggleFullScreen(nil)
        try #require(await eventually(within: 12) { !controller.model.isFullScreen }, "the window stayed full screen")
        #expect(controller.model.bar == .beside && controller.model.rail == .beside)
        #expect(big.titleVisibility == .hidden && big.titlebarAppearsTransparent && big.frame == before)
        try await save([calm, big], to: dir.appendingPathComponent("phone-full-screen-over-dark.png"))
    }

    /// The window that scans: what the camera sees, the pages, and a page's
    /// corners.
    @Test(.enabled(if: outputDirectory != nil))
    func scanWindows() async throws {
        let dir = try folder, link = MirrorDemo.show(over: .usb)
        let suite = "DomoScanSnapshots", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let photoSize = CGSize(width: 1500, height: 2000)
        let near = SamplePage.corners(tilt: 14, spin: 5, distance: 370, in: photoSize), far = SamplePage.corners(tilt: 24, spin: -6, distance: 390, in: photoSize)
        let agreement = try SamplePage.agreement.photo(at: near, size: photoSize), menu = try SamplePage.menu.photo(at: far, size: photoSize)
        func page(_ photo: CIImage, _ corners: PageCorners) throws -> ScanPage {
            try #require(PageMaker.page(from: photo, mode: .document, outline: corners, look: .color, focus: PageCorners.usualFocus))
        }
        // Otherwise they'd be finished only while the pictures are taken.
        PageReader.prepare()
        let pages = [try page(agreement, near), try page(menu, far)]
        let first = try SamplePage.picture(of: agreement), second = try SamplePage.picture(of: menu)

        /// `prepare` runs once the window is there.
        func show(_ name: String, _ picture: CVPixelBuffer, phase: ScanCamera.Phase = .live, dark: Bool = true, mode: ScanMode = .document,
                  over wall: NSWindow, _ prepare: (ScanModel) async throws -> Void) async throws {
            let model = ScanModel(camera: ScanCamera(link: link), settings: ScanSettings(defaults: defaults), storage: MirrorSettings(defaults: defaults))
            model.settings.mode = mode
            model.camera.showDemo(picture, phase: phase)
            let controller = ScanWindowController(model: model)
            controller.put(at: CGRect(x: 80, y: 60, width: 860, height: 620), animated: false)
            controller.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            controller.show()
            defer { controller.window.close() }
            try await Task.sleep(for: .milliseconds(700))
            model.camera.showDemo(picture, phase: phase)
            try await prepare(model)
            try await Task.sleep(for: .milliseconds(400))
            try await save([wall, controller.window], to: dir.appendingPathComponent("\(name).png"))
        }

        let wall = try wallpaper()
        defer { wall.close() }
        try await show("scan-first-dark", first, over: wall) { $0.showDemo([], corners: near, progress: 0.6) }
        try await show("scan-done-light", second, dark: false, over: wall) { $0.showDemo(pages, corners: far, isDone: true) }
        try await show("scan-page-dark", second, over: wall) { model in
            model.showDemo(pages, selecting: 0)
            model.show(.init(text: "Saved to Documents", symbol: "checkmark", files: [dir]))
        }
        try await show("scan-page-light", second, dark: false, over: wall) { model in
            model.showDemo(pages, selecting: 1)
            model.setLook(.ink, of: pages[1].id)
            await model.settle()
        }
        try await show("scan-corners-dark", second, over: wall) { model in
            model.showDemo(pages, selecting: 1)
            model.startCrop()
            try #require(await eventually { model.crop?.image != nil })
        }
        try await show("scan-photo-dark", first, mode: .photo, over: wall) { $0.showDemo([]) }
        try await show("scan-failed-light", first, phase: .failed(ScanCamera.explanation(for: "Camera error: 1")), dark: false, over: wall) { $0.showDemo([]) }

        // For the README.
        wall.close()
        let calm = try wallpaper(isCalm: true)
        defer { calm.close() }
        for dark in [true, false] {
            try await show("docs-scan-\(dark ? "dark" : "light")", second, dark: dark, over: calm) { $0.showDemo([pages[0]], corners: far, progress: 0.7) }
        }
    }

    @Test(.enabled(if: outputDirectory != nil))
    func actionButtons() async throws {
        let dir = try folder
        for (name, isDark, material) in [("dark", true, WindowMaterial.frosted), ("light", false, .glass), ("solid-dark", true, .solid)] {
            try await looking({ $0.material = material.onThisMac }) {
                try await render(ActionButtonSheet(), size: nil, dark: isDark, chrome: .none, isReal: true, to: dir.appendingPathComponent("glass-buttons-\(name).png"))
            }
        }
    }

    /// The app's own windows, opened like people do, over something colourful
    /// that shows through them.
    @Test(.enabled(if: outputDirectory != nil))
    func realWindows() async throws {
        let dir = try folder
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        var wall = try wallpaper()
        defer { wall.close() }

        MirrorDemo.show()
        PhoneFilesController.shared.showDemoDrive(for: "mock_phone")
        let model = DomoAppModel.shared
        model.connectedDevices = [.mockConnectedPhone()]
        model.selectedDeviceId = "mock_phone"

        /// The windows that `open` opens.
        func opened(_ open: () -> Void) async -> NSWindow? {
            let before = Set(NSApp.windows.filter(\.isVisible).map { ObjectIdentifier($0) })
            open()
            var new: NSWindow?
            _ = await eventually(within: 5) {
                new = NSApp.windows.first { $0.isVisible && $0.frame.width > 200 && !before.contains(ObjectIdentifier($0)) }
                return new != nil
            }
            try? await Task.sleep(for: .milliseconds(900))
            return new
        }

        let looks: [(String, (Appearance) -> Void)] = [
            ("glass-dark", { $0.theme = .dark }), ("glass-light", { $0.theme = .light }),
            ("clear-dark", { $0.theme = .dark; $0.material = .clear; $0.translucency = 0.85 }),
            ("frosted-dark", { $0.theme = .dark; $0.material = .frosted }),
            ("black", { $0.theme = .black }), ("black-translucent", { $0.theme = .black; $0.translucency = 0.45 }),
            ("tinted-light", { $0.theme = .light; $0.tint = .pink; $0.tintsWindows = true; $0.corners = .round }),
        ]
        let main = try #require(await opened { DomoWindows.openMain(at: .overview) }, "the View menu didn't open the main window")
        for (name, look) in looks {
            try await looking(look) { try await save([wall, main], to: dir.appendingPathComponent("real-main-\(name).png")) }
        }
        DomoWindows.openMain(at: .notifications)
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.section == .notifications)
        main.close()

        let settings = try #require(await opened { DomoWindows.openSettings(at: .appearance) }, "the app menu didn't open Settings")
        #expect(SettingsViewModel.shared.tab == .appearance)
        for (name, look) in looks.prefix(2) {
            try await looking(look) { try await save([wall, settings], to: dir.appendingPathComponent("real-settings-\(name).png")) }
        }
        settings.close()

        try await panel(looks.filter { $0.0 != "clear-dark" }, over: wall, in: dir)

        // For the README.
        wall.close()
        wall = try wallpaper(isCalm: true)
        let shown = try #require(await opened { DomoWindows.openMain(at: .overview) })
        for (name, look) in looks.prefix(2) {
            for section in [DeviceSection.overview, .screen] {
                model.section = section
                try await looking(look) {
                    // What the runner really allows and reaches doesn't belong there.
                    model.notificationAuthStatus = .authorized
                    MirrorDemo.show()
                    try await save([wall, shown], to: dir.appendingPathComponent("docs-\(section.rawValue)-\(name).png"))
                }
            }
        }
        shown.close()
        // All as tall as the panel gets, to go next to each other.
        try await panel([("docs-dark", { $0.theme = .dark }), ("docs-light", { $0.theme = .light })], over: wall, in: dir,
                        height: PanelMetrics.headerHeight + PanelMetrics.listHeight)
        model.connectedDevices = []
        model.selectedDeviceId = nil
    }

    /// The icons of phone windows among those of the Mac's apps.
    @Test(.enabled(if: outputDirectory != nil && ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_ASK_DIR"] != nil))
    func dock() async throws {
        let dir = try folder, link = MirrorDemo.show(), catalog = MirrorCenter.shared.catalog(for: link)
        func icon(_ name: String) throws -> CGImage {
            try #require(catalog.picture(for: MirrorDemo.app(name).package))
        }
        /// As a phone has it that cuts icons only when it shows them.
        func square(_ symbol: String, _ top: Color, _ bottom: Color) throws -> CGImage {
            let renderer = ImageRenderer(content: Image(systemName: symbol).font(.system(size: 66)).foregroundStyle(.white).frame(width: 147, height: 147)
                .background(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)))
            return try #require(renderer.cgImage)
        }
        let subjects: [(String, DockArt.Subject)] = [
            ("Pixel 9 Pro", .phone), ("Maps", .icon(try icon("Maps"))), ("Mail", .icon(try icon("Mail"))), ("Chat", .icon(try square("bubble.left.fill", .mint, .green))),
            ("Notes", .icon(try square("note.text", .white, .yellow))), ("Quill", .letter("Q", hue: 0.8)),
        ]
        let strip = HStack(spacing: 4) {
            ForEach(0..<subjects.count, id: \.self) { index in
                if let picture = DockArt.picture(of: subjects[index].1, size: 256) { Image(decorative: picture, scale: 2) }
            }
        }
        try await render(strip.padding(10), size: nil, dark: false, chrome: .none, to: dir.appendingPathComponent("dock-icons-light.png"))
        try await render(strip.padding(10), size: nil, dark: true, chrome: .none, to: dir.appendingPathComponent("dock-icons-dark.png"))

        // It hides while the other pictures are taken.
        func hideDock(_ isHidden: Bool) throws {
            let shell = try Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "defaults write com.apple.dock autohide -bool \(isHidden); killall Dock"])
            shell.waitUntilExit()
        }
        try hideDock(false)
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("domo-dock-\(UUID().uuidString)", isDirectory: true)
        var running: [NSRunningApplication] = []
        for (name, subject) in subjects {
            let app = DockApp(phone: "demo", package: "com.example.\(name.filter(\.isLetter))", name: name)
            running.append(try await DockIcons.launch(app.make(showing: try #require(DockArt.icns(of: subject)), in: place)))
        }
        defer {
            running.forEach { $0.forceTerminate() }
            try? FileManager.default.removeItem(at: place)
            try? hideDock(true)
        }
        #expect(await eventually(within: 10) { running.allSatisfy(\.isFinishedLaunching) })
        try await Task.sleep(for: .seconds(4))
        let screen = try #require(NSScreen.screens.first).frame
        if let image = await Self.display(CGRect(x: 0, y: 0, width: screen.width, height: 120)) {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("real-dock.png"))
        }
    }

    /// The panel under the icon in the menu bar. There's no way to click on that
    /// in a test, so this asks for the panel like AppKit does after a click.
    private func panel(_ looks: [(String, (Appearance) -> Void)], over wall: NSWindow, in dir: URL, height: CGFloat? = nil) async throws {
        guard #available(macOS 27, *) else { return }
        let open = NSSelectorFromString("_requestExpandedInterfaceSession")
        guard let icon = NSApp.windows.first(where: { $0.className.contains("StatusBarWindow") }), let item = icon.value(forKey: "statusItem") as? NSStatusItem,
              item.responds(to: open) else {
            print("[panel] no icon in the menu bar")
            return
        }
        let link = try #require(PhoneLinkCenter.shared.phones.first)
        // The windows that were closed have let go of the phone.
        #expect(await eventually(within: 3) { !link.isInUse })
        for (name, look) in looks {
            try await looking(look) {
                _ = item.perform(open)
                var panel: NSWindow?
                let isOpen = await eventually(within: 4) {
                    panel = NSApp.windows.first { $0.isVisible && $0.className.contains("MenuBarExtra") }
                    return panel != nil
                }
                guard isOpen, let panel else {
                    Issue.record("the panel didn't open for \(name)")
                    return
                }
                try await Task.sleep(for: .milliseconds(700))
                #expect(panel.frame.width == PanelMetrics.width && link.isInUse)
                for (number, tab) in PanelTab.allCases.enumerated().reversed() {
                    // ⌘1 to ⌘3
                    let press = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil, characters: "\(number + 1)", charactersIgnoringModifiers: "\(number + 1)",
                                                 isARepeat: false, keyCode: UInt16(18 + number))
                    #expect(press.map(panel.performKeyEquivalent) == true)
                    try await save([wall, panel], height: height, to: dir.appendingPathComponent("real-panel-\(name)-\(tab.rawValue).png"))
                }
                // Somebody to call or write to.
                if let field = panel.firstResponder as? NSTextView {
                    field.insertText("maya", replacementRange: field.selectedRange())
                    try await save([wall, panel], height: height, to: dir.appendingPathComponent("real-panel-\(name)-search.png"))
                } else {
                    print("[panel] nothing to type into for \(name)")
                }
                item.expandedInterfaceSession?.cancel()
                #expect(await eventually(within: 3) { !panel.isVisible && !link.isInUse })
                try await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    /// Something colourful behind windows that let it through.
    private func wallpaper(isCalm: Bool = false) throws -> NSWindow {
        let screen = try #require(NSScreen.main).frame
        let wall = NSWindow(contentRect: screen, styleMask: [.borderless], backing: .buffered, defer: false)
        wall.isReleasedWhenClosed = false
        wall.contentViewController = NSHostingController(rootView: Group {
            if isCalm { DemoScreens.CalmWallpaper() } else { DemoScreens.Wallpaper() }
        }.frame(width: screen.width, height: screen.height))
        wall.setFrame(screen, display: true)
        wall.orderFrontRegardless()
        return wall
    }

    /// Another look while `work` runs.
    private func looking(_ change: (Appearance) -> Void, _ work: () async throws -> Void) async rethrows {
        let look = Appearance.shared
        change(look)
        defer { look.reset() }
        try? await Task.sleep(for: .milliseconds(300))
        try await work()
    }

    /// Settings that only count while `work` runs, and aren't saved.
    private func with(_ settings: [String: Any], _ work: () async throws -> Void) async rethrows {
        let before = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(before.merging(settings) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(before, forName: UserDefaults.argumentDomain) }
        try await work()
    }

    /// Hosts `view` in a real window and snapshots the window frame, so toolbars
    /// and other window chrome are included. Without a size it's as large as it likes.
    /// `isReal` is for what has glass in it, which only the display shows.
    private func render<V: View>(_ view: V, size: CGSize?, dark: Bool, chrome: Chrome, isReal: Bool = false, to url: URL) async throws {
        let style: NSWindow.StyleMask = chrome == .none
            ? [.borderless]
            : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // Off the screen and behind everything, on a Mac that somebody uses.
        // Glass isn't drawn there.
        let isQuiet = ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_QUIET"] != nil
        let window = BareWindow(contentRect: CGRect(origin: isQuiet ? CGPoint(x: -9000, y: -9000) : CGPoint(x: 80, y: 80), size: size ?? CGSize(width: 100, height: 100)),
                                styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = .windowBackgroundColor
        window.title = chrome == .titled ? "Settings" : ""
        if chrome == .hiddenTitle {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        if let size {
            // Under a title bar that shows, the content starts below it.
            let bar: CGFloat = chrome == .titled ? window.frame.height - window.contentLayoutRect.height : 0
            window.contentViewController = NSHostingController(rootView: view.frame(width: size.width, height: size.height))
            window.setContentSize(CGSize(width: size.width, height: size.height + bar))
        } else {
            let host = NSHostingController(rootView: view.fixedSize())
            window.contentViewController = host
            window.setContentSize(host.sizeThatFits(in: CGSize(width: 1000, height: 1000)))
        }
        // Active, as people see the window they're using: accent-coloured
        // selection and controls that aren't dimmed.
        if isQuiet {
            window.orderBack(nil)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(900))
        if isReal, let image = await Self.display(window.frame) {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        try await save(window, to: url)
    }

    private func save(_ window: NSWindow, to url: URL) async throws {
        // DOMO_SNAPSHOT_SCALE=2 draws at that scale, for crisp marketing
        // images on a 1x display, at the cost of Liquid Glass.
        if let scale = ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_SCALE"].flatMap(Double.init), scale > 1,
           let frameView = window.contentView?.superview ?? window.contentView {
            frameView.layoutSubtreeIfNeeded()
            let bounds = frameView.bounds
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * scale), pixelsHigh: Int(bounds.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = bounds.size
            frameView.cacheDisplay(in: bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }

        // Capture through the window server, so Liquid Glass and materials
        // appear as they do on screen; cacheDisplay can't draw them.
        if let image = try? await Self.captureWindow(window) {
            let rep = NSBitmapImageRep(cgImage: image)
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        guard let frameView = window.contentView?.superview ?? window.contentView else { return }
        frameView.layoutSubtreeIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// All of `windows` but the first, which is behind them. With a `height`,
    /// there's as much of that one below shorter windows as they lack.
    private func save(_ windows: [NSWindow], height: CGFloat? = nil, to url: URL) async throws {
        try await Task.sleep(for: .milliseconds(500))
        guard let window = windows.last else { return }
        var shown = windows.dropFirst().reduce(window.frame) { $0.union($1.frame) }
        if let height, height > shown.height { shown = CGRect(x: shown.minX, y: shown.maxY - height, width: shown.width, height: height) }
        let around = shown.insetBy(dx: -24, dy: -24)
        if let image = await Self.display(around) {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
            return
        }
        do {
            if let image = try await Self.captureScreen(windows, around: around) {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
                return
            }
            print("[capture] no display or window for \(url.lastPathComponent)")
        } catch {
            print("[capture] \(url.lastPathComponent): \(error)")
        }
        try await save(window, to: url)
    }

    /// Part of the display, as people see it. The shell that runs the tests
    /// takes the picture when there's a file asking for it, as an app would need
    /// a permission. DOMO_SNAPSHOT_ASK_DIR says where it looks for those.
    private static func display(_ frame: CGRect) async -> CGImage? {
        guard let folder = ProcessInfo.processInfo.environment["DOMO_SNAPSHOT_ASK_DIR"], let screen = NSScreen.screens.first?.frame else { return nil }
        let name = URL(fileURLWithPath: folder).appendingPathComponent(UUID().uuidString)
        let ask = name.appendingPathExtension("ask"), picture = name.appendingPathExtension("png")
        guard FileManager.default.createFile(atPath: ask.path, contents: nil),
              await eventually(within: 8, { !FileManager.default.fileExists(atPath: ask.path) }),
              let png = try? Data(contentsOf: picture), let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            print("[capture] no picture of the display")
            return nil
        }
        try? FileManager.default.removeItem(at: picture)
        // Counted from the top there.
        let scale = CGFloat(image.width) / screen.width, part = frame.intersection(screen)
        return image.cropping(to: CGRect(x: part.minX * scale, y: (screen.height - part.maxY) * scale, width: part.width * scale, height: part.height * scale))
    }

    private static func captureScreen(_ windows: [NSWindow], around frame: CGRect) async throws -> CGImage? {
        let content = try await SCShareableContent.currentProcess
        let numbers = Set(windows.map { CGWindowID($0.windowNumber) })
        let shown = content.windows.filter { numbers.contains($0.windowID) }
        guard let display = content.displays.first, shown.count == windows.count else { return nil }
        let screen = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        // Counted from the top there.
        let part = CGRect(x: frame.minX, y: screen.height - frame.maxY, width: frame.width, height: frame.height).intersection(screen)
        let filter = SCContentFilter(display: display, including: shown)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = part
        configuration.width = Int(part.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(part.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private static func captureWindow(_ window: NSWindow) async throws -> CGImage? {
        let content = try await SCShareableContent.currentProcess
        guard let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        configuration.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}

/// The buttons that reach somebody, on a chosen row and on a panel: as they
/// are, under the pointer, and when there's nothing to do.
private struct ActionButtonSheet: View {
    var body: some View {
        VStack(spacing: 1) {
            line(tiles())
            line(tiles(isLit: true))
            line(tiles().disabled(true))
        }
        .padding(8)
        .background { WindowBackdrop(style: Appearance.shared.backdrop) }
    }

    private func line(_ tiles: some View) -> some View {
        HStack(spacing: 0) {
            tiles
                .frame(width: 140, height: 38)
                .background(.tint)
            tiles
                .frame(width: 140, height: 38)
        }
    }

    private func tiles(isLit: Bool = false) -> some View {
        HStack(spacing: 5) {
            tile("phone.fill", .call, isLit)
            tile("message.fill", .message, isLit)
            tile("xmark", .end, isLit)
            tile("macwindow.badge.plus", .clear, isLit)
        }
    }

    private func tile(_ symbol: String, _ tint: ActionTint, _ isLit: Bool) -> some View {
        ActionSymbol(name: symbol, size: 13)
            .frame(width: 26, height: 26)
            .actionGround(tint, radius: 6, isLit: isLit)
    }
}
