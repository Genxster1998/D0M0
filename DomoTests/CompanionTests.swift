//
//  CompanionTests.swift
//  DomoTests
//
//  What only the KDE Connect app with Shizuku can do: calls and locking.
//

import Foundation
import Testing
@testable import Domo

@MainActor
struct CompanionTests {
    private func packet(_ type: String, _ body: [String: Any]) -> NetworkPacket { NetworkPacket(type: type, body: body) }

    @Test func callsThroughKDEConnect() async {
        let plugin = CallControlPlugin()
        // The regular app says nothing, and isn't asked anything.
        let nobody = await plugin.ask("answer", of: "a") { _ in Issue.record("It can't do that") }
        #expect(nobody == nil)

        plugin.take(packet(CallControlPlugin.type, ["canControl": true]), from: "a")
        #expect(plugin.ready == ["a"])
        let called = await plugin.ask("call", number: "+14155550134", of: "a") { request in
            let id = request.string(for: "requestId") ?? ""
            #expect(request.type == "kdeconnect.callcontrol.request" && request.string(for: "action") == "call")
            #expect(request.string(for: "phoneNumber") == "+14155550134" && !id.isEmpty)
            // Another phone can't answer for it.
            plugin.take(packet(CallControlPlugin.type, ["requestId": id, "result": "failed"]), from: "b")
            plugin.take(packet(CallControlPlugin.type, ["requestId": id, "result": "busy"]), from: "a")
            plugin.take(packet(CallControlPlugin.type, ["requestId": id, "result": "done"]), from: "a")
        }
        #expect(called == "busy" && plugin.ready == ["a"])

        let silent = await plugin.ask("hangUp", of: "a", patience: 0.05) { _ in }
        #expect(silent == nil)
        let gone = await plugin.ask("hangUp", of: "a", patience: 60) { _ in plugin.forget("a") }
        #expect(gone == nil && plugin.ready.isEmpty)
        plugin.take(packet(CallControlPlugin.type, ["canControl": true]), from: "a")
        plugin.take(packet(CallControlPlugin.type, ["canControl": false]), from: "a")
        #expect(plugin.ready.isEmpty)
    }

    @Test func locking() {
        let plugin = LockDevicePlugin()
        plugin.take(packet("kdeconnect.lock", ["isLocked": true, "canLock": true]), from: "a")
        plugin.take(packet("kdeconnect.lock", ["lockResult": true]), from: "a")
        #expect(plugin.isLocked["a"] == true && plugin.canLock["a"] == true)
        // One that doesn't tell whether it can.
        plugin.take(packet("kdeconnect.lock", ["isLocked": false]), from: "b")
        #expect(plugin.isLocked["b"] == false && plugin.canLock["b"] == nil)
        plugin.take(packet("kdeconnect.lock", ["isLocked": true, "canLock": false]), from: "a")
        #expect(plugin.canLock["a"] == false)
    }
}
