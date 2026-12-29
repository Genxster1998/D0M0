//
//  MirrorSettings.swift
//  Domo
//
//  Settings › Screen, and what Settings › Appearance has for phone windows.
//

import CoreGraphics
import Foundation
import Observation

nonisolated enum MirrorQuality: String, CaseIterable, Identifiable, Sendable {
    case automatic, sharp, balanced, light

    var id: Self { self }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .sharp: "Sharp"
        case .balanced: "Balanced"
        case .light: "Light"
        }
    }

    /// What automatic means on this kind of connection. `strain` counts how
    /// often the connection fell behind.
    func resolved(for route: RouteKind, strain: Int) -> MirrorQuality {
        guard self == .automatic else { return self }
        let ladder: [MirrorQuality] = [.sharp, .balanced, .light]
        let start = switch route {
        case .usb, .usbNetwork: 0
        case .local, .shizuku: 1
        case .tailscale: 2
        }
        return ladder[min(start + strain, ladder.count - 1)]
    }

    func video(strain: Int) -> ScrcpyOptions.Video {
        switch self {
        case .sharp: .init(codec: .h264, maxSize: 0, maxFPS: 60, bitRate: 20_000_000)
        case .automatic, .balanced: .init(codec: .h264, maxSize: 1920, maxFPS: 60, bitRate: 8_000_000)
        // H.265 needs about half the data for the same picture.
        case .light: .init(codec: .h265, maxSize: 1280, maxFPS: 30, bitRate: [4_000_000, 2_500_000, 1_200_000][min(max(strain, 0), 2)])
        }
    }
}

enum MirrorSoundPlace: String, CaseIterable, Identifiable {
    case mac, both, phone

    var id: Self { self }

    var title: String {
        switch self {
        case .mac: "This Mac"
        case .both: "This Mac and the phone"
        case .phone: "The phone"
        }
    }
}

/// When this Mac's display stays on although nobody touches the Mac.
enum DisplayWatch: String, CaseIterable, Identifiable {
    case never, playing, always

    var id: Self { self }

    var title: String {
        switch self {
        case .never: "Never"
        case .playing: "While the phone plays something"
        case .always: "While a phone window is in sight"
        }
    }
}

/// How long the phone is held on to for a window that nobody sees.
enum RestChoice: Double, CaseIterable, Identifiable {
    case one = 1, five = 5, ten = 10, thirty = 30, never = 0

    var id: Self { self }

    var title: String {
        switch self {
        case .one: "After a minute"
        case .never: "When it's closed"
        default: "After \(Int(rawValue)) minutes"
        }
    }
}

enum RailMode: String, CaseIterable, Identifiable {
    case autoHide, pinned, hidden

    var id: Self { self }

    var title: String {
        switch self {
        case .autoHide: "Hide automatically"
        case .pinned: "Always show"
        case .hidden: "Never show"
        }
    }
}

enum RailSide: String, CaseIterable, Identifiable {
    case left, right

    var id: Self { self }
    var title: String { self == .left ? "Left" : "Right" }
}

@Observable
final class MirrorSettings {
    static let shared = MirrorSettings()

    @ObservationIgnored private let defaults: UserDefaults

    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: "mirror_enabled") } }
    static let plainKey = "mirror_plain_adb"
    /// adb over a local network, where it isn't encrypted.
    var allowsPlainADB: Bool {
        didSet {
            defaults.set(allowsPlainADB, forKey: Self.plainKey)
            if self === Self.shared { PhoneLinkCenter.shared.allowsPlain = allowsPlainADB }
        }
    }
    var quality: MirrorQuality { didSet { defaults.set(quality.rawValue, forKey: "mirror_quality") } }
    var sound: MirrorSoundPlace { didSet { defaults.set(sound.rawValue, forKey: "mirror_sound") } }
    var barMode: RailMode { didSet { defaults.set(barMode.rawValue, forKey: "mirror_bar_mode") } }
    var railMode: RailMode { didSet { defaults.set(railMode.rawValue, forKey: "mirror_rail_mode") } }
    var railSide: RailSide { didSet { defaults.set(railSide.rawValue, forKey: "mirror_rail_side") } }
    /// Keeps the phone's own screen dark while its picture is on the Mac.
    var turnsScreenOff: Bool { didSet { defaults.set(turnsScreenOff, forKey: "mirror_screen_off") } }
    /// Closing an app's window closes the app, instead of leaving it on the phone.
    var closesApps: Bool { didSet { defaults.set(closesApps, forKey: "mirror_close_apps") } }
    /// Everything that was chosen for scrcpy by hand.
    var tuning: MirrorTuning {
        didSet {
            guard tuning != oldValue else { return }
            if tuning == MirrorTuning() { defaults.removeObject(forKey: "mirror_tuning") } else { defaults.set(try? JSONEncoder().encode(tuning), forKey: "mirror_tuning") }
        }
    }
    var keepsOnTop: Bool { didSet { defaults.set(keepsOnTop, forKey: "mirror_on_top") } }
    /// When the phone is let go of for a window that is out of sight.
    var rest: RestChoice { didSet { defaults.set(rest.rawValue, forKey: "mirror_rests_after") } }
    var displayWatch: DisplayWatch { didSet { defaults.set(displayWatch.rawValue, forKey: "mirror_display_watch") } }
    /// Every phone window has an icon in the Dock.
    var hasDockIcons: Bool { didSet { defaults.set(hasDockIcons, forKey: "mirror_dock_icons") } }
    /// Windows open where they were last, instead of in the middle.
    var keepsPlaces: Bool { didSet { defaults.set(keepsPlaces, forKey: "mirror_keep_places") } }
    /// Where screenshots, recordings and scans go, if not to Pictures, Movies
    /// and Documents.
    var chosenFolder: URL? { didSet { defaults.set(chosenFolder?.path, forKey: "mirror_screenshot_folder") } }
    /// The buttons at the side of each kind of window.
    private(set) var buttons: [MirrorSession.Kind: Set<MirrorAction>] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
        isEnabled = bool("mirror_enabled", true)
        allowsPlainADB = bool(Self.plainKey, false)
        quality = defaults.string(forKey: "mirror_quality").flatMap(MirrorQuality.init) ?? .automatic
        sound = defaults.string(forKey: "mirror_sound").flatMap(MirrorSoundPlace.init) ?? .mac
        barMode = defaults.string(forKey: "mirror_bar_mode").flatMap(RailMode.init) ?? .pinned
        railMode = defaults.string(forKey: "mirror_rail_mode").flatMap(RailMode.init) ?? .autoHide
        railSide = defaults.string(forKey: "mirror_rail_side").flatMap(RailSide.init) ?? .right
        turnsScreenOff = bool("mirror_screen_off", false)
        closesApps = bool("mirror_close_apps", true)
        tuning = defaults.data(forKey: "mirror_tuning").map(MirrorTuning.read) ?? MirrorTuning()
        keepsOnTop = bool("mirror_on_top", false)
        keepsPlaces = bool("mirror_keep_places", false)
        rest = (defaults.object(forKey: "mirror_rests_after") as? Double).flatMap(RestChoice.init) ?? .ten
        displayWatch = defaults.string(forKey: "mirror_display_watch").flatMap(DisplayWatch.init) ?? .playing
        hasDockIcons = bool("mirror_dock_icons", true)
        chosenFolder = defaults.string(forKey: "mirror_screenshot_folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        // The switch from before there was more to choose from.
        if bool("mirror_phone_keyboard", false) {
            tuning.keyboardPlace = .window
            defaults.set(try? JSONEncoder().encode(tuning), forKey: "mirror_tuning")
        }
        defaults.removeObject(forKey: "mirror_phone_keyboard")
        // A button that came with an update is new to a set chosen before.
        let known = defaults.stringArray(forKey: "mirror_buttons_known") ?? MirrorAction.allCases.filter { $0 != .record }.map(\.rawValue)
        for kind in MirrorSession.Kind.allCases {
            let usual = MirrorAction.usual(for: kind)
            guard let chosen = defaults.stringArray(forKey: Self.buttonsKey(kind)) else {
                buttons[kind] = usual
                continue
            }
            let new = usual.filter { !known.contains($0.rawValue) }
            buttons[kind] = new.union(chosen.compactMap(MirrorAction.init))
            if !new.isEmpty { defaults.set(chosen + new.map(\.rawValue), forKey: Self.buttonsKey(kind)) }
        }
        defaults.set(MirrorAction.allCases.map(\.rawValue), forKey: "mirror_buttons_known")
    }

    // MARK: - Buttons at the side

    private static func buttonsKey(_ kind: MirrorSession.Kind) -> String { "mirror_buttons_\(kind.rawValue)" }

    func shows(_ action: MirrorAction, in kind: MirrorSession.Kind) -> Bool { buttons[kind]?.contains(action) ?? false }

    func setShows(_ isShown: Bool, _ action: MirrorAction, in kind: MirrorSession.Kind) {
        var chosen = buttons[kind] ?? []
        if isShown { chosen.insert(action) } else { chosen.remove(action) }
        buttons[kind] = chosen
        defaults.set(chosen.map(\.rawValue).sorted(), forKey: Self.buttonsKey(kind))
    }

    /// Title bar, side and buttons as they were at first.
    func resetWindows() {
        barMode = .pinned
        railMode = .autoHide
        railSide = .right
        for kind in MirrorSession.Kind.allCases {
            buttons[kind] = MirrorAction.usual(for: kind)
            defaults.removeObject(forKey: Self.buttonsKey(kind))
        }
    }

    // MARK: - For the server

    /// What automatic means right now.
    func resolvedQuality(over route: RouteKind, strain: Int = 0) -> MirrorQuality { quality.resolved(for: route, strain: strain + MacPower.shared.strain) }

    /// What to ask scrcpy for on this kind of connection. The display of an
    /// app's window is up to the window.
    func options(isApp: Bool, over route: RouteKind, strain: Int = 0) -> ScrcpyOptions {
        var options = ScrcpyOptions()
        options.video = tuning.video(resolvedQuality(over: route, strain: strain).video(strain: strain), isApp: isApp)
        tuning.apply(to: &options, isApp: isApp)
        return options
    }

    // MARK: - Files

    var screenshotFolder: URL { chosenFolder ?? .picturesDirectory }
    var recordingFolder: URL { chosenFolder ?? .moviesDirectory }
    func scanFolder(isPhoto: Bool) -> URL { chosenFolder ?? (isPhoto ? .picturesDirectory : .documentsDirectory) }

    /// A name that isn't taken yet: "Clock 2026-12-25 at 21.04.33.png".
    nonisolated static func newFile(for title: String, type: String, in folder: URL, at date: Date = Date()) -> URL {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "\(title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")) \(time.string(from: date))"
        var file = folder.appendingPathComponent("\(name).\(type)"), number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(name) \(number).\(type)")
            number += 1
        }
        return file
    }

    // MARK: - Hiding

    /// Hides the buttons at the side for good, or brings them back the way they were.
    func toggleRail() {
        let key = "mirror_rail_before"
        if railMode == .hidden {
            railMode = defaults.string(forKey: key).flatMap(RailMode.init) ?? .autoHide
        } else {
            defaults.set(railMode.rawValue, forKey: key)
            railMode = .hidden
        }
    }

    // MARK: - Per app

    static let zoomRange = 0.5...2.0
    static let defaultZoom = 0.85

    /// How large an app draws itself: points on the Mac per unit of Android's.
    func zoom(for package: String) -> Double {
        let saved = defaults.double(forKey: "mirror_zoom_\(package)")
        return saved > 0 ? saved : Self.defaultZoom
    }

    func setZoom(_ zoom: Double, for package: String) { defaults.set(zoom, forKey: "mirror_zoom_\(package)") }

    /// Where a window was last, as its picture's frame on screen.
    func frame(for key: String) -> CGRect? {
        guard let text = defaults.string(forKey: "mirror_frame_\(key)") else { return nil }
        let frame = NSRectFromString(text)
        return frame.width > 50 && frame.height > 50 ? frame : nil
    }

    func setFrame(_ frame: CGRect, for key: String) { defaults.set(NSStringFromRect(frame), forKey: "mirror_frame_\(key)") }
}
