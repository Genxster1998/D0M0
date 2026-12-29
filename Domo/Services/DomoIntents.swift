//
//  DomoIntents.swift
//  Domo
//
//  What Shortcuts, Spotlight and Siri can ask the phone for, through Domo.
//

import AppIntents
import AppKit
import UniformTypeIdentifiers

/// Why something didn't work, as Shortcuts shows it.
nonisolated enum IntentProblem: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case isOff, noPhone, noDevice, noAnswer, noBattery

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .isOff: "Phone windows are turned off in Domo's settings."
        case .noPhone: "Domo has no phone to open windows of. The Screen section of its main window says what's missing."
        case .noDevice: "No phone is connected to Domo right now."
        case .noAnswer: "The phone didn't answer."
        case .noBattery: "The phone didn't say how full its battery is."
        }
    }
}

/// The phone that all of them mean: the one that's chosen in Domo.
enum IntentPhone {
    /// Seconds that it may take to show up. Domo may only just have been
    /// started for this.
    static var patience = 10.0

    static func wait<Value>(or problem: IntentProblem, for look: () -> Value?) async throws -> Value {
        let end = Date().addingTimeInterval(patience)
        while true {
            if let value = look() { return value }
            guard Date() < end else { throw problem }
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    /// One that adb knows.
    static func link(in model: DomoAppModel = .shared) async throws -> PhoneLink {
        guard MirrorSettings.shared.isEnabled else { throw IntentProblem.isOff }
        return try await wait(or: .noPhone) { model.currentPhone }
    }

    /// One that KDE Connect reaches.
    static func device(in model: DomoAppModel = .shared) async throws -> DeviceViewModel {
        try await wait(or: .noDevice) { model.primaryDevice }
    }

    /// Follows a link the way it goes when somebody clicks on it, which also
    /// brings Domo to the front. An app can't do that by itself.
    static func open(_ link: DomoLink) async throws {
        _ = try await NSWorkspace.shared.open([link.url], withApplicationAt: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
    }

    /// A copy: the system may take its file back once the shortcut goes on, and
    /// sending it takes longer than that. macOS clears the folder now and then.
    nonisolated static func copy(of file: IntentFile) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Domo Shortcuts/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = file.filename.replacingOccurrences(of: "/", with: "-"), place = folder.appendingPathComponent(name.isEmpty ? "File" : name)
        if let source = file.fileURL, (try? FileManager.default.copyItem(at: source, to: place)) != nil { return place }
        try file.data.write(to: place)
        return place
    }
}

// MARK: - Windows

nonisolated struct OpenPhoneScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Phone Screen"
    static let description = IntentDescription("Shows the phone's screen in a window.", categoryName: "Windows")

    @MainActor
    func perform() async throws -> some IntentResult {
        try await IntentPhone.open(.window(phone: try await IntentPhone.link().id, package: nil))
        return .result()
    }
}

nonisolated struct OpenPhoneAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Phone App"
    static let description = IntentDescription("Opens an app of the phone in a window of its own, or goes to that window if there is one.", categoryName: "Windows")
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$app) from the phone") }

    @Parameter(title: "App")
    var app: PhoneAppEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await IntentPhone.open(.window(phone: try await IntentPhone.link().id, package: app.id))
        return .result()
    }
}

nonisolated struct ScanDocumentIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Document"
    static let description = IntentDescription("Opens a window that scans pages with the phone's camera.", categoryName: "Camera")

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await IntentPhone.link()
        try await IntentPhone.open(.errand(.scan))
        return .result()
    }
}

nonisolated struct TakePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Take Photo with Phone"
    static let description = IntentDescription("Opens a window that takes photos with the phone's camera.", categoryName: "Camera")

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await IntentPhone.link()
        try await IntentPhone.open(.errand(.photo))
        return .result()
    }
}

// MARK: - Without a window

nonisolated struct PhoneScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Take Phone Screenshot"
    static let description = IntentDescription("Takes a picture of the phone's screen and passes it on.", categoryName: "Phone", resultValueName: "Screenshot")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let link = try await IntentPhone.link()
        link.hold()
        defer { link.release() }
        _ = try await IntentPhone.wait(or: .noAnswer) { link.route }
        let png = try await link.run("screencap -p").output
        guard png.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { throw IntentProblem.noAnswer }
        let name = MirrorSettings.newFile(for: link.name, type: "png", in: .temporaryDirectory).lastPathComponent
        return .result(value: IntentFile(data: png, filename: name, type: .png))
    }
}

nonisolated struct SendFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Files to Phone"
    static let description = IntentDescription("Sends files to the phone.", categoryName: "Phone")
    static var parameterSummary: some ParameterSummary { Summary("Send \(\.$files) to the phone") }

    @Parameter(title: "Files", supportedContentTypes: [.item], inputConnectionBehavior: .connectToPreviousIntentResult)
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult {
        let device = try await IntentPhone.device(), files = files
        device.sendFiles(try await Background.run { try files.map { try IntentPhone.copy(of: $0) } })
        return .result()
    }
}

nonisolated struct SendClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Send Clipboard to Phone"
    static let description = IntentDescription("Puts the text on this Mac's clipboard on the phone's too.", categoryName: "Phone")

    @MainActor
    func perform() async throws -> some IntentResult {
        try await IntentPhone.device().sendClipboard()
        return .result()
    }
}

nonisolated struct RingPhoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Ring Phone"
    static let description = IntentDescription("Makes the phone ring at full volume, to find it.", categoryName: "Phone")

    @MainActor
    func perform() async throws -> some IntentResult {
        try await IntentPhone.device().findMyPhone()
        return .result()
    }
}

nonisolated struct PhoneBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Phone Battery Level"
    static let description = IntentDescription("Tells how full the phone's battery is, in percent.", categoryName: "Phone", resultValueName: "Battery Level")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let device = try await IntentPhone.device()
        let level = try await IntentPhone.wait(or: .noBattery) { device.batteryPercent }
        return .result(value: level, dialog: "\(device.name) is at \(level) percent.")
    }
}

// MARK: - Apps

/// An app on the phone, to be chosen in Shortcuts.
nonisolated struct PhoneAppEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Phone App")
    static let defaultQuery = PhoneAppQuery()

    /// Its package.
    let id: String
    let name: String
    var icon: Data?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: icon.map { DisplayRepresentation.Image(data: $0) })
    }
}

nonisolated struct PhoneAppQuery: EntityStringQuery {
    /// Also for an app that isn't there right now, so that a shortcut keeps
    /// knowing what it opens.
    @MainActor
    func entities(for identifiers: [String]) async throws -> [PhoneAppEntity] {
        let catalog = await Self.loaded()
        return identifiers.map { Self.entity(for: catalog?.app($0) ?? PhoneApp(package: $0, activity: "", name: PhoneApp.guessedName(for: $0)), in: catalog) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [PhoneAppEntity] {
        guard let catalog = await Self.loaded() else { return [] }
        return catalog.matching(string).map { Self.entity(for: $0, in: catalog) }
    }

    /// The ones that were opened last come first.
    @MainActor
    func suggestedEntities() async throws -> [PhoneAppEntity] {
        guard let catalog = await Self.loaded() else { return [] }
        let recent = catalog.recentApps
        return (recent + catalog.apps.filter { !recent.contains($0) }).map { Self.entity(for: $0, in: catalog) }
    }

    @MainActor
    private static func loaded() async -> AppCatalog? {
        guard let link = try? await IntentPhone.link() else { return nil }
        let catalog = MirrorCenter.shared.catalog(for: link)
        catalog.refresh()
        if catalog.apps.isEmpty { _ = try? await IntentPhone.wait(or: .noAnswer) { catalog.apps.first } }
        return catalog
    }

    @MainActor
    private static func entity(for app: PhoneApp, in catalog: AppCatalog?) -> PhoneAppEntity {
        PhoneAppEntity(id: app.package, name: app.name, icon: catalog?.icon(for: app.package).flatMap(small))
    }

    /// There may be hundreds, and they are only shown in a list.
    @MainActor
    private static func small(_ icon: NSImage) -> Data? {
        guard let icon = icon.cgImage(forProposedRect: nil, context: nil, hints: nil), let picture = DockArt.picture(of: .icon(icon), size: 64) else { return nil }
        return NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])
    }
}

// MARK: - Ready to use

/// What Spotlight and Siri offer without anybody making a shortcut first.
nonisolated struct DomoShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.blue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenPhoneScreenIntent(), phrases: ["Open my phone in \(.applicationName)", "Show my phone with \(.applicationName)"],
                    shortTitle: "Phone Screen", systemImageName: "iphone.gen3")
        AppShortcut(intent: OpenPhoneAppIntent(), phrases: ["Open \(\.$app) with \(.applicationName)", "Open a phone app with \(.applicationName)"],
                    shortTitle: "Open Phone App", systemImageName: "square.grid.2x2")
        AppShortcut(intent: ScanDocumentIntent(), phrases: ["Scan with \(.applicationName)", "Scan a document with \(.applicationName)"],
                    shortTitle: "Scan Document", systemImageName: "doc.viewfinder")
        AppShortcut(intent: TakePhotoIntent(), phrases: ["Take a photo with \(.applicationName)"], shortTitle: "Take Photo", systemImageName: "camera")
        AppShortcut(intent: PhoneScreenshotIntent(), phrases: ["Take a phone screenshot with \(.applicationName)"], shortTitle: "Phone Screenshot",
                    systemImageName: "camera.viewfinder")
        AppShortcut(intent: SendClipboardIntent(), phrases: ["Send my clipboard with \(.applicationName)"], shortTitle: "Send Clipboard", systemImageName: "doc.on.clipboard")
        AppShortcut(intent: RingPhoneIntent(), phrases: ["Ring my phone with \(.applicationName)", "Find my phone with \(.applicationName)"],
                    shortTitle: "Ring Phone", systemImageName: "speaker.wave.3")
        AppShortcut(intent: PhoneBatteryIntent(), phrases: ["Get my phone's battery level from \(.applicationName)"], shortTitle: "Phone Battery",
                    systemImageName: "battery.75percent")
    }

    /// There are other apps on the phone than a moment ago.
    @MainActor
    static func appsChanged() { if !DomoApp.isTesting { updateAppShortcutParameters() } }
}
