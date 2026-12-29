//
//  PhoneKeyboard.swift
//  Domo
//
//  Typing as single keys instead of text, for games and for apps with
//  shortcuts: either as Android's key codes, or as the reports of a keyboard
//  that Android takes for a real one.
//

import AppKit

/// USB's numbers for keys, which say where a key is and not what's on it.
nonisolated enum KeyUsage {
    static let capsLock: UInt8 = 0x39

    /// By the Mac's key codes.
    static let keys: [UInt16: UInt8] = [
        // Letters
        0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C, 38: 0x0D, 40: 0x0E, 37: 0x0F, 46: 0x10,
        45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14, 15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19, 13: 0x1A, 7: 0x1B, 16: 0x1C, 6: 0x1D,
        // 1 to 9, and 0
        18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24, 28: 0x25, 25: 0x26, 29: 0x27,
        // Return, Escape, Backspace, Tab, Space
        36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C,
        // - = [ ] \ ; ' ` , . / and the key next to the left Shift key
        27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31, 41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38, 10: 0x64,
        57: capsLock,
        // F1 to F12
        122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43, 103: 0x44, 111: 0x45,
        // Insert, Home, Page Up, Delete, End, Page Down, and the arrows
        114: 0x49, 115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
        // The number pad: / * - + Enter, 1 to 9, 0 and .
        71: 0x53, 75: 0x54, 67: 0x55, 78: 0x56, 69: 0x57, 76: 0x58, 83: 0x59, 84: 0x5A, 85: 0x5B, 86: 0x5C, 87: 0x5D, 88: 0x5E, 89: 0x5F,
        91: 0x60, 92: 0x61, 82: 0x62, 65: 0x63,
    ]

    /// Which of the keys that change others are down, one bit each: Control,
    /// Shift and Option at the left, and the same at the right. ⌘ stays with
    /// the Mac.
    static func modifiers(_ flags: NSEvent.ModifierFlags) -> UInt8 {
        // macOS tells the two sides apart in the lower bits.
        let sides: [(mac: UInt, usb: UInt8)] = [(0x1, 0x01), (0x2, 0x02), (0x20, 0x04), (0x2000, 0x10), (0x4, 0x20), (0x40, 0x40)]
        let raw = flags.rawValue
        let exact = sides.reduce(into: UInt8(0)) { if raw & $1.mac != 0 { $0 |= $1.usb } }
        // Events that a program made have none of those.
        var bits = exact
        if flags.contains(.control), exact & 0x11 == 0 { bits |= 0x01 }
        if flags.contains(.shift), exact & 0x22 == 0 { bits |= 0x02 }
        if flags.contains(.option), exact & 0x44 == 0 { bits |= 0x04 }
        return bits
    }

    /// Android's key code for one of USB's.
    static func android(_ usage: UInt8) -> AndroidKey? {
        switch usage {
        case 0x04...0x1D: AndroidKey(29 + Int32(usage - 0x04))   // A to Z
        case 0x1E...0x26: AndroidKey(8 + Int32(usage - 0x1E))    // 1 to 9
        case 0x27: AndroidKey(7)
        case 0x3A...0x45: AndroidKey.function(Int(usage - 0x39))
        case 0x59...0x61: AndroidKey(145 + Int32(usage - 0x59))  // on the number pad
        default: others[usage]
        }
    }

    private static let others: [UInt8: AndroidKey] = [
        0x28: .enter, 0x29: .escape, 0x2A: .backspace, 0x2B: .tab, 0x2C: .space,
        0x2D: AndroidKey(69), 0x2E: AndroidKey(70), 0x2F: AndroidKey(71), 0x30: AndroidKey(72), 0x31: AndroidKey(73), 0x33: AndroidKey(74),
        0x34: AndroidKey(75), 0x35: AndroidKey(68), 0x36: AndroidKey(55), 0x37: AndroidKey(56), 0x38: AndroidKey(76), 0x64: AndroidKey(73),
        capsLock: AndroidKey(115),
        0x49: AndroidKey(124), 0x4A: .moveHome, 0x4B: .pageUp, 0x4C: .forwardDelete, 0x4D: .moveEnd, 0x4E: .pageDown,
        0x4F: .right, 0x50: .left, 0x51: .down, 0x52: .up,
        0x53: AndroidKey(143), 0x54: AndroidKey(154), 0x55: AndroidKey(155), 0x56: AndroidKey(156), 0x57: AndroidKey(157), 0x58: AndroidKey(160),
        0x62: AndroidKey(144), 0x63: AndroidKey(158),
    ]

    /// The keys behind `modifiers`, as Android calls them.
    static let modifierKeys: [(bit: UInt8, key: AndroidKey)] = [
        (0x01, AndroidKey(113)), (0x02, AndroidKey(59)), (0x04, AndroidKey(57)), (0x10, AndroidKey(114)), (0x20, AndroidKey(60)), (0x40, AndroidKey(58)),
    ]

    static func meta(_ modifiers: UInt8) -> AndroidMeta {
        var meta: AndroidMeta = []
        if modifiers & 0x11 != 0 { meta.insert(.control) }
        if modifiers & 0x22 != 0 { meta.insert(.shift) }
        if modifiers & 0x44 != 0 { meta.insert(.alt) }
        return meta
    }
}

/// What a plugged-in keyboard has to say: all keys that are down right now.
nonisolated struct KeyboardReport: Equatable, Sendable {
    /// Tells the phone's keyboards from this Mac apart, of which there's one.
    static let id: UInt16 = 1

    var modifiers: UInt8 = 0
    private(set) var down: [UInt8] = []

    mutating func set(_ usage: UInt8, isDown: Bool) {
        down.removeAll { $0 == usage }
        if isDown { down.append(usage) }
    }

    /// The modifiers, nothing, and up to six keys. More than that is an error
    /// that keyboards report too.
    var data: Data {
        let keys = down.count > 6 ? Array(repeating: UInt8(1), count: 6) : down + Array(repeating: 0, count: 6 - down.count)
        return Data([modifiers, 0] + keys)
    }

    /// What such a report looks like, the way USB's keyboards describe it
    /// (Device Class Definition for HID 1.11, appendix B.1).
    static let description = Data([
        0x05, 0x01, 0x09, 0x06, 0xA1, 0x01,                          // a keyboard
        0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01,  // eight modifiers, one bit each
        0x75, 0x01, 0x95, 0x08, 0x81, 0x02,
        0x75, 0x08, 0x95, 0x01, 0x81, 0x01,                          // a byte that means nothing
        0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x75, 0x01, 0x95, 0x05, 0x91, 0x02,   // five lights
        0x75, 0x03, 0x95, 0x01, 0x91, 0x01,
        0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x15, 0x00, 0x25, 0x65,  // six keys, one byte each
        0x75, 0x08, 0x95, 0x06, 0x81, 0x00,
        0xC0,
    ])
}
