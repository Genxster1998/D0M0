//
//  MirrorTuning.swift
//  Domo
//
//  Settings › Screen: what somebody chose for scrcpy themselves. Nil and empty
//  leave it to Domo, which goes by the connection.
//

import Foundation

nonisolated struct MirrorTuning: Codable, Equatable, Sendable {
    // MARK: Picture

    var codec: VideoCodec?
    /// In Mbit/s.
    var bitRate: Double?
    /// Pictures per second, 0 for as many as there are.
    var frameRate: Double?
    /// Of the phone's screen, in pixels; 0 for all of them.
    var longestSide: Double?
    /// Phone pixels per point of an app window.
    var density: Double?
    var encoder: Encoder?
    var encoderOptions = ""
    /// What the picture's sides are multiples of: 1, 2, 4, 8 or 16.
    var alignment: Int?
    var ignoresEncoderLimits = false
    /// Gives up instead of trying a smaller picture.
    var insistsOnSize = false
    /// Milliseconds to hold pictures back, for even motion.
    var smoothing: Double = 0
    var orientation = CaptureOrientation.asIs
    var locksOrientation = false
    /// Width, height, and the place of the part to show, as "1080:1200:0:600".
    var crop = ""
    var angle: Double = 0

    // MARK: Sound

    var soundSource = SoundSource.playback
    var soundCodec: AudioCodec?
    /// In kbit/s.
    var soundBitRate: Double?
    /// In milliseconds.
    var soundDelay: Double?
    var soundEncoder = ""
    var soundEncoderOptions = ""

    // MARK: Control

    var keyboard = KeyboardMode.text
    var repeatsKeys = true
    var pastesAsKeys = false
    var rightClick = ClickAction.back
    var middleClick = ClickAction.home
    var fourthClick = ClickAction.back
    var fifthClick = ClickAction.recents
    var scrollSpeed: Double = 1
    var sendsPointer = false

    // MARK: The phone

    var wakesPhone = true
    var keepsAwake = true
    /// Seconds; nil leaves the phone's own.
    var screenTimeout: Double?
    var showsTouches = false
    var turnsOffAfterwards = false
    var keyboardPlace = PhoneKeyboardPlace.hidden
    var showsSystemBars = false
    var startsAfresh = false

    // MARK: Expert

    var showsNumbers = false
    /// More options for scrcpy's server, as "key=value".
    var extra = ""

    nonisolated struct Encoder: Codable, Hashable, Identifiable, Sendable {
        var codec: VideoCodec
        var name: String

        var id: Self { self }
    }

    // MARK: - On the disk

    /// Adds what's missing from the usual values, so settings from another
    /// version still count.
    static func read(_ data: Data) -> MirrorTuning {
        let usual = MirrorTuning()
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let plain = try? JSONEncoder().encode(usual),
              var all = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { return usual }
        all.merge(saved) { $1 }
        let decoder = JSONDecoder()
        if let merged = try? JSONSerialization.data(withJSONObject: all), let tuning = try? decoder.decode(MirrorTuning.self, from: merged) { return tuning }
        // One value isn't understood any more: do without that one.
        for key in saved.keys.sorted() {
            var fewer = all
            fewer[key] = (try? JSONSerialization.jsonObject(with: plain) as? [String: Any])?[key]
            if let merged = try? JSONSerialization.data(withJSONObject: fewer), let tuning = try? decoder.decode(MirrorTuning.self, from: merged) { return tuning }
        }
        return usual
    }

    // MARK: - For the server

    /// A name isn't one that this kind of thing can have, so it's left out.
    var checkedCrop: String? {
        let parts = crop.split(separator: ":", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, let width = parts[0], let height = parts[1], let x = parts[2], let y = parts[3],
              width > 0, height > 0, x >= 0, y >= 0 else { return nil }
        return "\(width):\(height):\(x):\(y)"
    }

    /// Options that Domo needs to set itself, or that would leave it without
    /// an answer it can read.
    static let reserved: Set<String> = [
        "scid", "video", "audio", "control", "video_source", "new_display", "display_id", "flex_display", "tunnel_forward", "cleanup",
        "send_device_meta", "send_frame_meta", "send_dummy_byte", "send_stream_meta", "raw_stream", "clipboard_autosync", "log_level",
    ]

    /// The phone's sound comes from a server of its own.
    func extraArguments(forSound isSound: Bool) -> [String] { extraOptions.good.filter { $0.hasPrefix("audio_") == isSound } }

    /// The extra options in order, and the ones that can't be used.
    var extraOptions: (good: [String], bad: [String]) {
        var good: [String] = [], bad: [String] = []
        for word in extra.split(whereSeparator: \.isWhitespace).map(String.init) {
            // Also as scrcpy's own command line has them: --max-fps=30.
            var word = word
            if word.hasPrefix("--") {
                let parts = word.dropFirst(2).split(separator: "=", maxSplits: 1).map(String.init)
                word = (parts.first ?? "").replacingOccurrences(of: "-", with: "_") + "=" + (parts.count > 1 ? parts[1] : "true")
            }
            let key = String(word.prefix { $0 != "=" })
            let isKey = !key.isEmpty && key.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_") }
            if isKey, word.contains("="), !Self.reserved.contains(key), !key.hasPrefix("list_") { good.append(word) } else { bad.append(word) }
        }
        return (good, bad)
    }
}

/// Which way up the picture is sent.
nonisolated enum CaptureOrientation: String, Codable, CaseIterable, Identifiable, Sendable {
    case asIs = "0", right = "90", upsideDown = "180", left = "270"
    case mirrored = "flip0", mirroredRight = "flip90", mirroredUpsideDown = "flip180", mirroredLeft = "flip270"

    var id: Self { self }

    var title: String {
        switch self {
        case .asIs: "As the phone has it"
        case .right: "Turned right"
        case .upsideDown: "Upside down"
        case .left: "Turned left"
        case .mirrored: "Mirrored"
        case .mirroredRight: "Mirrored, turned right"
        case .mirroredUpsideDown: "Mirrored, upside down"
        case .mirroredLeft: "Mirrored, turned left"
        }
    }

    /// For the server; nil when there's nothing to ask for.
    func option(isLocked: Bool) -> String? {
        isLocked ? "@" + (self == .asIs ? "" : rawValue) : self == .asIs ? nil : rawValue
    }
}

nonisolated enum SoundSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case playback, output
    case mic
    case plainMic = "mic-unprocessed", videoMic = "mic-camcorder", speechMic = "mic-voice-recognition", callMic = "mic-voice-communication"
    case liveMic = "voice-performance"
    case call = "voice-call", callOut = "voice-call-uplink", callIn = "voice-call-downlink"

    var id: Self { self }

    var title: String {
        switch self {
        case .playback: "What apps play"
        case .output: "Everything it plays"
        case .mic: "Its microphone"
        case .plainMic: "Microphone, unprocessed"
        case .videoMic: "Microphone, as for videos"
        case .speechMic: "Microphone, as for dictation"
        case .callMic: "Microphone, as for calls"
        case .liveMic: "Microphone, as for live music"
        case .call: "Calls, both sides"
        case .callOut: "Calls, this side"
        case .callIn: "Calls, the other side"
        }
    }

    /// Only this one can go on playing on the phone as well.
    var canDouble: Bool { self == .playback }
}

/// What typing on the Mac is for the phone.
nonisolated enum KeyboardMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Text, however the Mac's keyboard layout and input methods make it.
    case text
    /// Each key as it goes down and up.
    case keys
    /// Android sees a keyboard that is plugged in.
    case hardware

    var id: Self { self }

    var title: String {
        switch self {
        case .text: "Text"
        case .keys: "Single keys"
        case .hardware: "A keyboard of its own"
        }
    }
}

nonisolated enum ClickAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case back, home, recents, notifications, click, nothing

    var id: Self { self }

    var title: String {
        switch self {
        case .back: "Back"
        case .home: "Home"
        case .recents: "Recent apps"
        case .notifications: "Notifications"
        case .click: "The same click there"
        case .nothing: "Nothing"
        }
    }
}

/// Where the phone's own keyboard goes while an app is in a window.
nonisolated enum PhoneKeyboardPlace: String, Codable, CaseIterable, Identifiable, Sendable {
    case hidden = "hide", window = "local", phone = "fallback"

    var id: Self { self }

    var title: String {
        switch self {
        case .hidden: "Hidden"
        case .window: "In the window"
        case .phone: "On the phone"
        }
    }
}
