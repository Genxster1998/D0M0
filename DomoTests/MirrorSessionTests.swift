//
//  MirrorSessionTests.swift
//  DomoTests
//
//  Whole mirror sessions against a pretend phone: starting, resizing, and what
//  happens when the connection goes away.
//

import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import Domo

/// Looks again and again until it's so, or time is up.
@MainActor
func eventually(within seconds: Double = 15, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        if Date() > deadline { return false }
        try? await Task.sleep(for: .milliseconds(15))
    }
    return true
}

/// A phone, and the parts of the app that talk to it, with settings of their own.
@MainActor
final class Bench {
    let phone = FakePhone()
    let center: PhoneLinkCenter
    let settings: MirrorSettings
    private let name = "domo-tests-\(UUID().uuidString)"
    let defaults: UserDefaults
    static let app = PhoneApp(package: "com.example.notes", activity: "com.example.notes.Main", name: "Notes")

    init(adbKey: ADBKey = ADBKey(), allowsPlain: Bool = true, shizukuFirst: Double? = nil, cables: ADBCables = ADBCables()) throws {
        defaults = try #require(UserDefaults(suiteName: name))
        center = PhoneLinkCenter(client: phone.client, defaults: defaults, adbKey: adbKey, allowsPlain: allowsPlain, shizukuFirst: shizukuFirst, cables: cables)
        settings = MirrorSettings(defaults: defaults)
    }

    func link() async throws -> PhoneLink {
        center.start()
        try #require(await eventually { center.phones.first?.isOnline == true }, "the phone didn't show up")
        return try #require(center.phones.first)
    }

    func session(_ content: MirrorSession.Content, on link: PhoneLink) -> MirrorSession {
        let session = MirrorSession(link: link, content: content, client: phone.client, settings: settings)
        session.fit(CGSize(width: 200, height: 400))
        return session
    }

    func close() {
        center.stop()
        phone.shutDown()
        defaults.removePersistentDomain(forName: name)
    }
}

/// Each step waits for the one before it, so a test ends at the first that fails.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct MirrorSessionTests {
    private let usb = "A1B2C3D4E5F", wifi = "192.168.1.20:5555", tailscale = "100.90.1.2:5555"

    @Test func onePhoneOverSeveralConnections() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(tailscale)
        bench.phone.plugIn(wifi)
        bench.phone.plugIn("other-phone", usb: true, state: "unauthorized")
        let link = try await bench.link()
        try #require(await eventually { link.routes.count == 2 })
        #expect(bench.center.phones.count == 1)
        #expect(bench.center.unauthorized.count == 1)
        #expect(link.name == "Test Phone")
        #expect(link.route?.kind == .tailscale)

        bench.phone.plugIn(usb, usb: true)
        try #require(await eventually { link.route?.kind == .usb })
        bench.phone.unplug(usb)
        try #require(await eventually { link.route?.kind == .tailscale })
        bench.phone.unplug(tailscale)
        try #require(await eventually { link.route?.kind == .local })
        // Its owner changes their mind.
        bench.center.allowsPlain = false
        #expect(!link.isOnline && link.plainRoutes.count == 1 && link.problem == PhoneLink.onlyPlain)
        await #expect(throws: ADBFailure.self) { try await link.run("true") }
        bench.center.allowsPlain = true
        #expect(link.route?.kind == .local && link.problem == nil)
        await #expect(throws: ADBFailure.self) { try await link.run("true", .secret) }
        bench.phone.unplug(wifi)
        try #require(await eventually { !link.isOnline })
    }

    @Test func recognizesTheKDEConnectDevice() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.center.update(companions: [Companion(id: "kde-1", name: "Tablet"), Companion(id: "kde-2", name: "Renamed", host: "192.168.1.20")])
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        #expect(link.known.deviceId == "kde-2")
        #expect(bench.center.link(for: "kde-2") === link)
        #expect(bench.center.unmatched.isEmpty)
    }

    /// For the phone's files, which don't keep the connection open.
    @Test func findsAPhoneThatIsAsleep() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.center.update(companions: [Companion(id: "kde-1", name: "Test Phone")])
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        var serial = await bench.center.serial(for: "kde-1")
        #expect(serial == usb)
        serial = await bench.center.serial(for: "unknown")
        #expect(serial == nil)
        bench.phone.unplug(usb)
        try #require(await eventually { !link.isOnline })
        // It answers nowhere: the addresses it had aren't on this network.
        link.known.hosts = [PhoneHost(ip: "127.0.0.1", port: 9, kind: .local)]
        serial = await bench.center.serial(for: "kde-1")
        #expect(serial == nil)
        // And now it does. A port that accepts connections stands for its adb.
        link.known.hosts = [PhoneHost(ip: "127.0.0.1", port: Int(bench.phone.port), kind: .local)]
        bench.phone.reachable = ["127.0.0.1:\(bench.phone.port)"]
        serial = await bench.center.serial(for: "kde-1")
        #expect(serial == "127.0.0.1:\(bench.phone.port)")
    }

    /// Root makes it last. Without it, adb's own way has to do.
    @Test(arguments: [true, false])
    func turnsOnWirelessDebugging(hasRoot: Bool) async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.hasRoot = hasRoot
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        let result = try await link.turnOnWireless()
        #expect(result == (hasRoot ? .forGood : .untilRestart))
        #expect(bench.phone.requests.contains { $0.contains("setprop persist.adb.tcp.port 5555") })
        #expect(bench.phone.requests.contains { $0.contains("ctl.restart adbd") } == hasRoot)
        #expect(bench.phone.requests.contains("tcpip:5555") == !hasRoot)
    }

    @Test func mirrorsTheScreen() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        let session = bench.session(.screen, on: link)
        var sizes: [Bool] = []
        session.onPictureSize = { sizes.append($0) }
        session.start()
        // The first start finds no helper on the phone, and puts it there.
        try #require(await eventually { session.isLive })
        #expect(bench.phone.requests.contains("sync:"))
        #expect(session.pictureSize == CGSize(width: 360, height: 800))
        #expect(session.route?.kind == .usb)
        #expect(sizes == [false])
        #expect(session.output.image()?.width == 360)

        session.send(.touch(.down, at: PicturePoint(x: 10, y: 20, width: 360, height: 800)))
        session.press(.volumeUp)
        session.type("hi\n")
        try #require(await eventually { bench.phone.messages(2).count == 1 && bench.phone.messages(1).count == 1 && bench.phone.messages(0).count == 4 })

        // It needs link's connection until it stops, and not after.
        #expect(link.isInUse)
        session.stop()
        try #require(await eventually { bench.phone.runningServers == 0 })
        #expect(!link.isInUse)
    }

    @Test func anAppFollowsItsWindow() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive })
        #expect(bench.phone.options(ofServer: 0)["new_display"] == "616x1232/420")
        #expect(session.pictureSize == CGSize(width: 616, height: 1232))
        try #require(await eventually { bench.phone.stacks.map(\.package) == ["com.example.notes"] })
        #expect(session.matchesWindow)

        // Dragged larger in steps: the phone gets the last one.
        for width in stride(from: 210, through: 300, by: 10) { session.fit(CGSize(width: width, height: 420)) }
        try #require(await eventually { session.pictureSize == CGSize(width: 928, height: 1296) })
        try #require(await eventually { !session.isAwaitingResize })
        #expect(session.matchesWindow)
        #expect(bench.phone.messages(21).count <= 2)

        session.setZoom(1)
        try #require(await eventually { session.pictureSize == CGSize(width: 784, height: 1104) && !session.isAwaitingResize })
        #expect(session.matchesWindow && !bench.phone.requests.contains { $0.contains("wm density 4") })

        // Closing the window closes the app, before its display goes away.
        session.finish()
        try #require(await eventually { bench.phone.runningServers == 0 })
        #expect(bench.phone.stacks.isEmpty)
        #expect(!link.isInUse)
    }

    /// The video starts over, as it was, right after the window got larger.
    @Test func aVideoThatStartsOverDoesNotUndoAResize() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.app(Bench.app), on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive })
        var followed = 0
        session.onPictureSize = { if !$0 { followed += 1 } }
        session.fit(CGSize(width: 300, height: 420))
        session.send(.resetVideo)
        try #require(await eventually { session.pictureSize == CGSize(width: 928, height: 1296) })
        #expect(bench.phone.messages(17).count == 1)
        #expect(followed == 0)
        #expect(session.matchesWindow)
        session.stop()
    }

    @Test func anAppCanStayOnThePhone() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.app(Bench.app), on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive && !bench.phone.stacks.isEmpty })
        session.staysOnPhone = true
        session.finish()
        try #require(await eventually { bench.phone.runningServers == 0 })
        try #require(await eventually { bench.phone.stacks.map(\.display) == [0] })
    }

    /// The cable is pulled out: the window goes on over Wi-Fi, with the app as
    /// it was.
    @Test func carriesOnOverAnotherConnection() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        bench.phone.plugIn(wifi)
        let link = try await bench.link()
        try #require(await eventually { link.routes.count == 2 })
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive && bench.phone.stacks.count == 1 })
        let stack = bench.phone.stacks.first?.id

        bench.phone.unplug(usb)
        try #require(await eventually { session.phase == .reconnecting })
        try #require(await eventually { session.isLive })
        #expect(session.route?.kind == .local)
        try #require(await eventually { bench.phone.stacks.first?.display ?? 0 > 0 })
        #expect(bench.phone.stacks.map(\.id) == [stack])
        session.stop()
    }

    /// Gone altogether, and back later.
    @Test func waitsForThePhone() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(wifi)
        let link = try await bench.link()
        let session = bench.session(.screen, on: link)
        session.start()
        try #require(await eventually { session.isLive })
        bench.phone.unplug(wifi)
        try #require(await eventually { session.phase == .reconnecting && link.isSearching })
        #expect(session.output.image() != nil)   // the last picture stays
        bench.phone.plugIn(wifi)
        try #require(await eventually { session.isLive && !link.isSearching })
        session.stop()
    }

    /// adb goes on listing a phone that left the Wi-Fi, sometimes for minutes.
    @Test func noticesASilentPhone() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(wifi)
        let link = try await bench.link()
        link.hold()
        try #require(await eventually { link.latency != nil })
        bench.phone.isSilent = true
        try #require(await eventually(within: 12) { !link.isOnline })
        // So that adb would connect anew.
        try #require(await eventually { bench.phone.requests.contains("host:disconnect:\(wifi)") })
        link.release()
        #expect(link.latency == nil)
    }

    /// Plugging in a cable while mirroring over Wi-Fi.
    @Test func theScreenMovesToABetterConnection() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(wifi)
        let link = try await bench.link()
        let session = bench.session(.screen, on: link)
        session.start()
        try #require(await eventually { session.isLive })
        #expect(session.route?.kind == .local)
        bench.phone.plugIn(usb, usb: true)
        try #require(await eventually { session.route?.kind == .usb && session.isLive && bench.phone.runningServers == 1 })
        session.stop()
    }

    /// A film goes on through a change of size and a lost connection, and ends
    /// with its window.
    @Test func recordsAnApp() async throws {
        let bench = try Bench(), folder = try temporaryFolder()
        defer {
            bench.close()
            try? FileManager.default.removeItem(at: folder)
        }
        bench.phone.plugIn(usb, usb: true)
        bench.phone.plugIn(wifi)
        let link = try await bench.link()
        try #require(await eventually { link.routes.count == 2 })
        let session = bench.session(.app(Bench.app), on: link)
        var results: [Recorder.Result] = []
        session.onRecorded = { results.append($0) }
        session.startRecording(with: nil) { folder.appendingPathComponent("early.mp4") }
        #expect(session.recordingSince == nil)   // there's nothing to see yet
        session.start()
        try #require(await eventually { session.isLive })

        let began = Date()
        session.startRecording(with: SoundListeners()) { MirrorSettings.newFile(for: "Notes", type: "mp4", in: folder) }
        #expect(session.recordingSince != nil && MirrorSession.unsavedFilms > 0)
        session.fit(CGSize(width: 260, height: 420))
        try #require(await eventually { session.pictureSize == CGSize(width: 800, height: 1296) })
        bench.phone.unplug(usb)
        try #require(await eventually { session.phase == .reconnecting })
        #expect(session.recordingSince != nil)
        try #require(await eventually { session.isLive })
        try await Task.sleep(for: .milliseconds(300))

        let took = Date().timeIntervalSince(began)
        session.finish()
        #expect(session.recordingSince == nil)
        await session.finished()
        try #require(results.count == 1 && results[0].files.count == 1, "\(results)")
        #expect(results[0].problem == nil && MirrorSession.unsavedFilms == 0)
        let film = AVURLAsset(url: results[0].files[0])
        let seconds = try await film.load(.duration).seconds, tracks = try await film.load(.tracks).map(\.mediaType)
        #expect(abs(seconds - took) < 0.5, "\(seconds) s of \(took)")
        #expect(Set(tracks) == [.video, .audio])
    }

    @Test func aWindowTellsWhereItsRecordingIs() async throws {
        let bench = try Bench(), folder = try temporaryFolder()
        defer {
            bench.close()
            try? FileManager.default.removeItem(at: folder)
        }
        bench.settings.sound = .phone
        bench.settings.chosenFolder = folder.appendingPathComponent("Films", isDirectory: true)
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.screen, on: try await bench.link())
        let controller = MirrorWindowController(session: session, frame: CGRect(x: 60, y: 60, width: 320, height: 700), settings: bench.settings)
        controller.show()
        try #require(await eventually { session.isLive })
        controller.perform(.record)
        #expect(session.recordingSince != nil)
        try await Task.sleep(for: .milliseconds(400))
        controller.perform(.record)
        #expect(session.recordingSince == nil)
        try #require(await eventually { controller.model.note != nil })
        #expect(controller.model.note?.text == "Recording saved to Films")
        let file = try #require(controller.model.note?.files.first)
        #expect(file.deletingLastPathComponent().lastPathComponent == "Films" && FileManager.default.fileExists(atPath: file.path))
        controller.window.close()
        await session.finished()
    }

    /// Changes that need a new start, and one that doesn't.
    @Test func takesUpNewSettings() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.screen, on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive })
        bench.settings.tuning.scrollSpeed = 2
        session.takeUpSettings()
        bench.settings.tuning.frameRate = 24
        bench.settings.tuning.extra = "stay_awake=true"
        session.takeUpSettings()
        try #require(await eventually { session.isLive && bench.phone.runningServers == 1 && bench.phone.newestOptions?["max_fps"] == "24" })
        #expect(bench.phone.newestOptions?["stay_awake"] == "true")
        #expect(bench.phone.requests.filter { $0.contains("scid=") }.count == 3)   // the first one found no helper
        session.stop()
    }

    @Test func anAppCanStartAfresh() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.settings.tuning.startsAfresh = true
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.app(Bench.app), on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive && bench.phone.stacks.map(\.package) == ["com.example.notes"] })
        #expect(bench.phone.messages(16).map { String(decoding: $0.dropFirst(), as: UTF8.self) } == ["+com.example.notes"])
        session.stop()
    }

    @Test func knowsThePhonesEncoders() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        await link.readEncoders()
        #expect(link.encoders?.video.count == 3 && link.encoders?.sound.count == 2)
    }

    /// Android gets a keyboard of its own, and loses it with the setting.
    @Test func typesOnAKeyboardOfItsOwn() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.settings.tuning.keyboard = .hardware
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.screen, on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive && bench.phone.messages(12).count == 1 })
        session.pressKey(0, isDown: true, flags: .shift)
        session.pressKey(0, isDown: true, repeats: 1, flags: .shift)   // Android repeats keys itself
        session.pressKey(0, isDown: false, flags: .shift)
        session.changeModifiers(to: [])
        try #require(await eventually { bench.phone.messages(13).count == 4 })
        #expect(bench.phone.messages(13).map { hex($0.dropFirst(4)) }
            == ["0200000000000000", "0200040000000000", "0200000000000000", "0000000000000000"])

        bench.settings.tuning.keyboard = .keys
        session.takeUpSettings()
        session.pressKey(0, isDown: true, flags: [])
        session.pressKey(0, isDown: false, flags: [])
        try #require(await eventually { bench.phone.messages(14).count == 1 && bench.phone.messages(0).count == 2 })
        #expect(bench.phone.messages(0).map { hex($0) } == ["000000001d0000000000000000", "010000001d0000000000000000"])
        #expect(bench.phone.messages(13).count == 4 && bench.phone.runningServers == 1)
        session.stop()
    }

    @Test func mouseButtonsDoWhatWasChosen() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.settings.tuning.rightClick = .click
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.screen, on: try await bench.link())
        let controller = MirrorWindowController(session: session, frame: CGRect(x: 60, y: 60, width: 320, height: 700), settings: bench.settings)
        controller.show()
        try #require(await eventually { session.isLive })
        func rightClick() throws {
            for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 160, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: controller.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                controller.window.sendEvent(event)
            }
        }
        try rightClick()
        try #require(await eventually { bench.phone.messages(2).count == 2 })
        // The mouse, and its right button.
        #expect(bench.phone.messages(2).allSatisfy { hex($0.dropFirst()).hasPrefix("ffffffffffffffff") })
        bench.settings.tuning.rightClick = .back
        try rightClick()
        try #require(await eventually { bench.phone.messages(4).count == 2 })
        #expect(bench.phone.messages(2).count == 2)
        controller.window.close()
        await session.finished()
    }

    /// Pictures that nobody sees aren't worth decoding, and the first one
    /// that's seen again has to be a whole one.
    @Test func aCoveredWindowTakesItEasy() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.app(Bench.app), on: try await bench.link())
        session.start()
        try #require(await eventually { session.isLive })
        // Only for a moment.
        session.isVisible = false
        session.isVisible = true
        #expect(bench.phone.messages(17).isEmpty)
        session.isVisible = false
        try await Task.sleep(for: .seconds(MirrorSession.grace + 0.4))
        #expect(session.isLive && !session.isResting)
        session.isVisible = true
        try #require(await eventually { bench.phone.messages(17).count == 1 })
        #expect(session.isLive && bench.phone.runningServers == 1)
        session.stop()
    }

    @Test func restsWhileTheMacSleeps() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        let session = bench.session(.screen, on: link)
        var changes = 0
        session.onRest = { changes += 1 }
        session.start()
        try #require(await eventually { session.isLive })
        session.macSleeps()
        #expect(session.isResting && !link.isInUse)
        try #require(await eventually { bench.phone.runningServers == 0 && session.phase == .reconnecting })
        session.macWoke()
        try #require(await eventually { session.isLive && bench.phone.runningServers == 1 })
        #expect(!session.isResting && link.isInUse && changes == 2)

        // One that nobody sees waits until somebody does.
        session.isVisible = false
        session.macSleeps()
        session.macWoke()
        #expect(session.isResting)
        session.isVisible = true
        #expect(!session.isResting)
        try #require(await eventually { session.isLive })
        // Closed while it rests, it has nothing left to let go of.
        session.macSleeps()
        session.stop()
        #expect(!link.isInUse && !session.isResting)
        try #require(await eventually { bench.phone.runningServers == 0 })
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The phone looks for the right call before it presses a key.
    @Test func callsAreAnsweredAndDeclined() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        bench.phone.callAnswers = [.answer: "late", .decline: "done", .hangUp: "something else"]
        let answer = await CallControl.send(.answer, to: "a", over: link), hangUp = await CallControl.send(.hangUp, to: "a", over: link)
        #expect(answer == .late && hangUp == .unreachable && !CallControl.takeDeclined("a"))
        let decline = await CallControl.send(.decline, to: "a", over: link)
        #expect(decline == .done)
        // The phone calls that one missed, once.
        #expect(!CallControl.takeDeclined("b"))
        let first = CallControl.takeDeclined("a"), second = CallControl.takeDeclined("a")
        #expect(first && !second)
        bench.phone.callAnswers[.decline] = "busy"
        let busy = await CallControl.send(.decline, to: "a", over: link)
        #expect(busy == .busy && !CallControl.takeDeclined("a"))
    }

    @Test func noticesAnAppThatClosed() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive && !bench.phone.stacks.isEmpty })
        session.back()
        try await Task.sleep(for: .seconds(2.2))
        #expect(session.isLive)   // the app is still there
        bench.phone.closeApps()
        session.back()
        try #require(await eventually { session.phase == .appClosed })
        try #require(await eventually { bench.phone.runningServers == 0 })
        #expect(!link.isInUse)

        session.startOver()
        try #require(await eventually { session.isLive })
        session.stop()
        #expect(!link.isInUse)
    }
}
