//
//  QuickSettingsTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct QuickSettingsTests {
    @Test func readsWhatThePhoneSays() {
        let states = QuickTile.parse("wifi=on\r\ndata=off\nnfc=\nmaybe=on\nbluetooth=perhaps\nsomething went wrong\ndark=on")
        #expect(states == [.wifi: true, .data: false, .dark: true])
        #expect(QuickTile.command("wifi", "on")?.hasPrefix("set -- wifi on\n") == true)
        // Each one that the app knows is there, and answered for.
        let script = QuickTile.command("state") ?? ""
        // Only Domo for Android can switch the hotspot.
        for tile in QuickTile.allCases where tile != .hotspot { #expect(script.contains("tell \(tile.rawValue) ") || script.contains("echo \(tile.rawValue)=")) }
    }

    @Test func readsWhatDomoForAndroidTells() {
        let packet = NetworkPacket(type: QuickTilesPlugin.stateType, body: ["states": ["wifi": true, "dnd": false, "toaster": true, "nfc": "on"]])
        #expect(QuickTilesPlugin.read(packet) == [.wifi: true, .dnd: false])
    }

    @Test func asksBeforeItCutsItselfOff() {
        #expect(QuickTile.wifi.mayCutOff(turningOn: false, over: .local))
        #expect(!QuickTile.wifi.mayCutOff(turningOn: true, over: .local))
        #expect(QuickTile.data.mayCutOff(turningOn: false, over: .usbNetwork))
        #expect(QuickTile.airplane.mayCutOff(turningOn: true, over: .tailscale))
        #expect(!QuickTile.airplane.mayCutOff(turningOn: true, over: .usb))
        #expect(!QuickTile.dnd.mayCutOff(turningOn: true, over: .local))
    }

    @Test func switchesThePhone() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link()
        bench.phone.answers = [("set -- state\n", "dnd=off\nrotate=on\n"), ("set -- dnd on\n", "dnd=on\nrotate=on\n"), ("set -- rotate off\n", "dnd=on\nrotate=on\n")]
        let quick = link.quick
        await quick.refresh()
        #expect(quick.states == [.dnd: false, .rotate: true])
        await quick.toggle(.dnd)
        #expect(quick.states[.dnd] == true && quick.problem == nil && quick.waiting.isEmpty)
        // This phone doesn't have it.
        await quick.toggle(.nfc)
        #expect(quick.states[.nfc] == nil)
        // It says that nothing happened.
        await quick.toggle(.rotate)
        #expect(quick.states[.rotate] == true && quick.problem != nil)
    }
}
