//
//  ControlMessage.swift
//  Domo
//
//  What the Mac tells the scrcpy server on the phone to do, as bytes. All
//  numbers are big-endian. Matches ControlMessageReader.java in scrcpy 5.2.
//

import Foundation

/// The key codes this app uses, from Android's KeyEvent.
nonisolated struct AndroidKey: RawRepresentable, Hashable, Sendable {
    let rawValue: Int32
    init(rawValue: Int32) { self.rawValue = rawValue }
    init(_ rawValue: Int32) { self.rawValue = rawValue }

    static let home = AndroidKey(3), back = AndroidKey(4)
    static let up = AndroidKey(19), down = AndroidKey(20), left = AndroidKey(21), right = AndroidKey(22)
    static let volumeUp = AndroidKey(24), volumeDown = AndroidKey(25), power = AndroidKey(26)
    static let tab = AndroidKey(61), space = AndroidKey(62), enter = AndroidKey(66), backspace = AndroidKey(67)
    static let pageUp = AndroidKey(92), pageDown = AndroidKey(93)
    static let escape = AndroidKey(111), forwardDelete = AndroidKey(112)
    static let moveHome = AndroidKey(122), moveEnd = AndroidKey(123)
    static let mute = AndroidKey(164), recents = AndroidKey(187), wakeUp = AndroidKey(224)
    static let paste = AndroidKey(279)

    /// A letter key, for shortcuts such as Ctrl-A.
    static func letter(_ character: Character) -> AndroidKey? {
        guard let ascii = character.lowercased().first?.asciiValue, (97...122).contains(ascii) else { return nil }
        return AndroidKey(29 + Int32(ascii - 97))
    }

    static func digit(_ character: Character) -> AndroidKey? {
        guard let ascii = character.asciiValue, (48...57).contains(ascii) else { return nil }
        return AndroidKey(7 + Int32(ascii - 48))
    }

    static func function(_ number: Int) -> AndroidKey { AndroidKey(130 + Int32(number)) }
}

/// Modifier keys, from Android's KeyEvent.META_*.
nonisolated struct AndroidMeta: OptionSet, Sendable {
    let rawValue: Int32
    static let shift = AndroidMeta(rawValue: 0x41)
    static let alt = AndroidMeta(rawValue: 0x12)
    static let control = AndroidMeta(rawValue: 0x3000)
}

/// A finger on the picture. The size is the picture's, so the server can drop
/// a touch meant for a picture that has rotated since.
nonisolated struct PicturePoint: Equatable, Sendable {
    var x: Int32
    var y: Int32
    var width: UInt16
    var height: UInt16
}

nonisolated struct ControlMessage: Equatable, Sendable {
    let data: Data
    /// Set for finger moves: a newer move of the same finger replaces an
    /// unsent older one, so a slow link doesn't replay every step.
    var movingFinger: Int64?

    nonisolated enum Press: UInt8, Sendable { case down = 0, up = 1 }
    nonisolated enum Touch: UInt8, Sendable { case down = 0, up = 1, move = 2, hover = 7 }
    nonisolated enum CopyKey: UInt8, Sendable { case none = 0, copy = 1, cut = 2 }

    /// Two fingers, for pinching; anything else uses the first.
    static let firstFinger: Int64 = -2
    static let secondFinger: Int64 = -3
    /// A real mouse, which has more than one button.
    static let mousePointer: Int64 = -1

    private init(_ type: UInt8, _ fill: (inout Data) -> Void = { _ in }) {
        var data = Data([type])
        fill(&data)
        self.data = data
    }

    // MARK: Keys and text

    static func key(_ key: AndroidKey, _ press: Press, repeats: Int32 = 0, meta: AndroidMeta = []) -> ControlMessage {
        ControlMessage(0) {
            $0.append(press.rawValue)
            $0.appendBigEndian(key.rawValue)
            $0.appendBigEndian(repeats)
            $0.appendBigEndian(meta.rawValue)
        }
    }

    static func press(_ key: AndroidKey, meta: AndroidMeta = []) -> [ControlMessage] {
        [.key(key, .down, meta: meta), .key(key, .up, meta: meta)]
    }

    /// Longest text the server types in one message, in bytes.
    static let textLimit = 300

    static func text(_ text: String) -> [ControlMessage] {
        pieces(of: text, limit: textLimit).map { piece in
            ControlMessage(1) {
                $0.appendBigEndian(UInt32(piece.utf8.count))
                $0.append(contentsOf: piece.utf8)
            }
        }
    }

    /// Splits between characters, never inside one.
    static func pieces(of text: String, limit: Int) -> [String] {
        var pieces: [String] = [], current = "", size = 0
        for character in text {
            let length = character.utf8.count
            if size + length > limit, !current.isEmpty {
                pieces.append(current)
                current = ""
                size = 0
            }
            current.append(character)
            size += length
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    // MARK: Fingers

    static func touch(_ touch: Touch, finger: Int64 = firstFinger, at point: PicturePoint) -> ControlMessage {
        var message = ControlMessage(2) {
            $0.append(touch.rawValue)
            $0.appendBigEndian(finger)
            $0.append(point)
            $0.appendBigEndian(touch == .up ? UInt16(0) : UInt16.max)   // pressure
            $0.appendBigEndian(Int32(0))                                 // action button
            $0.appendBigEndian(Int32(0))                                 // buttons
        }
        if touch == .move { message.movingFinger = finger }
        return message
    }

    /// Android's names for the buttons of a mouse.
    nonisolated enum MouseButton: Int32, Sendable { case none = 0, right = 2, middle = 4, back = 8, forward = 16 }

    /// The mouse with one of its other buttons, or only passing over something.
    static func mouse(_ touch: Touch, _ button: MouseButton = .none, at point: PicturePoint) -> ControlMessage {
        var message = ControlMessage(2) {
            $0.append(touch.rawValue)
            $0.appendBigEndian(mousePointer)
            $0.append(point)
            $0.appendBigEndian(touch == .up || touch == .hover ? UInt16(0) : UInt16.max)
            $0.appendBigEndian(touch == .down || touch == .up ? button.rawValue : 0)
            $0.appendBigEndian(touch == .up ? 0 : button.rawValue)
        }
        if touch == .move || touch == .hover { message.movingFinger = mousePointer }
        return message
    }

    /// `horizontal` and `vertical` are in notches of a mouse wheel.
    static func scroll(at point: PicturePoint, horizontal: Double, vertical: Double) -> ControlMessage {
        ControlMessage(3) {
            $0.append(point)
            $0.appendBigEndian(fixedPoint(horizontal))
            $0.appendBigEndian(fixedPoint(vertical))
            $0.appendBigEndian(Int32(0))
        }
    }

    /// -16...16 as a signed 16-bit fraction.
    static func fixedPoint(_ notches: Double) -> Int16 {
        let value = (max(-1, min(1, notches / 16)) * 32768).rounded()
        return value >= 32767 ? .max : Int16(value)
    }

    // MARK: The phone

    /// Back, or the power button when the screen is off.
    static func backOrScreenOn(_ press: Press) -> ControlMessage { ControlMessage(4) { $0.append(press.rawValue) } }
    static let expandNotifications = ControlMessage(5)
    static let expandSettings = ControlMessage(6)
    static let collapsePanels = ControlMessage(7)
    static func setScreenPower(_ on: Bool) -> ControlMessage { ControlMessage(10) { $0.append(on ? 1 : 0) } }
    static let rotate = ControlMessage(11)
    /// Starts the video over, with a complete picture first.
    static let resetVideo = ControlMessage(17)

    /// `afresh` ends it first, if it runs.
    static func startApp(_ package: String, afresh: Bool = false) -> ControlMessage {
        ControlMessage(16) {
            let name = Data(((afresh ? "+" : "") + package).utf8.prefix(255))
            $0.append(UInt8(name.count))
            $0.append(name)
        }
    }

    static func resizeDisplay(width: UInt16, height: UInt16) -> ControlMessage {
        ControlMessage(21) {
            $0.appendBigEndian(width)
            $0.appendBigEndian(height)
        }
    }

    /// Makes a new file show up in the phone's gallery and file pickers.
    static func scanFile(_ path: String) -> ControlMessage {
        ControlMessage(22) {
            $0.appendBigEndian(UInt32(path.utf8.count))
            $0.append(contentsOf: path.utf8)
        }
    }

    // MARK: A keyboard of its own

    /// Android sees a keyboard with this description plugged in.
    static func plugIn(_ id: UInt16, name: String, description: Data) -> ControlMessage {
        ControlMessage(12) {
            let title = Data(name.utf8.prefix(127))
            $0.appendBigEndian(id)
            $0.appendBigEndian(UInt32(0))   // made by nobody
            $0.append(UInt8(title.count))
            $0.append(title)
            $0.appendBigEndian(UInt16(description.count))
            $0.append(description)
        }
    }

    static func report(_ data: Data, from id: UInt16) -> ControlMessage {
        ControlMessage(13) {
            $0.appendBigEndian(id)
            $0.appendBigEndian(UInt16(data.count))
            $0.append(data)
        }
    }

    static func unplug(_ id: UInt16) -> ControlMessage { ControlMessage(14) { $0.appendBigEndian(id) } }

    // MARK: The camera

    static func setTorch(_ on: Bool) -> ControlMessage { ControlMessage(18) { $0.append(on ? 1 : 0) } }
    static let zoomCameraIn = ControlMessage(19)
    static let zoomCameraOut = ControlMessage(20)

    // MARK: Clipboard

    static func getClipboard(_ key: CopyKey) -> ControlMessage { ControlMessage(8) { $0.append(key.rawValue) } }

    static let clipboardLimit = (1 << 18) - 14

    static func setClipboard(_ text: String, paste: Bool) -> ControlMessage {
        ControlMessage(9) {
            let body = Data((pieces(of: text, limit: clipboardLimit).first ?? "").utf8)
            $0.appendBigEndian(UInt64(0))   // no acknowledgement
            $0.append(paste ? 1 : 0)
            $0.appendBigEndian(UInt32(body.count))
            $0.append(body)
        }
    }
}

private nonisolated extension Data {
    mutating func append(_ point: PicturePoint) {
        appendBigEndian(point.x)
        appendBigEndian(point.y)
        appendBigEndian(point.width)
        appendBigEndian(point.height)
    }
}
