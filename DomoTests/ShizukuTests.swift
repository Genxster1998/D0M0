import Foundation
import Testing
@testable import Domo

@MainActor
struct ShizukuTests {
    private func state(_ body: [String: Any]) -> ShizukuState { ShizukuState(NetworkPacket(type: ShizukuPlugin.stateType, body: body)) }

    @Test func understandsThePhone() {
        let asked = state(["isAllowed": false, "isRefused": false, "canAsk": true, "shizuku": "ready"])
        #expect(asked.isWorthAsking && asked.port == nil)
        let ready = state(["isAllowed": true, "isRefused": false, "canAsk": true, "shizuku": "ready", "port": 40_123])
        #expect(ready.port == 40_123 && !ready.isWorthAsking)
        #expect(state(["isAllowed": true, "shizuku": "ready", "port": 70_000]).port == nil)
        #expect(state(["isAllowed": true, "shizuku": "denied"]).isWorthAsking)
        #expect(!state(["isAllowed": false, "isRefused": true, "canAsk": false, "shizuku": "ready"]).isWorthAsking)
        #expect(!state(["isAllowed": false, "canAsk": true, "shizuku": "missing"]).isWorthAsking)
        // Something newer that this Domo doesn't know.
        #expect(state(["shizuku": "asleep"]).helper == .stopped)
    }

    @Test func isOneMoreConnection() {
        let serial = ShizukuDoor.serial(for: "0a1b2c_3d")
        #expect(ShizukuDoor.deviceId(in: serial) == "0a1b2c_3d")
        #expect(ShizukuDoor.deviceId(in: "192.168.1.20:5555") == nil)
        let device = ADBDevice(serial: serial, state: .ready, model: "", isUSB: false)
        let route = PhoneRoute(device, facts: PhoneFacts())
        #expect(route.kind == .shizuku && route.network == .local && route.host == nil)
        // adb is faster, whichever way it goes.
        #expect(RouteKind.tailscale < RouteKind.shizuku)
        #expect(!route.isPlain)
    }

    @Test func knowsWhereOthersCouldReadAlong() {
        func route(_ serial: String, usb: Bool = false, tls: Int? = nil) -> PhoneRoute {
            var facts = PhoneFacts()
            facts.encryptedPort = tls
            return PhoneRoute(ADBDevice(serial: serial, state: .ready, model: "", isUSB: usb), facts: facts)
        }
        let plain = route("192.168.1.20:5555")
        #expect(plain.isPlain && route("192.168.1.20:5555", tls: 37123).isPlain && route("adb-A1._adb._tcp").isPlain)
        #expect(!route("A1B2", usb: true).isPlain && !route("100.90.1.2:5555").isPlain)
        #expect(!route("192.168.1.20:37123", tls: 37123).isPlain && !route("adb-A1._adb-tls-connect._tcp").isPlain)
        for better in [route("100.90.1.2:5555"), PhoneRoute(serial: "s", kind: .shizuku), route("192.168.1.20:37123", tls: 37123)] {
            #expect(better.isBetter(than: plain) && !plain.isBetter(than: better))
        }
    }

    @Test func remainsAConnection() {
        let serial = ShizukuDoor.serial(for: "0a1b2c_3d")
        #expect(throws: ADBFailure.self) { try ADBClient().open("shell,v2,raw:true", on: serial) }
    }
}
