//
//  TuningTests.swift
//  DomoTests
//
//  What Settings › Screen makes of scrcpy, and typing on a keyboard that the
//  phone takes for its own.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Domo

struct TuningTests {
    @Test func nothingChosenChangesNothing() {
        let usual = ScrcpyOptions.Video(codec: .h265, maxSize: 1280, maxFPS: 30, bitRate: 2_500_000)
        #expect(MirrorTuning().video(usual, isApp: false) == usual)
        var options = ScrcpyOptions()
        MirrorTuning().apply(to: &options, isApp: false)
        #expect(options.wakesPhone && options.staysActive && options.screenTimeout == nil && options.extra.isEmpty)
        #expect(MirrorTuning().sound(isSlow: true, alsoOnPhone: false) == .init(codec: .aac))
        #expect(MirrorTuning().sound(isSlow: false, alsoOnPhone: true) == .init(codec: .raw, alsoOnPhone: true))
    }

    private func chosen() -> MirrorTuning {
        var tuning = MirrorTuning()
        tuning.codec = .h265
        tuning.bitRate = 3.5
        tuning.frameRate = 24
        tuning.longestSide = 1000
        tuning.encoderOptions = "i-frame-interval=2, profile = 1"
        tuning.alignment = 16
        tuning.ignoresEncoderLimits = true
        tuning.insistsOnSize = true
        tuning.orientation = .left
        tuning.locksOrientation = true
        tuning.crop = "1080:1200:0:600"
        tuning.angle = -5
        tuning.wakesPhone = false
        tuning.keepsAwake = false
        tuning.screenTimeout = 45
        tuning.showsTouches = true
        tuning.turnsOffAfterwards = true
        tuning.keyboardPlace = .phone
        tuning.showsSystemBars = true
        tuning.extra = "--max-fps=12 vd_destroy_content=true"
        return tuning
    }

    @Test func everyChoiceReachesTheServer() {
        let tuning = chosen()
        var options = ScrcpyOptions()
        options.video = tuning.video(.init(), isApp: false)
        tuning.apply(to: &options, isApp: false)
        let arguments = options.arguments
        for wanted in ["video_codec=h265", "video_bit_rate=3500000", "max_fps=24", "max_size=1000", "video_codec_options=i-frame-interval=2,profile=1",
                       "min_size_alignment=16", "ignore_video_encoder_constraints=true", "downsize_on_error=false", "capture_orientation=@270",
                       "crop=1080:1200:0:600", "angle=-5.0", "power_on=false", "keep_active=false", "screen_off_timeout=45000", "show_touches=true",
                       "power_off_on_close=true"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        // Whatever was typed by hand has the last word.
        #expect(arguments.suffix(2) == ["max_fps=12", "vd_destroy_content=true"])
    }

    /// An app has a display of its own, where some of it means nothing.
    @Test func anAppTakesWhatAppliesToIt() {
        let tuning = chosen()
        var options = ScrcpyOptions()
        options.display = .window(width: 800, height: 1560, dpi: 272)
        options.video = tuning.video(.init(), isApp: true)
        tuning.apply(to: &options, isApp: true)
        let arguments = options.arguments
        for wanted in ["video_codec=h265", "min_size_alignment=16", "display_ime_policy=fallback", "vd_system_decorations=true"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        for unwanted in ["crop", "capture_orientation", "angle", "max_size", "show_touches", "screen_off_timeout", "power_off_on_close"] {
            #expect(!arguments.contains { $0.hasPrefix(unwanted + "=") }, "\(unwanted) is there")
        }
    }

    @Test func soundOptions() {
        var tuning = MirrorTuning()
        tuning.soundCodec = .opus
        tuning.soundSource = .output
        tuning.soundBitRate = 192
        tuning.soundEncoder = " c2.android.opus.encoder"
        tuning.extra = "audio_codec_options=a=1 max_fps=9"
        var options = ScrcpyOptions()
        options.video = nil
        options.sound = tuning.sound(isSlow: false, alsoOnPhone: true)
        options.extra = tuning.extraArguments(forSound: true)
        let arguments = options.arguments
        for wanted in ["audio_codec=opus", "audio_source=output", "audio_bit_rate=192000", "audio_encoder=c2.android.opus.encoder", "audio_codec_options=a=1"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        // Everything the phone plays can't be heard there too.
        #expect(!arguments.contains("audio_dup=true") && !arguments.contains("max_fps=9"))
        #expect(PhoneSound.Wish(tuning, isSlow: true, alsoOnPhone: false).delay == 0.16)
        tuning.soundDelay = 5000
        #expect(PhoneSound.Wish(tuning, isSlow: true, alsoOnPhone: false).delay == 0.6)
    }

    @Test func optionsTypedByHand() {
        var tuning = MirrorTuning()
        tuning.extra = "max_fps=90 --stay-awake  --video-codec-options=a=1\nscid=12 list_apps=true nonsense audio_bit_rate=64000 Max=2 new_display=1x1"
        #expect(tuning.extraOptions.good == ["max_fps=90", "stay_awake=true", "video_codec_options=a=1", "audio_bit_rate=64000"])
        #expect(tuning.extraOptions.bad == ["scid=12", "list_apps=true", "nonsense", "Max=2", "new_display=1x1"])
        #expect(tuning.extraArguments(forSound: true) == ["audio_bit_rate=64000"])
        #expect(tuning.extraArguments(forSound: false) == ["max_fps=90", "stay_awake=true", "video_codec_options=a=1"])
    }

    /// The phone's shell reads the command, and mustn't run what's in it.
    @Test func optionsAreQuoted() {
        #expect(ScrcpyServer.command(["video_encoder=$(reboot)"], id: "1").hasSuffix("'video_encoder=$(reboot)'"))
        #expect(ScrcpyServer.command(["crop=1:2:3:4", "capture_orientation=@90"], id: "1").hasSuffix("crop=1:2:3:4 capture_orientation=@90"))
    }

    @Test(arguments: [("1080:1200:0:600", "1080:1200:0:600"), (" 10 : 20:0: 1", "10:20:0:1"), ("1080:1200", nil), ("0:10:0:0", nil),
                      ("10:10:-1:0", nil), ("a:b:c:d", nil), ("", nil)] as [(String, String?)])
    func partOfTheScreen(typed: String, meant: String?) {
        var tuning = MirrorTuning()
        tuning.crop = typed
        #expect(tuning.checkedCrop == meant)
    }

    @Test func orientations() {
        #expect(CaptureOrientation.asIs.option(isLocked: false) == nil && CaptureOrientation.asIs.option(isLocked: true) == "@")
        #expect(CaptureOrientation.mirroredLeft.option(isLocked: false) == "flip270" && CaptureOrientation.right.option(isLocked: true) == "@90")
    }

    @Test func aSavedTuningComesBack() throws {
        let tuning = chosen()
        #expect(MirrorTuning.read(try JSONEncoder().encode(tuning)) == tuning)
        var few = MirrorTuning()
        few.bitRate = 5
        few.scrollSpeed = 2
        // From a version with fewer settings, and from one with other choices.
        #expect(MirrorTuning.read(Data(#"{"bitRate":5,"scrollSpeed":2}"#.utf8)) == few)
        #expect(MirrorTuning.read(Data(#"{"bitRate":5,"scrollSpeed":2,"keyboard":"telepathy"}"#.utf8)) == few)
        #expect(MirrorTuning.read(Data("?".utf8)) == MirrorTuning())
    }

    @Test func encoders() {
        let found = PhoneEncoders.parse(FakePhone.encoderList)
        #expect(found.video.map(\.name) == ["c2.qti.avc.encoder", "c2.android.avc.encoder", "c2.qti.hevc.encoder"])
        #expect(found.video.map(\.codec) == ["h264", "h264", "h265"] && found.video.map(\.isSoftware) == [false, true, false])
        #expect(found.sound.map(\.name) == ["c2.android.opus.encoder", "c2.android.aac.encoder"])
    }

    @Test func numbersOverThePicture() {
        let numbers = MirrorRun.Numbers(codec: .h265, width: 1080, height: 2400, rate: 59.7, megabits: 7.94, decoding: 3.21)
        #expect(numbers.lines(latency: 0.0123) == ["1080 × 2400  H.265", "60 fps  7.9 Mbit/s", "3.2 ms to decode  12 ms away"])
        #expect(numbers.lines(latency: nil).last == "3.2 ms to decode")
    }

    /// A Mac that got hot has to cool down properly before pictures get
    /// heavier again.
    @Test func savingEnergy() {
        #expect(MacPower.steps(from: 0, savesEnergy: true, heat: .nominal) == 1)
        #expect(MacPower.steps(from: 0, savesEnergy: false, heat: .serious) == 1)
        #expect(MacPower.steps(from: 1, savesEnergy: false, heat: .fair) == 1)
        #expect(MacPower.steps(from: 0, savesEnergy: false, heat: .fair) == 0)
        #expect(MacPower.steps(from: 1, savesEnergy: false, heat: .nominal) == 0)
    }
}

@MainActor
struct SavedSettingsTests {
    private func withDefaults(_ work: (UserDefaults) throws -> Void) throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try work(defaults)
    }

    /// From when there was only one thing to choose about it.
    @Test func theOldSwitchForThePhonesKeyboard() throws {
        try withDefaults { defaults in
            defaults.set(true, forKey: "mirror_phone_keyboard")
            #expect(MirrorSettings(defaults: defaults).tuning.keyboardPlace == .window)
            #expect(defaults.object(forKey: "mirror_phone_keyboard") == nil)
            let settings = MirrorSettings(defaults: defaults)
            #expect(settings.tuning.keyboardPlace == .window)
            settings.tuning.keyboardPlace = .hidden
            #expect(MirrorSettings(defaults: defaults).tuning == MirrorTuning())
        }
    }

    @Test func choicesAreKept() throws {
        try withDefaults { defaults in
            let settings = MirrorSettings(defaults: defaults)
            #expect(settings.rest == .ten && settings.displayWatch == .playing && settings.hasDockIcons && !settings.keepsPlaces)
            settings.rest = .never
            settings.displayWatch = .always
            settings.hasDockIcons = false
            settings.keepsPlaces = true
            settings.tuning.crop = "1:2:3:4"
            let again = MirrorSettings(defaults: defaults)
            #expect(again.rest == .never && again.displayWatch == .always && !again.hasDockIcons && again.keepsPlaces)
            #expect(again.tuning.crop == "1:2:3:4")
        }
    }

    @Test func automaticPicturesFollowTheConnection() throws {
        try withDefaults { defaults in
            let settings = MirrorSettings(defaults: defaults)
            #expect(settings.options(isApp: false, over: .usb).video?.bitRate == 20_000_000)
            #expect(settings.options(isApp: false, over: .tailscale).video?.codec == .h265)
            settings.tuning.bitRate = 3
            #expect(settings.options(isApp: false, over: .usb).video?.bitRate == 3_000_000)
            #expect(settings.options(isApp: true, over: .local).video?.maxSize == 0)
        }
    }
}

struct PhoneKeyboardTests {
    @Test func keysOfTheMac() {
        #expect(KeyUsage.keys[0] == 0x04 && KeyUsage.android(0x04) == AndroidKey(29))    // A
        #expect(KeyUsage.keys[29] == 0x27 && KeyUsage.android(0x27) == AndroidKey(7))    // 0
        #expect(KeyUsage.keys[126] == 0x52 && KeyUsage.android(0x52) == .up)
        #expect(Set(KeyUsage.keys.values).count == KeyUsage.keys.count)
        #expect(KeyUsage.keys.values.allSatisfy { KeyUsage.android($0) != nil })
    }

    @Test func modifiers() {
        let rightShift = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | 0x4)
        #expect(KeyUsage.modifiers(.shift) == 0x02 && KeyUsage.modifiers(rightShift) == 0x20)
        #expect(KeyUsage.modifiers([.control, .option]) == 0x05)
        // ⌘ is the Mac's.
        #expect(KeyUsage.modifiers(.command) == 0)
        #expect(KeyUsage.meta(0x21) == [.control, .shift] && KeyUsage.meta(0) == [])
    }

    @Test func keysThatAreDown() {
        var report = KeyboardReport()
        report.modifiers = 0x02
        report.set(0x04, isDown: true)
        report.set(0x05, isDown: true)
        #expect(hex(report.data) == "0200" + "040500000000")
        report.set(0x04, isDown: false)
        #expect(hex(report.data) == "0200" + "050000000000")
        for usage in UInt8(0x06)...0x0C { report.set(usage, isDown: true) }
        #expect(hex(report.data) == "0200" + "010101010101")   // too many
    }

    @Test func messages() {
        #expect(hex(ControlMessage.plugIn(42, name: "ABC", description: Data([1, 2, 3])).data)
            == "0c" + "002a" + "0000" + "0000" + "03" + "414243" + "0003" + "010203")
        #expect(hex(ControlMessage.report(Data([1, 2, 3, 4, 5]), from: 42).data) == "0d" + "002a" + "0005" + "0102030405")
        #expect(hex(ControlMessage.unplug(42).data) == "0e" + "002a")
        #expect(KeyboardReport.description.count == 63 && KeyboardReport().data.count == 8)
    }
}

@MainActor
struct HoverLabelTests {
    private let room = CGRect(x: 0, y: 0, width: 1440, height: 860)
    private let size = CGSize(width: 80, height: 20)

    @Test func goesNextToItsButton() {
        let button = CGRect(x: 700, y: 400, width: 24, height: 24)
        #expect(HoverLabelPanel.place(for: size, at: .bottom, of: button, in: room) == CGRect(x: 672, y: 375, width: 80, height: 20))
        #expect(HoverLabelPanel.place(for: size, at: .top, of: button, in: room) == CGRect(x: 672, y: 429, width: 80, height: 20))
        #expect(HoverLabelPanel.place(for: size, at: .leading, of: button, in: room) == CGRect(x: 615, y: 402, width: 80, height: 20))
        #expect(HoverLabelPanel.place(for: size, at: .trailing, of: button, in: room) == CGRect(x: 729, y: 402, width: 80, height: 20))
    }

    @Test func turnsAroundAtTheEdgeOfTheScreen() {
        let right = CGRect(x: 1410, y: 400, width: 24, height: 24), corner = CGRect(x: 4, y: 10, width: 24, height: 24)
        #expect(HoverLabelPanel.place(for: size, at: .trailing, of: right, in: room).maxX == 1405)
        let above = HoverLabelPanel.place(for: size, at: .bottom, of: corner, in: room)
        #expect(above.minY == 39 && above.minX == 2)
    }

    @Test func keysAreSetApart() {
        let back = HoverLabelPanel.parts(of: "Back (⌘[)"), rotate = HoverLabelPanel.parts(of: "Rotate"), size = HoverLabelPanel.parts(of: "Send Files (up to 2)")
        #expect(back.name == "Back" && back.keys == "⌘[")
        #expect(rotate.name == "Rotate" && rotate.keys == nil && size.keys == nil)
    }
}
