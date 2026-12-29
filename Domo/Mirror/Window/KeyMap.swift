//
//  KeyMap.swift
//  Domo
//
//  Which Android key a Mac key stands for when it isn't text. Editing keys
//  follow the Mac's habits: Option moves by word, Command by line.
//

import AppKit

nonisolated enum KeyMap {
    nonisolated struct Stroke: Equatable, Sendable {
        var key: AndroidKey
        var meta: AndroidMeta = []
    }

    /// Mac key codes, which name a place on the keyboard.
    private static let keys: [UInt16: AndroidKey] = [
        36: .enter, 76: .enter, 48: .tab, 51: .backspace, 117: .forwardDelete, 53: .escape,
        123: .left, 124: .right, 125: .down, 126: .up,
        115: .moveHome, 119: .moveEnd, 116: .pageUp, 121: .pageDown,
        122: .function(1), 120: .function(2), 99: .function(3), 118: .function(4), 96: .function(5), 97: .function(6),
        98: .function(7), 100: .function(8), 101: .function(9), 109: .function(10), 103: .function(11), 111: .function(12),
    ]

    static let escapeCode: UInt16 = 53

    /// Nil for keys that type text, which goes through the Mac's input methods.
    static func stroke(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) -> Stroke? {
        var meta: AndroidMeta = []
        if modifiers.contains(.shift) { meta.insert(.shift) }

        if let key = keys[keyCode] {
            let isArrow = (123...126).contains(keyCode)
            if modifiers.contains(.command) {
                switch key {
                case .left: return Stroke(key: .moveHome, meta: meta)
                case .right: return Stroke(key: .moveEnd, meta: meta)
                case .up: return Stroke(key: .moveHome, meta: meta.union(.control))
                case .down: return Stroke(key: .moveEnd, meta: meta.union(.control))
                case .backspace: return Stroke(key: .backspace, meta: .alt)
                default: return nil
                }
            }
            if modifiers.contains(.option) { meta.insert(isArrow || key == .backspace || key == .forwardDelete ? .control : .alt) }
            if modifiers.contains(.control) { meta.insert(.control) }
            return Stroke(key: key, meta: meta)
        }

        // Control with a letter is a shortcut, in a terminal app for one.
        guard modifiers.contains(.control), !modifiers.contains(.command), let character = characters?.first,
              let key = AndroidKey.letter(character) ?? AndroidKey.digit(character) else { return nil }
        meta.insert(.control)
        if modifiers.contains(.option) { meta.insert(.alt) }
        return Stroke(key: key, meta: meta)
    }
}
