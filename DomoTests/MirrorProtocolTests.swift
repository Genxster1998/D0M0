//
//  MirrorProtocolTests.swift
//  DomoTests
//
//  The bytes that go to adb and to scrcpy's server, and what comes back.
//

import CryptoKit
import Foundation
import Testing
@testable import Domo

func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

/// Bytes that were "received" already.
final class ReceivedBytes: ByteSource {
    private var data: Data
    init(_ data: Data) { self.data = data }

    func read(_ count: Int) throws -> Data {
        guard data.count >= count else { throw SocketFailure.closed }
        defer { data = Data(data.dropFirst(count)) }
        return Data(data.prefix(count))
    }
}

/// The expected bytes are those of scrcpy's own test_control_msg_serialize.c.
struct ControlMessageTests {
    private let point = PicturePoint(x: 100, y: 200, width: 1080, height: 1920)

    @Test func key() {
        #expect(hex(ControlMessage.key(.enter, .up, repeats: 5, meta: .shift).data) == "00" + "01" + "00000042" + "00000005" + "00000041")
    }

    @Test func text() {
        let messages = ControlMessage.text("hello, world!")
        #expect(messages.count == 1)
        #expect(hex(messages[0].data) == "01" + "0000000d" + hex(Data("hello, world!".utf8)))
    }

    @Test func longTextIsSplitBetweenCharacters() {
        let text = String(repeating: "aé", count: 150)   // 450 bytes
        let pieces = ControlMessage.pieces(of: text, limit: 300)
        #expect(pieces.count == 2)
        #expect(pieces.joined() == text)
        #expect(pieces.allSatisfy { $0.utf8.count <= 300 })
    }

    @Test func touch() {
        #expect(hex(ControlMessage.touch(.down, finger: 0x1234_5678_8765_4321, at: point).data)
            == "02" + "00" + "1234567887654321" + "00000064" + "000000c8" + "0438" + "0780" + "ffff" + "00000000" + "00000000")
        let up = hex(ControlMessage.touch(.up, at: point).data)
        #expect(up.hasPrefix("02" + "01" + "fffffffffffffffe"))
        #expect(up.hasSuffix("0438" + "0780" + "0000" + "00000000" + "00000000"))
    }

    @Test func scroll() {
        let point = PicturePoint(x: 260, y: 1026, width: 1080, height: 1920)
        #expect(hex(ControlMessage.scroll(at: point, horizontal: 16, vertical: -16).data)
            == "03" + "00000104" + "00000402" + "0438" + "0780" + "7fff" + "8000" + "00000000")
        #expect(ControlMessage.fixedPoint(0) == 0)
        #expect(ControlMessage.fixedPoint(1) == 2048)
        #expect(ControlMessage.fixedPoint(99) == .max)
    }

    @Test func thePhone() {
        #expect(hex(ControlMessage.backOrScreenOn(.up).data) == "0401")
        #expect(hex(ControlMessage.expandNotifications.data) == "05")
        #expect(hex(ControlMessage.expandSettings.data) == "06")
        #expect(hex(ControlMessage.collapsePanels.data) == "07")
        #expect(hex(ControlMessage.setScreenPower(false).data) == "0a00")
        #expect(hex(ControlMessage.rotate.data) == "0b")
        #expect(hex(ControlMessage.resetVideo.data) == "11")
        #expect(hex(ControlMessage.startApp("org.mozilla.firefox").data) == "10" + "13" + hex(Data("org.mozilla.firefox".utf8)))
        #expect(hex(ControlMessage.resizeDisplay(width: 1920, height: 1080).data) == "15" + "0780" + "0438")
    }

    @Test func aMouseWithItsButtons() {
        #expect(hex(ControlMessage.mouse(.down, .right, at: point).data)
            == "02" + "00" + "ffffffffffffffff" + "00000064" + "000000c8" + "0438" + "0780" + "ffff" + "00000002" + "00000002")
        #expect(hex(ControlMessage.mouse(.up, .right, at: point).data).hasSuffix("0438" + "0780" + "0000" + "00000002" + "00000000"))
        let hover = hex(ControlMessage.mouse(.hover, at: point).data)
        #expect(hover.hasPrefix("02" + "07") && hover.hasSuffix("0780" + "0000" + "00000000" + "00000000"))
    }

    @Test func theCamera() {
        #expect(hex(ControlMessage.setTorch(true).data) == "1201" && hex(ControlMessage.zoomCameraIn.data) == "13" && hex(ControlMessage.zoomCameraOut.data) == "14")
        #expect(hex(ControlMessage.startApp("a.b", afresh: true).data) == "10" + "04" + hex(Data("+a.b".utf8)))
    }

    @Test func clipboard() {
        #expect(hex(ControlMessage.getClipboard(.copy).data) == "0801")
        #expect(hex(ControlMessage.setClipboard("hello", paste: true).data) == "09" + "0000000000000000" + "01" + "00000005" + hex(Data("hello".utf8)))
    }

    /// On a slow link only a finger's newest place is worth sending.
    @Test func waitingMovesAreReplaced() {
        func move(_ x: Int32, _ finger: Int64 = ControlMessage.firstFinger) -> ControlMessage {
            .touch(.move, finger: finger, at: PicturePoint(x: x, y: 0, width: 100, height: 100))
        }
        let down = ControlMessage.touch(.down, at: point), up = ControlMessage.touch(.up, at: point)
        let other = ControlMessage.secondFinger
        var queue: [ControlMessage] = []
        for message in [down, move(1), move(2), move(3, other), move(4), up, move(5)] { ControlChannel.add(message, to: &queue) }
        #expect(queue == [down, move(4), move(3, other), up, move(5)])
    }
}

struct ScrcpyStreamTests {
    @Test func sizes() throws {
        let source = ReceivedBytes(Data([0x80, 0, 0, 1, 0, 0, 0x04, 0xB0, 0, 0, 0x03, 0xE8, 0x80, 0, 0, 0, 0, 0, 0x02, 0xD0, 0, 0, 0x05, 0x00]))
        #expect(try ScrcpyStream.next(from: source) == .size(width: 1200, height: 1000, requested: true))
        #expect(try ScrcpyStream.next(from: source) == .size(width: 720, height: 1280, requested: false))
        #expect(throws: SocketFailure.closed) { try ScrcpyStream.next(from: source) }
    }

    @Test func packets() throws {
        var data = Data()
        data.appendBigEndian(UInt64(1) << 62)
        data.appendBigEndian(UInt32(3))
        data.append(contentsOf: [1, 2, 3])
        data.appendBigEndian(UInt64(1) << 61 | 123_456)
        data.appendBigEndian(UInt32(2))
        data.append(contentsOf: [4, 5])
        data.appendBigEndian(UInt64(140_000))
        data.appendBigEndian(UInt32(1))
        data.append(6)
        let source = ReceivedBytes(data)
        #expect(try ScrcpyStream.next(from: source) == .packet(MediaPacket(data: Data([1, 2, 3]), time: 0, isConfig: true, isKeyFrame: false)))
        #expect(try ScrcpyStream.next(from: source) == .packet(MediaPacket(data: Data([4, 5]), time: 123_456, isConfig: false, isKeyFrame: true)))
        #expect(try ScrcpyStream.next(from: source) == .packet(MediaPacket(data: Data([6]), time: 140_000, isConfig: false, isKeyFrame: false)))
    }

    @Test func nonsenseIsRefused() {
        var data = Data(count: 8)
        data.appendBigEndian(UInt32.max)
        #expect(throws: SocketFailure.self) { try ScrcpyStream.next(from: ReceivedBytes(data)) }
    }

    @Test func replies() throws {
        var data = Data([0])
        data.appendBigEndian(UInt32(3))
        data.append(contentsOf: "abc".utf8)
        data.append(1)
        data.append(Data(count: 8))
        data.append(contentsOf: [2, 0, 7, 0, 2, 9, 9])
        data.append(contentsOf: [0, 0, 0, 0, 0])
        let source = ReceivedBytes(data)
        #expect(try ScrcpyStream.nextReply(from: source) == .clipboard("abc"))
        #expect(try ScrcpyStream.nextReply(from: source) == .other)
        #expect(try ScrcpyStream.nextReply(from: source) == .other)
        #expect(try ScrcpyStream.nextReply(from: source) == .clipboard(""))
    }

    @Test func codecs() {
        #expect(VideoCodec(streamId: Data("h264".utf8).bigEndian(UInt32.self)) == .h264)
        #expect(VideoCodec(streamId: Data("h265".utf8).bigEndian(UInt32.self)) == .h265)
        #expect(VideoCodec(streamId: 0) == nil)
        #expect(AudioCodec(streamId: Data([0, 0x72, 0x61, 0x77]).bigEndian(UInt32.self)) == .raw)
        #expect(AudioCodec(streamId: Data([0, 0x61, 0x61, 0x63]).bigEndian(UInt32.self)) == .aac)
        #expect(AudioCodec(streamId: Data("opus".utf8).bigEndian(UInt32.self)) == .opus)
        // The phone can't capture sound.
        #expect(AudioCodec(streamId: 0) == nil)
        #expect(AudioCodec(streamId: 1) == nil)
    }
}

struct ScrcpyServerTests {
    /// The server refuses to run for another version, and the phone's copy is
    /// checked against this sum before each start.
    @Test func bundledHelperIsTheRightOne() throws {
        let file = try #require(ScrcpyServer.bundledFile)
        let sum = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        #expect(sum == ScrcpyServer.checksum)
    }

    @Test func optionsForTheScreen() {
        var options = ScrcpyOptions()
        options.video = .init(codec: .h265, maxSize: 1280, maxFPS: 30, bitRate: 2_000_000)
        options.wakesPhone = true
        let arguments = options.arguments
        for wanted in ["video_codec=h265", "max_size=1280", "max_fps=30", "video_bit_rate=2000000", "display_id=0", "power_on=true", "audio=false",
                       "clipboard_autosync=false", "tunnel_forward=true"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        #expect(!arguments.contains { $0.hasPrefix("new_display") })
    }

    @Test func optionsForAnApp() {
        var options = ScrcpyOptions()
        options.display = .window(width: 800, height: 1560, dpi: 272)
        let arguments = options.arguments
        for wanted in ["new_display=800x1560/272", "flex_display=true", "vd_destroy_content=false", "display_ime_policy=hide"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        // `power_on` would wake the phone's own screen for nothing.
        #expect(!arguments.contains { $0.hasPrefix("power_on") || $0.hasPrefix("display_id") || $0.hasPrefix("max_size") })
    }

    @Test func optionsForSound() {
        var options = ScrcpyOptions()
        options.video = nil
        options.staysActive = false
        options.sound = .init(codec: .aac, alsoOnPhone: true)
        let arguments = options.arguments
        for wanted in ["video=false", "audio_codec=aac", "audio_source=playback", "audio_dup=true", "power_on=false", "keep_active=false"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
    }

    @Test func optionsForTheCamera() {
        var options = ScrcpyOptions()
        options.display = .camera(.init(isLit: true))
        let arguments = options.arguments
        for wanted in ["video_source=camera", "camera_facing=back", "camera_ar=4:3", "camera_torch=true"] {
            #expect(arguments.contains(wanted), "\(wanted) is missing")
        }
        #expect(!arguments.contains { $0.hasPrefix("display_id") || $0.hasPrefix("new_display") || $0.hasPrefix("power_on") })
    }

    /// What only keeps the phone awake leaves its screen dark at the end, and
    /// can run from the one file, as nothing deletes it.
    @Test func commandForAHelper() {
        var options = ScrcpyOptions()
        #expect(!options.arguments.contains("cleanup=false"))
        var command = ScrcpyServer.command(for: options, id: "0000abcd")
        #expect(command.contains("cp \(ScrcpyServer.jar) /data/local/tmp/domo-0000abcd.jar"))
        #expect(command.contains("scid=0000abcd"))
        #expect(!command.contains("KEYCODE_POWER"))

        options.video = nil
        options.wakesPhone = true
        options.cleansUp = false
        command = ScrcpyServer.command(for: options, id: "0000abcd")
        #expect(command.contains("CLASSPATH=\(ScrcpyServer.jar);"))
        #expect(command.contains("cleanup=false"))
        #expect(command.contains("KEYCODE_POWER"))
        #expect(command.contains("read -r -t \(ScrcpyServer.patience)"))
    }

    /// As LogUtils.buildAppListMessage prints it.
    @Test func appNames() {
        let names = ScrcpyServer.parseAppNames("""
        [server] INFO: List of apps:
         * Clock                          com.android.deskclock
         - Two  Spaces                    com.example.spaces
         - An app with quite a long name indeed
                                          com.example.long
         - Notes                          com.example.notes
        """)
        #expect(names == ["com.android.deskclock": "Clock", "com.example.spaces": "Two  Spaces",
                          "com.example.long": "An app with quite a long name indeed", "com.example.notes": "Notes"])
    }

    @Test func serverLog() throws {
        let log = ServerLog()
        log.take("[server] INFO: New display: 800x1560/272 (id=17)")
        #expect(log.displayId == 17)
        #expect(log.complaint == nil)
        log.take("[server] ERROR: Could not create the encoder")
        log.take("[server] ERROR: Exception on thread")
        #expect(log.complaint == "Could not create the encoder")
        try log.throwIfEnded()
    }

    @Test func theLogKeepsPrivateThingsOut() {
        #expect(ServerLog.forLog("[server] WARN: Could not inject char u+0041")?.contains("0041") == false)
        #expect(ServerLog.forLog("[server] INFO: Starting app \"Notes\" [com.example.notes] on display 3...")?.contains("otes") == false)
        #expect(ServerLog.forLog("[server] INFO: Device: a phone") == "[server] INFO: Device: a phone")
        let error = CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/private/letter.pdf"])
        #expect(!quietly(error).contains("letter"))
    }
}

struct ADBClientTests {
    @Test func requests() {
        #expect(String(decoding: ADBClient.frame("host:version"), as: UTF8.self) == "000chost:version")
        #expect(ADBClient.quote("it's $HOME") == #"'it'\''s $HOME'"#)
    }

    @Test func deviceList() {
        let devices = ADBDevice.parse("""
        A1B2C3D4E5F            device usb:1-1 product:x model:Pixel_9_Pro device:x transport_id:1
        192.168.1.20:5555      device product:x model:Pixel_9_Pro device:x transport_id:2
        adb-A1B2C3D4E5F-AbCdEf._adb-tls-connect._tcp device product:x model:Pixel_9_Pro transport_id:3
        0a388e93               unauthorized usb:1-2 transport_id:4
        100.100.1.2:5555       offline transport_id:5
        F6E5D4C3B2A device
        emulator-5554 device product:sdk

        """)
        #expect(devices.map(\.serial) == ["A1B2C3D4E5F", "192.168.1.20:5555", "adb-A1B2C3D4E5F-AbCdEf._adb-tls-connect._tcp", "0a388e93",
                                         "100.100.1.2:5555", "F6E5D4C3B2A", "emulator-5554"])
        #expect(devices.map(\.isUSB) == [true, false, false, true, false, true, false])
        #expect(devices.map(\.state) == [.ready, .ready, .ready, .unauthorized, .offline, .ready, .ready])
        #expect(devices.map(\.host) == [nil, "192.168.1.20", nil, nil, "100.100.1.2", nil, nil])
        #expect(devices[0].model == "Pixel 9 Pro")
        #expect(ADBDevice.parse("").isEmpty)
    }

    @Test func numbers() {
        var data = Data()
        data.appendBigEndian(UInt16(0x1234))
        data.appendBigEndian(Int32(-2))
        #expect(hex(data) == "1234fffffffe")
        // A slice doesn't start at zero.
        #expect(data.dropFirst(2).bigEndian(UInt32.self) == 0xFFFF_FFFE)
        #expect(data.bigEndian(UInt16.self) == 0x1234)
    }
}
