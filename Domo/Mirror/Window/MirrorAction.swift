//
//  MirrorAction.swift
//  Domo
//
//  Everything a mirror window can do besides touching: the buttons at its side
//  show the ones that were chosen in Settings › Appearance, and their menu has
//  all of them.
//

import CoreGraphics
import Foundation

enum MirrorAction: String, CaseIterable, Identifiable {
    case back, home, recents
    case volumeUp, volumeDown
    case rotate, notifications, quickSettings
    case copyScreenshot, saveScreenshot, record
    case screenOff, power
    case apps, scan, sendFiles, onTop
    case zoomIn, zoomOut, actualSize
    case toPhone, startOver

    var id: Self { self }

    var title: String {
        switch self {
        case .back: "Back"
        case .home: "Home"
        case .recents: "Recent Apps"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .rotate: "Rotate"
        case .copyScreenshot: "Copy Screenshot"
        case .saveScreenshot: "Save Screenshot"
        case .record: "Record"
        case .notifications: "Notifications"
        case .quickSettings: "Quick Settings"
        case .screenOff: "Turn Off Phone Screen"
        case .power: "Power Button"
        case .apps: "Open an App"
        case .scan: "Scan Document"
        case .sendFiles: "Send Files…"
        case .onTop: "Keep on Top"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .actualSize: "Actual Size"
        case .toPhone: "Move to Phone"
        case .startOver: "Reconnect"
        }
    }

    var symbol: String {
        switch self {
        case .back: "chevron.backward"
        case .home: "circle"
        case .recents: "square"
        case .volumeUp: "speaker.plus"
        case .volumeDown: "speaker.minus"
        case .rotate: "rotate.right"
        case .copyScreenshot: "camera.on.rectangle"
        case .saveScreenshot: "photo.badge.arrow.down"
        case .record: "record.circle"
        case .notifications: "bell"
        case .quickSettings: "slider.horizontal.3"
        case .screenOff: "moon"
        case .power: "power"
        case .apps: "square.grid.2x2"
        case .scan: "doc.viewfinder"
        case .sendFiles: "paperplane"
        case .onTop: "pin"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .actualSize: "1.magnifyingglass"
        case .toPhone: "iphone.and.arrow.right.outward"
        case .startOver: "arrow.clockwise"
        }
    }

    /// Shown next to the title, and handled by the window.
    var shortcut: (key: Character, shifted: Bool)? {
        switch self {
        case .back: ("[", false)
        case .home: ("h", true)
        case .recents: ("r", true)
        case .rotate: ("r", false)
        case .copyScreenshot: ("c", true)
        case .saveScreenshot: ("s", false)
        case .record: ("e", false)
        case .notifications: ("n", true)
        case .apps: ("o", false)
        case .onTop: ("t", false)
        case .screenOff: ("d", true)
        case .zoomIn: ("+", false)
        case .zoomOut: ("-", false)
        case .actualSize: ("0", false)
        default: nil
        }
    }

    var help: String { withKeys(title) }

    /// What the action does right now, and the keys for it.
    func withKeys(_ title: String) -> String {
        guard let shortcut else { return title }
        return "\(title) (\(shortcut.shifted ? "⇧" : "")⌘\(shortcut.key.uppercased()))"
    }

    // MARK: - At the side

    /// Every action that can have a button at the window's side, in groups.
    static func choices(for kind: MirrorSession.Kind) -> [[MirrorAction]] {
        kind == .screen
            ? [[.back, .home, .recents], [.volumeUp, .volumeDown], [.rotate, .notifications, .quickSettings],
               [.copyScreenshot, .saveScreenshot, .record], [.screenOff, .power], [.apps, .scan, .sendFiles, .onTop], [.startOver]]
            : [[.back], [.volumeUp, .volumeDown], [.zoomIn, .zoomOut, .actualSize],
               [.copyScreenshot, .saveScreenshot, .record], [.toPhone, .power], [.apps, .scan, .sendFiles, .onTop], [.startOver]]
    }

    /// The ones that are there until other ones are chosen.
    static func usual(for kind: MirrorSession.Kind) -> Set<MirrorAction> {
        Set(choices(for: kind).joined()).subtracting([.quickSettings, .actualSize, .scan, .sendFiles, .startOver])
    }

    static func rail(for kind: MirrorSession.Kind, showing shown: Set<MirrorAction>) -> [[MirrorAction]] {
        choices(for: kind).map { $0.filter(shown.contains) }.filter { !$0.isEmpty }
    }

    /// When a window is too short for all of its buttons, these go first.
    private static let leastUseful: [MirrorAction] = [
        .startOver, .actualSize, .quickSettings, .scan, .sendFiles, .onTop, .notifications, .toPhone, .zoomOut, .zoomIn, .volumeUp, .volumeDown, .rotate,
        .screenOff, .record, .saveScreenshot, .copyScreenshot, .power, .apps, .recents, .home, .back,
    ]

    /// Of groups of buttons under each other.
    static func height(of groups: [[MirrorAction]], button: CGFloat, spacing: CGFloat, gap: CGFloat) -> CGFloat {
        groups.reduce(CGFloat(max(groups.count - 1, 0)) * gap) { height, group in
            height + CGFloat(group.count) * button + CGFloat(max(group.count - 1, 0)) * spacing
        }
    }

    /// The groups that fit in `height`, without the actions that don't.
    static func fitting(_ groups: [[MirrorAction]], height: CGFloat, button: CGFloat, spacing: CGFloat, gap: CGFloat) -> [[MirrorAction]] {
        var groups = groups
        for action in leastUseful where self.height(of: groups, button: button, spacing: spacing, gap: gap) > height {
            groups = groups.map { $0.filter { $0 != action } }.filter { !$0.isEmpty }
        }
        return groups
    }

    /// Which of these makes sense in this kind of window.
    func applies(to kind: MirrorSession.Kind) -> Bool {
        switch self {
        case .home, .recents, .notifications, .quickSettings, .screenOff, .rotate: kind == .screen
        case .zoomIn, .zoomOut, .actualSize, .toPhone: kind == .app
        default: true
        }
    }
}
