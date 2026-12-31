//
//  ADBKeyTests.swift
//  DomoTests
//
//  With ~/.android on another disk, adb's key may turn up only after login. A
//  server that was started before that is no good.
//

import Foundation
import Testing
@testable import Domo

@Suite(.serialized, .timeLimit(.minutes(1)))
@MainActor
struct ADBKeyTests {
    /// Where the key will be, closed until its disk is there.
    private final class Disk {
        private let name = "domo-tests-\(UUID().uuidString)"
        private let place: URL
        private let defaults: UserDefaults
        private let hasTool = ADBTool.path != nil
        private var servers: [Process] = []
        let key: ADBKey

        init(patience: Double = 90) throws {
            place = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            defaults = try #require(UserDefaults(suiteName: name))
            key = ADBKey(folder: place.path + "/.android", log: place.path + "/adb.log", defaults: defaults, patience: patience)
            try FileManager.default.createDirectory(atPath: key.folder, withIntermediateDirectories: true)
            try open(false)
            // Nothing is replaced without a tool to start it with. This one is never needed.
            if !hasTool { UserDefaults.standard.set("/usr/bin/true", forKey: ADBTool.pathKey) }
        }

        func open(_ isOpen: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: isOpen ? 0o700 : 0], ofItemAtPath: key.folder)
        }

        func mount() throws {
            try open(true)
            try write("adbkey")
        }

        func write(_ file: String) throws { try Data("x".utf8).write(to: URL(fileURLWithPath: key.folder + "/" + file)) }

        func remove(_ file: String = "") throws { try FileManager.default.removeItem(atPath: file.isEmpty ? key.folder : key.folder + "/" + file) }

        /// The server that the phone is behind came up without its key.
        func startServer(of phone: FakePhone) throws {
            phone.isKeyless = true
            phone.serverProcess = try startServer(at: phone.port)
        }

        /// Looks like one from the outside, and did all that it's ever going to do.
        @discardableResult
        func startServer(at port: UInt16) throws -> Process {
            let server = Process()
            server.executableURL = URL(fileURLWithPath: "/bin/sh")
            // There's nothing to read until the test is over.
            server.arguments = ["-c", "read line", "adb", "-L", "tcp:\(port)", "fork-server"]
            server.standardInput = Pipe()
            try server.run()
            servers.append(server)
            let number = server.processIdentifier
            // It takes a moment longer the first time macOS sees this app.
            for _ in 0..<200 where !ADBKey.arguments(of: number).contains("fork-server") { usleep(10_000) }
            try "--- adb starting (pid \(number)) ---\n12-25 21:02:15.648  \(number)  8503 E adb     : auth.cpp:421 Failed to load (or generate) user key\n"
                .write(toFile: key.log, atomically: true, encoding: .utf8)
            return server
        }

        func close() {
            servers.forEach { $0.terminate() }
            if !hasTool { UserDefaults.standard.removeObject(forKey: ADBTool.pathKey) }
            defaults.removePersistentDomain(forName: name)
            try? open(true)
            try? FileManager.default.removeItem(at: place)
        }
    }

    private let usb = "A1B2C3D4E5F"

    private func kills(_ bench: Bench) -> Int { bench.phone.requests.filter { $0 == "host:kill" }.count }

    @Test func isOnItsWayWhileItsDiskIsMissing() throws {
        let disk = try Disk(), key = disk.key
        defer { disk.close() }
        #expect(!key.isThere && key.isOnItsWay)
        // Nobody has used adb here yet, so it's going to make one.
        try disk.open(true)
        #expect(!key.isThere && !key.isOnItsWay)
        try disk.write("adbkey")
        #expect(key.isThere && !key.isOnItsWay)
        // The disk is gone, and leaves an empty folder.
        try disk.remove("adbkey")
        #expect(!key.isThere && key.isOnItsWay)
        // Somebody deleted the key alone, or everything.
        try disk.write("debug.keystore")
        #expect(!key.isOnItsWay)
        try disk.remove()
        #expect(!key.isThere && !key.isOnItsWay)
        try FileManager.default.createSymbolicLink(atPath: key.folder, withDestinationPath: key.folder + "-on-a-disk")
        #expect(!key.isThere && key.isOnItsWay)
        try disk.remove()
    }

    @Test func knowsServersWithoutIt() throws {
        let log = """
        --- adb starting (pid 787) ---
        12-25 21:02:15.604   787  8503 I adb     : main.cpp:63 Android Debug Bridge version 1.0.41
        12-25 21:02:15.648   787  8503 E adb     : auth.cpp:421 Failed to load (or generate) user key
        --- adb starting (pid 912) ---
        adb E 12-26 08:00:01   912  9001 auth.cpp:421] Failed to load (or generate) user key
        --- adb starting (pid 1203) ---
        12-26 08:00:02.100  1203  9100 I adb     : auth.cpp:416 adb_auth_init...

        """
        #expect(ADBKey.keylessServers(in: log) == [787, 912])
        // Another server had the same number later, and could read it.
        #expect(ADBKey.keylessServers(in: log + "--- adb starting (pid 912) ---\n") == [787])
        #expect(ADBKey.keylessServers(in: "").isEmpty && ADBKey.arguments(of: .max).isEmpty)

        // One that still runs, at that port and no other.
        let disk = try Disk()
        defer { disk.close() }
        #expect(disk.key.keylessServer(for: ADBClient(port: 4242)) == nil)
        try disk.startServer(at: 4242)
        #expect(disk.key.keylessServer(for: ADBClient(port: 4242)) != nil)
        #expect(disk.key.keylessServer(for: ADBClient(port: 242)) == nil)
    }

    /// One may still be running from before, such as after an update of Domo.
    @Test func replacesAServerWithoutIt() async throws {
        let disk = try Disk()
        defer { disk.close() }
        try disk.mount()
        let bench = try Bench(adbKey: disk.key)
        defer { bench.close() }
        try disk.startServer(of: bench.phone)
        bench.phone.plugIn(usb, usb: true, state: "unauthorized")
        bench.center.start()
        try #require(await eventually { bench.center.adb == .ready })
        #expect(kills(bench) == 1 && !bench.phone.isKeyless)
        // The phone is a stranger to this one too, and that isn't up to the server.
        bench.phone.plugIn(usb, usb: true, state: "unauthorized")
        try #require(await eventually { bench.center.obstacle != nil })
        #expect(bench.center.obstacle == "Unlock the phone and allow this Mac")
        bench.phone.plugIn(usb, usb: true)
        _ = try await bench.link()
        #expect(kills(bench) == 1 && bench.center.obstacle == nil)
    }

    /// Domo opens at login, a few seconds before the disk is there.
    @Test func waitsForIt() async throws {
        let disk = try Disk()
        defer { disk.close() }
        let bench = try Bench(adbKey: disk.key)
        defer { bench.close() }
        try disk.startServer(of: bench.phone)
        bench.center.start()
        try await Task.sleep(for: .seconds(1.5))
        #expect(bench.center.adb == .starting && kills(bench) == 0)
        try disk.mount()
        try #require(await eventually { bench.center.adb == .ready })
        #expect(kills(bench) == 1)
        bench.phone.plugIn(usb, usb: true)
        _ = try await bench.link()
    }

    /// The disk was away for long. Whoever looks for the phone then gets in.
    @Test func getsInOnceItIsThere() async throws {
        let disk = try Disk(patience: 0)
        defer { disk.close() }
        let bench = try Bench(adbKey: disk.key)
        defer { bench.close() }
        try disk.startServer(of: bench.phone)
        let host = PhoneHost(ip: "127.0.0.1", port: Int(bench.phone.port), kind: .local)
        bench.phone.reachable = [host.address]
        bench.center.start()
        try #require(await eventually { bench.center.adb == .ready })
        let refusal = await bench.center.connect(toBestOf: [host])
        #expect(refusal == .refused("failed to authenticate to \(host.address)"))
        try #require(await eventually { bench.center.obstacle != nil })
        #expect(bench.center.obstacle == "adb can't read its key in ~/.android" && kills(bench) == 0)

        try disk.mount()
        _ = await bench.center.connect(toBestOf: [host])
        try #require(await eventually { bench.center.adb == .ready && bench.center.obstacle == nil })
        let reach = await bench.center.connect(toBestOf: [host])
        #expect(reach == .connected)
        _ = try await bench.link()
        #expect(kills(bench) == 1)
    }

    /// Domo was updated, and the server from before isn't let into the network anymore.
    @Test func replacesAServerThatIsKeptOut() async throws {
        let disk = try Disk()
        defer { disk.close() }
        try disk.mount()
        let bench = try Bench(adbKey: disk.key)
        defer { bench.close() }
        let host = PhoneHost(ip: "127.0.0.1", port: Int(bench.phone.port), kind: .local)
        bench.phone.reachable = [host.address]
        bench.phone.isBlocked = true
        bench.center.start()
        try #require(await eventually { bench.center.adb == .ready })
        let reach = await bench.center.connect(toBestOf: [host])
        #expect(reach == .connected && kills(bench) == 1)
        // Not over and over, if that's not what it was.
        bench.phone.isBlocked = true
        try #require(await eventually { bench.center.adb == .ready })
        let again = await bench.center.connect(toBestOf: [host])
        #expect(again == .refused("failed to connect to '\(host.address)': No route to host") && kills(bench) == 1)
    }
}
