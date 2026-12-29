//
//  MirrorPhoneTests.swift
//  DomoTests
//
//  What phones say about themselves, how they are reached, and which apps they have.
//

import CoreGraphics
import Foundation
import SQLite3
import Testing
@testable import Domo

private let answer = """
@@addresses
1: lo    inet 127.0.0.1/8 scope host lo\\       valid_lft forever preferred_lft forever
24: wlan0    inet 192.168.1.20/24 brd 192.168.1.255 scope global wlan0\\       valid_lft forever preferred_lft forever
31: tun0    inet 100.90.1.2/32 scope global tun0\\       valid_lft forever preferred_lft forever
33: rmnet_data1    inet 100.72.3.4/30 scope global rmnet_data1\\       valid_lft forever preferred_lft forever
40: ncm0    inet 192.168.77.5/24 brd 192.168.77.255 scope global ncm0\\       valid_lft forever preferred_lft forever
@@android
36
@@density
Physical density: 480
Override density: 420
@@model
Pixel 9 Pro
@@name
Sam's Pixel
@@port
5555
@@serial
A1B2C3D4E5F
A1B2C3D4E5F
@@size
Physical size: 1080x2400
"""

struct PhoneFactsTests {
    @Test func readsTheAnswer() throws {
        let facts = try #require(PhoneFacts.parse(answer))
        #expect(facts.serial == "A1B2C3D4E5F")
        #expect(facts.name == "Sam's Pixel")
        #expect(facts.model == "Pixel 9 Pro")
        #expect(facts.android == 36)
        #expect((facts.width, facts.height) == (1080, 2400))
        #expect(facts.density == 420)   // what the owner chose, not what the factory did
        #expect(facts.keepsWirelessOn)
        #expect(facts.addresses.map(\.interface) == ["lo", "wlan0", "tun0", "rmnet_data1", "ncm0"])
        #expect(facts.addresses[1].ip == "192.168.1.20")
    }

    @Test func missingAnswers() throws {
        let facts = try #require(PhoneFacts.parse("@@serial\n\nABC\n@@name\nnull\n@@model\nPhone\n@@port\n\n@@size\n"))
        #expect(facts.name == "Phone")
        #expect(facts.width == 0)
        #expect(!facts.keepsWirelessOn)
        #expect(PhoneFacts.parse("@@serial\nunknown\n") == nil)
        #expect(PhoneFacts.parse("error: closed") == nil)
    }

    /// Only the first release of Android 16 is known to do without.
    @Test func whichPhonesHaveToBeAwake() throws {
        func needs(android: Int, _ line: String = "") throws -> Bool {
            try #require(PhoneFacts.parse("@@serial\nABC\n@@android\n\(android)\n@@sleep\n\(line)\n")).appsNeedPhoneAwake
        }
        #expect(try needs(android: 31))
        #expect(try needs(android: 34))
        #expect(try !needs(android: 36))
        #expect(try !needs(android: 36, " separate_timeouts:      false (def:true)"))
        #expect(try needs(android: 36, " separate_timeouts:      true (def:true)"))
    }

    @Test func powerReport() throws {
        let report = try #require(PowerReport.parse("""
          mWakefulness=Dozing
          mLastWakeTime=10207871 (5750421 ms ago)
          mLastSleepTime=15466508 (491784 ms ago)
          mLastSleepReason=power_button
            mWakefulness=Awake
            mLastWakeTime=5
        """))
        #expect(!report.isAwake)
        #expect(report.wake == 10_207_871)
        #expect(report.sinceWake == 5750.421)
        #expect(report.sinceSleep == 491.784)
        #expect(report.wasTurnedOff)

        let other = try #require(PowerReport.parse("mWakefulness=Dreaming\nmLastSleepReason=timeout\n"))
        #expect(other.isAwake && !other.wasTurnedOff)
        #expect(PowerReport.parse("") == nil)
    }

    @Test func routes() {
        #expect(RouteKind(interface: "wlan0", ip: "192.168.1.5") == .local)
        #expect(RouteKind(interface: "p2p-wlan0-1", ip: "192.168.49.1") == .local)
        #expect(RouteKind(interface: "ncm0", ip: "192.168.77.5") == .usbNetwork)
        #expect(RouteKind(interface: "rndis0", ip: "192.168.42.129") == .usbNetwork)
        #expect(RouteKind(interface: "tun0", ip: "100.90.1.2") == .tailscale)
        // Another VPN, the phone itself, and a carrier that hands out
        // addresses from the same range as Tailscale.
        #expect(RouteKind(interface: "tun0", ip: "10.8.0.2") == nil)
        #expect(RouteKind(interface: "lo", ip: "127.0.0.1") == nil)
        #expect(RouteKind(interface: "rmnet_data1", ip: "100.72.3.4") == nil)
        #expect(RouteKind.allCases.sorted() == [.usb, .usbNetwork, .tailscale, .shizuku, .local])
        #expect(RouteKind.isTailscale("100.127.255.1") && !RouteKind.isTailscale("100.128.0.1") && !RouteKind.isTailscale("phone.ts.net"))
    }

    @Test func connections() throws {
        let facts = try #require(PhoneFacts.parse(answer))
        func kind(_ line: String) -> RouteKind { PhoneRoute(ADBDevice.parse(line)[0], facts: facts).kind }
        #expect(kind("A1B2C3D4E5F device usb:1-1") == .usb)
        #expect(kind("192.168.77.5:5555 device") == .usbNetwork)
        #expect(kind("192.168.1.20:5555 device") == .local)
        #expect(kind("100.90.1.2:5555 device") == .tailscale)
        #expect(kind("adb-A1B2C3D4E5F-x._adb-tls-connect._tcp device") == .local)
    }

    @Test func typedAddresses() {
        #expect(PhoneHost(typed: " 192.168.1.20 ")?.address == "192.168.1.20:5555")
        #expect(PhoneHost(typed: "192.168.1.20:37123")?.address == "192.168.1.20:37123")
        #expect(PhoneHost(typed: "100.90.1.2")?.kind == .tailscale)
        #expect(PhoneHost(typed: "phone.tailnet.ts.net")?.address == "phone.tailnet.ts.net:5555")
        for bad in ["", ":5555", "192.168.1.20:", "192.168.1.20:0", "192.168.1.20:99999", "a b", "1:2:3"] {
            #expect(PhoneHost(typed: bad) == nil, "\(bad) isn't an address")
        }
    }

    /// A phone is looked for at every address it had, wherever it is now.
    @Test func remembersAddresses() throws {
        let facts = try #require(PhoneFacts.parse(answer))
        var phone = KnownPhone(id: facts.serial, name: "Old name", model: "")
        phone.hosts = [PhoneHost(ip: "10.0.0.9", port: 4444, kind: .local), PhoneHost(ip: "192.168.1.20", port: 4444, kind: .local)]
        phone.learn(facts, routes: [PhoneRoute(serial: "192.168.1.20:5556", kind: .local)])
        #expect(phone.name == "Sam's Pixel")
        #expect(phone.hosts.map(\.address) == ["192.168.77.5:5556", "100.90.1.2:5556", "192.168.1.20:5556", "10.0.0.9:4444"])
        #expect(phone.hosts.map(\.kind) == [.usbNetwork, .tailscale, .local, .local])

        for number in 0..<20 {
            var moved = facts
            moved.addresses = [.init(interface: "wlan0", ip: "10.1.1.\(number)")]
            phone.learn(moved, routes: [])
        }
        #expect(phone.hosts.count == 8)
        #expect(phone.hosts.contains { $0.ip == "10.1.1.19" })
    }

    @Test func survivesALaunch() throws {
        var phone = KnownPhone(id: "A", name: "Phone", model: "M", deviceId: "abc")
        phone.hosts = [PhoneHost(ip: "192.168.1.20", kind: .local)]
        #expect(try JSONDecoder().decode(KnownPhone.self, from: JSONEncoder().encode(phone)) == phone)
    }

    @Test func whichDeviceIsIt() {
        let pixel = Companion(id: "1", name: "Sam's Pixel", host: "192.168.1.20"), tablet = Companion(id: "2", name: "Tablet")
        // The address decides, even when names differ.
        #expect(PhoneLinkCenter.match([pixel, tablet], name: "Tablet", addresses: ["192.168.1.20"]) == pixel)
        #expect(PhoneLinkCenter.match([pixel, tablet], name: "tablet", addresses: ["10.0.0.1"]) == tablet)
        #expect(PhoneLinkCenter.match([pixel, tablet], name: "Galaxy", addresses: ["10.0.0.1"]) == nil)
        // Two phones of the same name are only told apart by address.
        let twin = Companion(id: "3", name: "Tablet")
        #expect(PhoneLinkCenter.match([tablet, twin], name: "Tablet", addresses: []) == nil)
    }
}

struct AppListTests {
    @Test func components() {
        let apps = PhoneApp.parse("""
        3 activities found:
        com.android.deskclock/.DeskClock
        com.example.notes/com.example.notes.ui.MainActivity
          com.example.notes/com.example.notes.ui.OtherActivity
        com.example.my_notes/.A
        """)
        #expect(apps.map(\.package) == ["com.android.deskclock", "com.example.notes", "com.example.my_notes"])
        #expect(apps.map(\.activity) == ["com.android.deskclock.DeskClock", "com.example.notes.ui.MainActivity", "com.example.my_notes.A"])
        #expect(apps.map(\.name) == ["Deskclock", "Notes", "My Notes"])
    }

    /// A small copy of what Android's launcher keeps.
    @Test func launcherDatabase() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: file) }
        var connection: OpaquePointer?
        #expect(sqlite3_open(file.path, &connection) == SQLITE_OK)
        #expect(sqlite3_exec(connection, """
        CREATE TABLE icons (componentName TEXT NOT NULL, profileId INTEGER NOT NULL, icon BLOB, label TEXT, PRIMARY KEY (componentName, profileId));
        INSERT INTO icons VALUES ('com.example.notes/.Main', 0, X'89504E47', 'Notes');
        INSERT INTO icons VALUES ('com.example.notes/.Main', 10, X'00', 'Work Notes');
        INSERT INTO icons VALUES ('com.example.plain/com.example.plain.Main', 0, NULL, NULL);
        INSERT INTO icons VALUES ('com.example.notes/.', 0, X'01', 'Package');
        """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(connection)

        let icons = try LauncherIcons.read(file).sorted { $0.package < $1.package }
        #expect(icons == [
            LauncherIcon(package: "com.example.notes", activity: "com.example.notes.Main", name: "Notes", icon: Data([0x89, 0x50, 0x4E, 0x47])),
            LauncherIcon(package: "com.example.plain", activity: "com.example.plain.Main", name: "", icon: nil),
        ])
    }

    @Test func notADatabase() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icons-\(UUID().uuidString).db")
        try Data("not a database, but long enough to be looked at".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: ADBFailure.self) { try LauncherIcons.read(file) }
    }
}

@MainActor
struct SessionTests {
    @Test func appsOnADisplay() {
        let list = """
        RootTask id=298 bounds=[0,0][800,1560] displayId=3 userId=0
          configuration={1.0 ?mcc0mnc [en_US] ldltr sw376dp w376dp h734dp 340dpi}
          taskId=298: com.android.deskclock/com.android.deskclock.DeskClock bounds=[0,0][800,1560] userId=0 visible=true

        RootTask id=1 bounds=[0,0][1080,2400] displayId=0 userId=0
          taskId=12: com.android.launcher3/com.android.launcher3.uioverrides.QuickstepLauncher bounds=[0,0][1080,2400] userId=0 visible=true

        RootTask id=299 bounds=[0,0][800,1560] displayId=3 userId=0
          taskId=299: unknown bounds=[0,0][800,1560] userId=0 visible=false
        RootTask id=300 bounds=[0,0][800,1560] displayId=33 userId=0
          taskId=300: com.example.notes/.Main bounds=[0,0][800,1560] userId=0 visible=false
        """
        #expect(MirrorSession.tasks(on: 3, in: list) == [298])
        #expect(MirrorSession.tasks(on: 0, in: list) == [1])
        #expect(MirrorSession.tasks(on: 33, in: list) == [300])
        #expect(MirrorSession.tasks(on: 7, in: list).isEmpty)
        #expect(MirrorSession.tasks(on: 3, in: "").isEmpty)
    }

    /// A zoom of 1 makes Android's unit as large as a point on the Mac.
    @Test func densities() {
        #expect(MirrorSession.dpi(pixelsPerPoint: 1, zoom: 1) == 160)
        #expect(MirrorSession.dpi(pixelsPerPoint: 2, zoom: 1) == 320)
        #expect(MirrorSession.dpi(pixelsPerPoint: 2, zoom: 0.85) == 272)
        #expect(MirrorSession.dpi(pixelsPerPoint: 0.5, zoom: 0.5) == 72)
    }

    /// Encoders have a limit, which only large windows get to.
    @Test func largeWindows() {
        #expect(MirrorSession.pixelsPerPoint(3.5, for: CGSize(width: 346, height: 768)) == 3.5)
        #expect(MirrorSession.pixelsPerPoint(3, for: CGSize(width: 1920, height: 400)) == 2)
        #expect(MirrorSession.pixelsPerPoint(3, for: CGSize(width: 1920, height: 1080)) == 2)
        #expect(MirrorSession.pixelsPerPoint(3, for: .zero) == 3)
    }

    @Test func settingsAreKept() throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MirrorSettings(defaults: defaults)
        #expect(settings.isEnabled && settings.railMode == .autoHide && settings.quality == .automatic && settings.closesApps)
        #expect(settings.barMode == .pinned)
        settings.barMode = .autoHide
        settings.railMode = .pinned
        settings.toggleRail()
        #expect(settings.railMode == .hidden)
        settings.toggleRail()
        #expect(settings.railMode == .pinned)
        settings.toggleRail()
        settings.sound = .phone
        settings.setZoom(1.2, for: "com.example.notes")
        settings.setFrame(CGRect(x: 10, y: 20, width: 300, height: 600), for: "screen")
        let again = MirrorSettings(defaults: defaults)
        #expect(again.railMode == .hidden && again.sound == .phone && again.barMode == .autoHide)
        #expect(again.zoom(for: "com.example.notes") == 1.2)
        #expect(again.zoom(for: "com.example.other") == MirrorSettings.defaultZoom)
        #expect(again.frame(for: "screen") == CGRect(x: 10, y: 20, width: 300, height: 600))
        #expect(again.frame(for: "other") == nil)
    }

    @Test func automaticQuality() {
        #expect(MirrorQuality.automatic.resolved(for: .usb, strain: 0) == .sharp)
        #expect(MirrorQuality.automatic.resolved(for: .usbNetwork, strain: 0) == .sharp)
        #expect(MirrorQuality.automatic.resolved(for: .local, strain: 0) == .balanced)
        #expect(MirrorQuality.automatic.resolved(for: .local, strain: 1) == .light)
        #expect(MirrorQuality.automatic.resolved(for: .tailscale, strain: 2) == .light)
        #expect(MirrorQuality.sharp.resolved(for: .tailscale, strain: 2) == .sharp)
    }

    @Test func lessDataWhenAConnectionFallsBehind() {
        #expect(MirrorQuality.light.video(strain: 0).bitRate > MirrorQuality.light.video(strain: 1).bitRate)
        #expect(MirrorQuality.light.video(strain: 1).bitRate > MirrorQuality.light.video(strain: 2).bitRate)
    }
}
