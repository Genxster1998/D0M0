//
//  Appearance.swift
//  Domo
//
//  Settings › Appearance: light, dark or black, what windows are made of, and
//  how their corners and buttons look.
//

import AppKit
import Observation
import SwiftUI

enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark, black

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        case .black: "Pitch Black"
        }
    }

    /// Nil follows the Mac.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark, .black: NSAppearance(named: .darkAqua)
        }
    }
}

/// What's behind the content of a window.
enum WindowMaterial: String, CaseIterable, Identifiable {
    case glass, clear, frosted, solid

    var id: Self { self }

    var title: String {
        switch self {
        case .glass: "Liquid Glass"
        case .clear: "Clear Glass"
        case .frosted: "Frosted"
        case .solid: "Solid"
        }
    }

    /// Glass came with macOS 26.
    static var choices: [WindowMaterial] {
        if #available(macOS 26, *) { return allCases }
        return [.frosted, .solid]
    }

    /// The nearest thing that this Mac can draw.
    var onThisMac: WindowMaterial { Self.choices.contains(self) ? self : .frosted }
}

enum TintChoice: String, CaseIterable, Identifiable {
    /// Glass as it is, like in the Mac's own apps.
    case pure
    case system, blue, purple, pink, red, orange, yellow, green, teal, gray

    var id: Self { self }
    var title: String {
        switch self {
        case .pure: "None, like the Mac's own apps"
        case .system: "The Mac's accent color"
        default: rawValue.capitalized
        }
    }

    /// For what has to be filled with something, such as a switch that is on.
    private static let graphite = NSColor(name: nil) { appearance in
        NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.42 : 0.38, alpha: 1)
    }

    /// Nil is the accent colour from System Settings.
    var color: NSColor? {
        switch self {
        case .pure: Self.graphite
        case .system: nil
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .gray: .systemGray
        }
    }
}

enum CornerStyle: String, CaseIterable, Identifiable {
    case square, small, round

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// Of panels, fields and buttons.
    var panel: CGFloat {
        switch self {
        case .square: 0
        case .small: 4
        case .round: 9
        }
    }

    /// Of a panel with buttons in it.
    var bar: CGFloat { self == .square ? 0 : panel + 4 }

    var window: CGFloat {
        switch self {
        case .square: 0
        case .small: 6
        case .round: 16
        }
    }
}

enum ButtonLook: String, CaseIterable, Identifiable {
    case plain, tinted, glass

    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// Between two buttons: ones with a face of their own shouldn't touch.
    var spacing: CGFloat { self == .plain ? 0 : 3 }
}

enum ButtonSize: String, CaseIterable, Identifiable {
    case small, medium, large

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var side: CGFloat {
        switch self {
        case .small: 24
        case .medium: 28
        case .large: 34
        }
    }

    var symbol: CGFloat {
        switch self {
        case .small: 12
        case .medium: 13.5
        case .large: 16
        }
    }
}

/// A window's own colour, which covers part of what shows through it.
struct Surface: Equatable {
    var isBlack = false
    /// Nil leaves it as it is.
    var tint: TintChoice?

    private static let share = 0.14

    /// Mixed for the appearance that is being drawn in.
    var color: NSColor {
        if isBlack { return .black }
        guard let tint else { return .windowBackgroundColor }
        return NSColor.windowBackgroundColor.blended(withFraction: Self.share, of: tint.color ?? .controlAccentColor) ?? .windowBackgroundColor
    }

    /// The same for SwiftUI.
    var fill: Color {
        if isBlack { return .black }
        let plain = Color(nsColor: .windowBackgroundColor)
        guard let tint else { return plain }
        return plain.mix(with: Color(nsColor: tint.color ?? .controlAccentColor), by: Self.share)
    }
}

@Observable
final class Appearance {
    static let shared = Appearance()

    @ObservationIgnored private let defaults: UserDefaults

    var theme: Theme {
        didSet {
            defaults.set(theme.rawValue, forKey: "look_theme")
            if self === Self.shared { wearTheme() }
        }
    }
    var material: WindowMaterial { didSet { defaults.set(material.rawValue, forKey: "look_material") } }
    /// How much of what's behind a window shows through its colour, from 0 to 1.
    /// Pitch black has its own, as it wouldn't be black with that of the others.
    var translucency: Double {
        get { isBlack ? throughBlack : throughColor }
        set { if isBlack { throughBlack = newValue } else { throughColor = newValue } }
    }
    private var throughColor: Double { didSet { defaults.set(throughColor, forKey: "look_translucency") } }
    private var throughBlack: Double { didSet { defaults.set(throughBlack, forKey: "look_translucency_black") } }
    var tint: TintChoice { didSet { defaults.set(tint.rawValue, forKey: "look_tint") } }
    /// The windows take on the tint too, not only what's in them.
    var tintsWindows: Bool { didSet { defaults.set(tintsWindows, forKey: "look_tints_windows") } }
    var corners: CornerStyle { didSet { defaults.set(corners.rawValue, forKey: "look_corners") } }
    var buttons: ButtonLook { didSet { defaults.set(buttons.rawValue, forKey: "look_buttons") } }
    /// Of a phone window's side buttons.
    var buttonSize: ButtonSize { didSet { defaults.set(buttonSize.rawValue, forKey: "look_button_size") } }

    private static let usualTranslucency = 0.5
    private static let versionKey = "look_version"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = defaults.string(forKey: "look_theme").flatMap(Theme.init) ?? .system
        material = (defaults.string(forKey: "look_material").flatMap(WindowMaterial.init) ?? .glass).onThisMac
        func share(_ key: String, _ usual: Double) -> Double { min(max(defaults.object(forKey: key) as? Double ?? usual, 0), 1) }
        throughColor = share("look_translucency", Self.usualTranslucency)
        throughBlack = share("look_translucency_black", 0)
        // Before version 2.3 everything had the accent colour and flat buttons.
        // Whoever had chosen something else keeps it.
        let isOld = defaults.integer(forKey: Self.versionKey) < 2
        let oldTint = defaults.string(forKey: "look_tint").flatMap(TintChoice.init)
        tint = isOld && oldTint == .system ? .pure : oldTint ?? .pure
        tintsWindows = defaults.bool(forKey: "look_tints_windows")
        corners = defaults.string(forKey: "look_corners").flatMap(CornerStyle.init) ?? .small
        let oldButtons = defaults.string(forKey: "look_buttons").flatMap(ButtonLook.init)
        buttons = isOld && oldButtons == .plain ? .glass : oldButtons ?? .glass
        buttonSize = defaults.string(forKey: "look_button_size").flatMap(ButtonSize.init) ?? .small
        if isOld {
            defaults.set(2, forKey: Self.versionKey)
            defaults.set(tint.rawValue, forKey: "look_tint")
            defaults.set(buttons.rawValue, forKey: "look_buttons")
        }
    }

    func reset() {
        theme = .system
        material = WindowMaterial.glass.onThisMac
        throughColor = Self.usualTranslucency
        throughBlack = 0
        tint = .pure
        tintsWindows = false
        corners = .small
        buttons = .glass
        buttonSize = .small
    }

    /// Light or dark for the whole app, its menus included.
    func wearTheme() { NSApp?.appearance = theme.appearance }

    // MARK: - For views

    var isBlack: Bool { theme == .black }

    /// Nothing has a colour that doesn't mean something.
    var isPure: Bool { tint == .pure }

    /// Whether buttons are glass, and not only something like it.
    var usesGlass: Bool { buttons == .glass && ActionTint.isGlass }

    /// Nil leaves views the Mac's accent colour.
    var tintColor: Color? { tint.color.map { Color(nsColor: $0) } }

    /// The tint, or red for what can't be undone, to write with: it can be read
    /// on whatever shows through a window.
    func textColor(in scheme: ColorScheme, isDestructive: Bool = false) -> Color {
        if isPure, !isDestructive { return .primary }
        let color = isDestructive ? Color(nsColor: .systemRed) : tintColor ?? .accentColor
        return scheme == .dark ? color.mix(with: .white, by: 0.42) : color.mix(with: .black, by: 0.2)
    }

    var backdrop: BackdropStyle {
        BackdropStyle(material: material, surface: Surface(isBlack: isBlack, tint: tintsWindows && !isPure ? tint : nil),
                      cover: material == .solid ? 1 : 1 - translucency, radius: corners.window)
    }
}
