//
//  DetourTests.swift
//  DomoTests
//
//  KDE Connect over a USB cable: a whole connection between two ends that only
//  reach each other through a pretend phone's adb, with files both ways.
//

import Darwin
import Foundation
import Testing
@testable import Domo

/// One end of a connection, noting down what happens to it.
private final class End: DeviceConnectionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var states: [PairState] = []
    private var received: [NetworkPacket] = []
    private var connected = false, disconnected = false

    var isConnected: Bool { lock.withLock { connected } }
    var isDisconnected: Bool { lock.withLock { disconnected } }
    var state: PairState? { lock.withLock { states.last } }
    var wasAsked: Bool { lock.withLock { states.contains(.requestedByPeer) } }
    var packets: [NetworkPacket] { lock.withLock { received } }

    func deviceConnectionDidConnect(_ connection: DeviceConnection) { lock.withLock { connected = true } }
    func deviceConnectionDidDisconnect(_ connection: DeviceConnection, error: Error?) { lock.withLock { disconnected = true } }
    func deviceConnection(_ connection: DeviceConnection, didReceivePacket packet: NetworkPacket) { lock.withLock { received.append(packet) } }
    func deviceConnection(_ connection: DeviceConnection, didUpdatePairState state: PairState) { lock.withLock { states.append(state) } }
}

/// Waits for connections, as KDE Connect does on the phone.
private final class Door: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var arrived: Int32?

    var visitor: Int32? { lock.withLock { arrived } }

    init() throws {
        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        self.listener = listener
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isOpen = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, length) == 0 && Darwin.listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        try #require(isOpen)
        port = UInt16(bigEndian: address.sin_port)
        Thread { [self] in
            let descriptor = Darwin.accept(listener, nil, nil)
            if descriptor >= 0 { lock.withLock { arrived = descriptor } }
            Darwin.close(listener)
        }.start()
    }
}

/// Adds a thousand to every port, or has none.
private final class StubDetour: Detour, @unchecked Sendable {
    var isWorking = true
    func port(to port: UInt16) -> UInt16? { isWorking ? port + 1000 : nil }
    func port(from port: UInt16) -> UInt16? { isWorking ? port + 1000 : nil }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct DetourTests {
    private let usb = "A1B2C3D4E5F"

    @Test func announcesAPortTheDeviceReaches() {
        let detour = StubDetour()
        let file = NetworkPacket(type: "kdeconnect.share.request", body: ["filename": "a.txt"], payloadSize: 12, payloadTransferInfo: ["port": 1739])
        let sent = detour.reroute(file)
        #expect(port(in: sent) == 2739)
        #expect(sent.payloadSize == 12)
        #expect(sent.string(for: "filename") == "a.txt")
        #expect(sent.id == file.id)

        let text = NetworkPacket(type: "kdeconnect.clipboard", body: ["content": "hello"])
        #expect(detour.reroute(text).payloadTransferInfo == nil)
        detour.isWorking = false
        #expect(port(in: detour.reroute(file)) == 1739)
    }

    private func port(in packet: NetworkPacket) -> Int? { packet.payloadTransferInfo?["port"]?.value as? Int }

    @Test func passesBytesOnBothWays() async throws {
        let phone = FakePhone()
        defer { phone.shutDown() }
        phone.plugIn(usb, usb: true)
        let door = try Door()
        phone.ports[1716] = door.port
        let detour = ADBDetour(client: phone.client, serial: usb)
        defer { withExtendedLifetime(detour) {} }
        let first = detour.port(to: 1716), second = detour.port(to: 1716)
        let port = try #require(first)
        #expect(second == port)

        let near = try ByteSocket.connect(host: "127.0.0.1", port: port, timeout: 3)
        near.setReadTimeout(10)
        try #require(await eventually { door.visitor != nil })
        let visitor = try #require(door.visitor)
        let far = ByteSocket(adopting: visitor)
        far.setReadTimeout(10)
        // More than fits in any buffer on the way.
        let large = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        async let sending: Void = Background.run { try near.write(large) }
        let arrived = try await Background.run { try far.read(large.count) }
        try await sending
        #expect(arrived == large)

        // What is sent right before the end still arrives.
        try far.write(large.prefix(100_000))
        far.close()
        let rest = try await Background.run { try near.read(100_000) }
        #expect(rest == large.prefix(100_000))
        let end = try await Background.run { try near.readAvailable() }
        #expect(end == nil)

        // Nothing listens there.
        let unused = detour.port(to: 9)
        let nowhere = try #require(unused)
        let refused = try ByteSocket.connect(host: "127.0.0.1", port: nowhere, timeout: 3)
        refused.setReadTimeout(10)
        let nothing = try await Background.run { try refused.readAvailable() }
        #expect(nothing == nil)
    }

    @Test func givesThePhonePortsBack() async throws {
        let phone = FakePhone()
        defer { phone.shutDown() }
        phone.plugIn(usb, usb: true)
        var detour: ADBDetour? = ADBDetour(client: phone.client, serial: usb)
        let first = detour?.port(from: 1739), second = detour?.port(from: 1739)
        let port = try #require(first)
        #expect(second == port)
        #expect(phone.reversedPorts == Set([port]))
        detour = nil
        try #require(await eventually { phone.reversedPorts.isEmpty })
        // Over a cable that isn't there.
        let none = ADBDetour(client: phone.client, serial: "gone").port(from: 1739)
        #expect(none == nil)
    }

    @Test func kdeConnectWorksOverTheCable() async throws {
        let ownId = DeviceIdentity.shared.deviceId
        try #require(!TrustStore.shared.isTrusted(deviceId: ownId))
        defer { TrustStore.shared.remove(deviceId: ownId, reason: "end of the test") }
        let phone = FakePhone()
        defer { phone.shutDown() }
        phone.plugIn(usb, usb: true)
        let door = try Door()
        phone.ports[1716] = door.port

        // This Mac's end goes through adb. The other is KDE Connect on the phone.
        let detour = ADBDetour(client: phone.client, serial: usb)
        let relayed = detour.port(to: 1716)
        let entrance = try #require(relayed)
        let mac = End(), other = End()
        let macSide = DeviceConnection(host: "127.0.0.1", port: Int(entrance), targetDeviceId: ownId, isOutgoing: true, detour: detour)
        macSide.delegate = mac
        macSide.connect()
        try #require(await eventually { door.visitor != nil })
        let visitor = try #require(door.visitor)
        let phoneSide = DeviceConnection(socketFD: visitor, host: "127.0.0.1", port: 1)
        // Neither is held by anything but this test.
        defer { withExtendedLifetime((macSide, phoneSide)) {} }
        phoneSide.delegate = other
        phoneSide.connect()
        try #require(await eventually { mac.isConnected && other.isConnected })

        macSide.requestPairing()
        try #require(await eventually { other.state == .requestedByPeer })
        phoneSide.acceptPairing()
        try #require(await eventually { mac.state == .paired && other.state == .paired })

        // A file to the phone, which gets told a port of its own.
        let toPhone = Data((0..<400_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let sent = try await transfer(toPhone, from: macSide, to: other) { packet in
            let announced = UInt16(try #require(port(in: packet)))
            #expect(phone.reversedPorts == Set([announced]))
            return announced
        }
        #expect(sent == toPhone)

        // And one from the phone, over the way that the service takes.
        let toMac = Data((0..<500_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })
        let received = try await transfer(toMac, from: phoneSide, to: mac) { packet in
            let announced = UInt16(try #require(port(in: packet)))
            let own = macSide.detour?.port(to: announced)
            #expect(own != announced)
            return try #require(own)
        }
        #expect(received == toMac)
        #expect(phone.requests.contains { $0.hasPrefix("tcp:17") && $0 != "tcp:1716" })

        // The cable is pulled out.
        phone.unplug(usb)
        try #require(await eventually { mac.isDisconnected && other.isDisconnected })
    }

    @Test func whoSawTheCodeIsPairedAtOnce() async throws {
        let own = DeviceIdentity.shared
        try #require(!TrustStore.shared.isTrusted(deviceId: own.deviceId))
        defer {
            PairingOffers.shared.withdraw()
            TrustStore.shared.remove(deviceId: own.deviceId, reason: "end of the test")
        }
        let door = try Door(), mac = End(), other = End()
        let phoneSide = DeviceConnection(host: "127.0.0.1", port: Int(door.port), targetDeviceId: own.deviceId, isOutgoing: true)
        phoneSide.delegate = other
        phoneSide.connect()
        try #require(await eventually { door.visitor != nil })
        let macSide = DeviceConnection(socketFD: try #require(door.visitor), host: "127.0.0.1", port: 1)
        defer { withExtendedLifetime((macSide, phoneSide)) {} }
        macSide.delegate = mac
        macSide.connect()
        try #require(await eventually { mac.isConnected && other.isConnected })

        func ask(_ secret: Data) {
            let now = Int64(Date().timeIntervalSince1970)
            let proof = PairingOffer.proof(secret: secret, phone: own.certificateFingerprint, mac: own.certificateFingerprint, timestamp: now)
            phoneSide.send(packet: NetworkPacket(type: "kdeconnect.pair", body: ["pair": true, "timestamp": now, PairingOffer.proofField: proof]))
        }
        let offer = PairingOffers.shared.make()
        ask(offer.secret)
        try #require(await eventually { mac.state == .paired })
        #expect(!mac.wasAsked && TrustStore.shared.isTrusted(deviceId: own.deviceId))

        // Scanning again while paired changes nothing, and a used code asks the user.
        ask(PairingOffers.shared.make().secret)
        ask(offer.secret)
        try #require(await eventually { mac.wasAsked })
        #expect(mac.state == .requestedByPeer)
        // Unless it scans the next one instead of waiting.
        ask(PairingOffers.shared.make().secret)
        try #require(await eventually { mac.state == .paired })
    }

    /// Sends a file from one side, and returns what the other side gets at the
    /// port that `port` finds in the announcement.
    private func transfer(_ data: Data, from sender: DeviceConnection, to receiver: End, port: (NetworkPacket) throws -> UInt16) async throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let count = receiver.packets.count
        let uploader = PayloadUploader()
        uploader.start(
            fileURL: file,
            onReady: { offer in
                sender.send(packet: NetworkPacket(type: "kdeconnect.share.request", body: ["filename": "file"], payloadSize: offer.size,
                                                  payloadTransferInfo: ["port": Int(offer.port)]))
            },
            onProgress: { _ in },
            onComplete: { _ in })
        defer { uploader.cancel() }
        try #require(await eventually { receiver.packets.count > count })
        let packet = try #require(receiver.packets.last)
        let source = try port(packet)
        let url: URL = try await withCheckedThrowingContinuation { continuation in
            PayloadDownloader.download(host: "127.0.0.1", port: source, size: Int64(data.count),
                                       expectedPeerFingerprint: DeviceIdentity.shared.certificateFingerprint) { continuation.resume(with: $0) }
        }
        defer { try? FileManager.default.removeItem(at: url) }
        return try Data(contentsOf: url)
    }
}

/// What it does about a phone that KDE Connect doesn't have.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct SyncRecoveryTests {
    private let usb = "A1B2C3D4E5F", wifi = "192.168.1.20:5555"
    private let missing = Companion(id: "kde-1", name: "Test Phone")

    @MainActor
    private final class Calls {
        var hosts: [String] = []
        var cables: [UInt16] = []
        var detours: [any Detour] = []
    }

    private func startRecovery(for bench: Bench, _ calls: Calls) -> SyncRecovery {
        let recovery = SyncRecovery(
            center: bench.center, defaults: bench.defaults, patience: 0.1,
            announce: { calls.hosts.append("\($0) \($1)") },
            connect: { _, port, detour in
                calls.cables.append(port)
                calls.detours.append(detour)
            })
        recovery.start()
        return recovery
    }

    @Test func connectsThroughTheCable() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let door = try Door()
        bench.phone.ports[1716] = door.port
        let calls = Calls()
        let recovery = startRecovery(for: bench, calls)
        defer { withExtendedLifetime(recovery) {} }
        bench.center.update(companions: [missing])
        bench.phone.plugIn(usb, usb: true)
        _ = try await bench.link()
        // Again and again, as KDE Connect may only start later.
        try #require(await eventually { calls.cables.count >= 2 })
        #expect(calls.hosts.isEmpty)
        let port = try #require(calls.cables.first)
        let socket = try ByteSocket.connect(host: "127.0.0.1", port: port, timeout: 3)
        try #require(await eventually { door.visitor != nil })
        socket.close()

        // It's connected, however that came about.
        var connected = missing
        connected.isConnected = true
        bench.center.update(companions: [connected])
        let count = calls.cables.count
        try await Task.sleep(for: .seconds(1))
        #expect(calls.cables.count == count)

        // And lost again.
        bench.center.update(companions: [missing])
        try #require(await eventually { calls.cables.count > count })
        bench.phone.unplug(usb)
        try #require(await eventually { bench.center.phones.first?.isOnline == false })
        let last = calls.cables.count
        try await Task.sleep(for: .seconds(1))
        #expect(calls.cables.count == last)
    }

    @Test func tellsDiscoveryWhereThePhoneIs() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let calls = Calls()
        let recovery = startRecovery(for: bench, calls)
        defer { withExtendedLifetime(recovery) {} }
        bench.center.update(companions: [missing, Companion(id: "kde-2", name: "Other", host: "192.168.1.9", isConnected: true)])
        bench.phone.plugIn(wifi)
        _ = try await bench.link()
        try #require(await eventually { calls.hosts == ["kde-1 192.168.1.20"] })
        try await Task.sleep(for: .seconds(0.6))
        #expect(calls.hosts.count == 1)
        #expect(calls.cables.isEmpty)
    }

    @Test func leavesTheCableAloneWhenToldTo() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.defaults.set(false, forKey: SyncRecovery.cableKey)
        let calls = Calls()
        let recovery = startRecovery(for: bench, calls)
        bench.center.update(companions: [missing])
        bench.phone.plugIn(usb, usb: true)
        _ = try await bench.link()
        try await Task.sleep(for: .seconds(0.6))
        #expect(calls.cables.isEmpty)
        bench.defaults.set(true, forKey: SyncRecovery.cableKey)
        recovery.update()
        try #require(await eventually { !calls.cables.isEmpty })
    }
}
