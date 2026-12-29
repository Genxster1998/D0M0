//
//  ScanSettings.swift
//  Domo
//
//  What the scan window keeps between two scans.
//

import Foundation
import Observation

nonisolated enum ScanMode: String, CaseIterable, Identifiable, Sendable {
    case document, photo

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

@Observable
final class ScanSettings {
    static let shared = ScanSettings()

    @ObservationIgnored private let defaults: UserDefaults

    var mode: ScanMode { didSet { defaults.set(mode.rawValue, forKey: "scan_mode") } }
    /// Takes a page by itself once it lies still.
    var isAutomatic: Bool { didSet { defaults.set(isAutomatic, forKey: "scan_automatic") } }
    /// Of new pages.
    var look: PageLook { didSet { defaults.set(look.rawValue, forKey: "scan_look") } }
    var documentFormat: ScanFormat { didSet { defaults.set(documentFormat.rawValue, forKey: "scan_format") } }
    var photoFormat: ScanFormat { didSet { defaults.set(photoFormat.rawValue, forKey: "scan_photo_format") } }
    /// Clockwise quarters that bring the picture of each camera upright.
    var backTurns: Int { didSet { defaults.set(backTurns, forKey: "scan_turns_back") } }
    var frontTurns: Int { didSet { defaults.set(frontTurns, forKey: "scan_turns_front") } }
    /// The Mac sounds like a camera when a picture was taken, and the phone
    /// buzzes.
    var clicks: Bool { didSet { defaults.set(clicks, forKey: "scan_click") } }
    var buzzes: Bool { didSet { defaults.set(buzzes, forKey: "scan_buzz") } }
    /// Its volume buttons take pictures.
    var hearsButtons: Bool { didSet { defaults.set(hearsButtons, forKey: "scan_buttons") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
        mode = defaults.string(forKey: "scan_mode").flatMap(ScanMode.init) ?? .document
        isAutomatic = bool("scan_automatic")
        look = defaults.string(forKey: "scan_look").flatMap(PageLook.init) ?? .color
        documentFormat = defaults.string(forKey: "scan_format").flatMap(ScanFormat.init) ?? .pdf
        photoFormat = defaults.string(forKey: "scan_photo_format").flatMap(ScanFormat.init) ?? .jpeg
        // Nearly every phone has its cameras built in like that.
        backTurns = defaults.object(forKey: "scan_turns_back") as? Int ?? 1
        frontTurns = defaults.object(forKey: "scan_turns_front") as? Int ?? 3
        clicks = bool("scan_click")
        buzzes = bool("scan_buzz")
        hearsButtons = bool("scan_buttons")
    }
}
