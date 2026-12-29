//
//  DomoLink.swift
//  Domo
//
//  Links into Domo: "domo://screen", "domo://app/maps", "domo://scan".
//  The icons of phone windows in the Dock are such links too, and scripts and
//  other apps can use them. A link may come from anywhere, a web page included,
//  so none of them sends, calls or deletes anything.
//

import AppKit

nonisolated enum DomoLink: Equatable, Sendable {
    /// The window of an app, by its package, or of the phone's screen.
    case window(phone: String?, package: String?)
    /// An app as people would call it.
    case app(String)
    case errand(PhoneErrand)
    /// A section of the main window.
    case section(String)
    /// Do Not Disturb was turned on or off on this Mac, an automation says.
    case quiet(Bool)

    static let scheme = "domo"

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let what = (parts.host ?? "").lowercased(), rest = parts.path.split(separator: "/").joined(separator: "/")
        let values = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        if what == "window" {
            let package = values["app"]
            // Android's names for apps, and nothing else.
            guard package.map({ $0.wholeMatch(of: #/[A-Za-z0-9_.]+/#) != nil }) ?? true else { return nil }
            self = .window(phone: values["phone"], package: package)
        } else if what == "app" {
            guard !rest.isEmpty else { return nil }
            self = .app(rest)
        } else if let errand = PhoneErrand(rawValue: what), errand.isForLinks {
            self = .errand(errand)
        } else if what == "open", !rest.isEmpty {
            self = .section(rest.lowercased())
        } else if what == "quiet", ["on", "off"].contains(rest.lowercased()) {
            self = .quiet(rest.lowercased() == "on")
        } else {
            return nil
        }
    }

    var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        switch self {
        case .window(let phone, let package):
            parts.host = "window"
            parts.queryItems = [("phone", phone), ("app", package)].compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        case .app(let name):
            parts.host = "app"
            parts.path = "/" + name
        case .errand(let errand): parts.host = errand.rawValue
        case .section(let name):
            parts.host = "open"
            parts.path = "/" + name
        case .quiet(let isOn):
            parts.host = "quiet"
            parts.path = isOn ? "/on" : "/off"
        }
        return parts.url ?? URL(fileURLWithPath: "/")
    }

    // MARK: - Following

    @MainActor
    func follow(with model: DomoAppModel = .shared) {
        let isOn = MirrorSettings.shared.isEnabled
        switch self {
        case .window(let phone, let package):
            let link = phone.map { id in PhoneLinkCenter.shared.phones.first { $0.id == id } } ?? model.currentPhone
            guard isOn, let link else { return DomoWindows.openMain(at: .screen) }
            let app = package.map { MirrorCenter.shared.catalog(for: link).app($0) ?? PhoneApp(package: $0, activity: "", name: PhoneApp.guessedName(for: $0)) }
            MirrorCenter.shared.open(app.map { MirrorSession.Content.app($0) } ?? .screen, on: link)
        case .app(let name):
            guard isOn, let link = model.currentPhone else { return DomoWindows.openMain(at: .screen) }
            let catalog = MirrorCenter.shared.catalog(for: link)
            guard let app = catalog.app(name) ?? catalog.matching(name).first else { return DomoWindows.openMain(at: .screen) }
            MirrorCenter.shared.open(.app(app), on: link)
        case .errand(let errand): errand.run(with: model)
        case .section(let name): DomoWindows.openMain(at: DeviceSection(rawValue: name) ?? .overview)
        case .quiet(let isOn): QuietSync.shared.macChanged(to: isOn)
        }
    }
}

/// What can be asked of the phone without going to one of Domo's windows
/// first: from the Dock and the menus, and most of it with links too.
nonisolated enum PhoneErrand: String, CaseIterable, Identifiable, Sendable {
    case screen, scan, photo, send, clipboard, ring

    var id: Self { self }

    var title: String {
        switch self {
        case .screen: "Phone Screen"
        case .scan: "Scan Document"
        case .photo: "Take Photo"
        case .send: "Send Files…"
        case .clipboard: "Send Clipboard"
        case .ring: "Ring Phone"
        }
    }

    var symbol: String {
        switch self {
        case .screen: "iphone.gen3"
        case .scan: "doc.viewfinder"
        case .photo: "camera"
        case .send: "paperplane"
        case .clipboard: "doc.on.clipboard"
        case .ring: "speaker.wave.3"
        }
    }

    /// The others do something to the phone right away.
    var isForLinks: Bool { ![.clipboard, .ring].contains(self) }

    /// Whether the phone can be reached the way it takes.
    @MainActor
    func isPossible(with model: DomoAppModel = .shared) -> Bool {
        switch self {
        case .screen, .scan, .photo: MirrorSettings.shared.isEnabled && model.currentPhone != nil
        case .send, .clipboard, .ring: model.primaryDevice != nil
        }
    }

    /// Without a phone, the main window says what's missing.
    @MainActor
    func run(with model: DomoAppModel = .shared) {
        guard isPossible(with: model) else { return DomoWindows.openMain(at: self == .screen ? .screen : .overview) }
        switch self {
        case .screen: model.openScreen()
        case .scan, .photo: if let phone = model.currentPhone { ScanCenter.shared.open(self == .scan ? .document : .photo, on: phone) }
        case .send:
            guard let device = model.primaryDevice else { return }
            NSApp.activate()
            device.sendFiles(FilePicker.chooseFiles(sendingTo: device.name))
        case .clipboard: model.primaryDevice?.sendClipboard()
        case .ring: model.primaryDevice?.findMyPhone()
        }
    }
}

// MARK: - The menu of Domo's icon in the Dock

enum DockMenu {
    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, symbol: String? = nil, image: NSImage? = nil, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(choose), keyEquivalent: "")
            target = self
            self.image = image ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        }

        required init(coder: NSCoder) { fatalError("not from a nib") }

        @objc private func choose() { run() }
    }

    static func make(for model: DomoAppModel = .shared) -> NSMenu {
        let menu = NSMenu()
        let errands = PhoneErrand.allCases.filter { $0.isPossible(with: model) }
        for errand in errands where [.screen, .scan, .photo].contains(errand) { menu.addItem(Item(errand.title, symbol: errand.symbol) { errand.run(with: model) }) }
        if MirrorSettings.shared.isEnabled, let link = model.currentPhone {
            let catalog = MirrorCenter.shared.catalog(for: link), apps = catalog.recentApps.prefix(6)
            if !apps.isEmpty { menu.addItem(.separator()) }
            for app in apps {
                menu.addItem(Item(app.name, image: catalog.icon(for: app.package).map { small($0) }) { MirrorCenter.shared.open(.app(app), on: link) })
            }
        }
        if menu.numberOfItems > 0, errands.contains(where: { ![.screen, .scan, .photo].contains($0) }) { menu.addItem(.separator()) }
        for errand in errands where ![.screen, .scan, .photo].contains(errand) { menu.addItem(Item(errand.title, symbol: errand.symbol) { errand.run(with: model) }) }
        return menu
    }

    private static func small(_ icon: NSImage) -> NSImage {
        NSImage(size: CGSize(width: 16, height: 16), flipped: false) { frame in
            NSBezierPath(roundedRect: frame, xRadius: 3.5, yRadius: 3.5).addClip()
            icon.draw(in: frame)
            return true
        }
    }
}
