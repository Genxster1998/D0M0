//
//  HotspotPlugin.swift
//  Domo
//
//  Learns from Domo for Android how to join the phone's hotspot, and leaves it
//  some calls: numbers that turn the hotspot on when this Mac sends one over
//  Bluetooth, each of them once. All of it is encrypted on the disk.
//

import Foundation
import Observation

/// What this Mac needs for a phone's hotspot.
nonisolated struct HotspotAccess: Codable, Equatable, Sendable {
    var name: String
    var password: String
    /// The phone listens for these while this Mac isn't connected.
    var calls: [UUID]
    /// It has Bluetooth and may use it.
    var listens: Bool
    var asked = Date()

    static let usualCalls = 4
    /// Something is missing, or may have changed since.
    var isOld: Bool { calls.count < Self.usualCalls || !listens || Date().timeIntervalSince(asked) > 6 * 3600 }
}

@Observable
final class HotspotPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.hotspot.request"
    nonisolated static let answerType = "kdeconnect.domo.hotspot"

    let supportedPacketTypes = [HotspotPlugin.answerType]
    /// Of paired phones that let this Mac do that.
    private(set) var access: [String: HotspotAccess] = [:]
    @ObservationIgnored private var connections: [String: DeviceConnection] = [:]
    @ObservationIgnored private var sentCalls: [String: [UUID]] = [:]
    @ObservationIgnored private var outcome: [String: Bool] = [:]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let vault: Vault

    init(file: URL = .applicationSupportDirectory.appendingPathComponent("Domo/hotspots.sealed"), vault: Vault = .shared) {
        (self.file, self.vault) = (file, vault)
    }

    /// From the last time.
    func load() {
        guard access.isEmpty, FileManager.default.fileExists(atPath: file.path) else { return }
        let (file, vault) = (self.file, self.vault)
        Task {
            guard let known = try? await Background.run({ Self.read(file, with: vault) }) else { return }
            for (id, access) in known where self.access[id] == nil && TrustStore.shared.pairedDevice(for: id) != nil { self.access[id] = access }
        }
    }

    nonisolated static func read(_ file: URL, with vault: Vault) -> [String: HotspotAccess] {
        guard let sealed = try? Data(contentsOf: file), let data = vault.open(sealed, about: "hotspots") else { return [:] }
        return (try? JSONDecoder().decode([String: HotspotAccess].self, from: data)) ?? [:]
    }

    private func keep(_ new: HotspotAccess?, for deviceId: String) {
        guard access[deviceId] != new else { return }
        access[deviceId] = new
        let (file, vault, all) = (self.file, self.vault, access)
        Task {
            try? await Background.run {
                guard !all.isEmpty else { return try FileManager.default.removeItem(at: file) }
                guard let sealed = vault.seal(try JSONEncoder().encode(all), about: "hotspots") else { return }
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try sealed.write(to: file, options: .atomic)
            }
        }
    }

    // MARK: - With the phone

    func onConnected(connection: DeviceConnection) {
        guard let info = connection.peerDeviceInfo, info.incomingCapabilities.contains(Self.requestType) else { return }
        connections[info.deviceId] = connection
    }

    func onDisconnected(connection: DeviceConnection) {
        // A newer connection may have taken over already.
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection else { return }
        connections[deviceId] = nil
    }

    func isConnected(_ deviceId: String) -> Bool { connections[deviceId] != nil }

    /// The phone's owner lets this Mac control it, or doesn't any longer.
    func controlChanged(_ deviceId: String, isAllowed: Bool, isReady: Bool) {
        guard isAllowed else { return keep(nil, for: deviceId) }
        // Not each time, as it starts a program on the phone.
        if isReady, access[deviceId]?.isOld ?? true { ask(deviceId) }
    }

    func forget(_ deviceId: String) { keep(nil, for: deviceId) }

    private func ask(_ deviceId: String, turningOn: Bool = false) {
        guard let connection = connections[deviceId] else { return }
        var calls = access[deviceId]?.calls ?? []
        while calls.count < HotspotAccess.usualCalls { calls.append(UUID()) }
        sentCalls[deviceId] = calls
        var body: [String: Any] = ["calls": calls.map(\.uuidString)]
        if turningOn { body["isOn"] = true }
        connection.send(packet: NetworkPacket(type: Self.requestType, body: body))
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection,
              TrustStore.shared.pairedDevice(for: deviceId) != nil else { return }
        if packet.has("isDone") { outcome[deviceId] = packet.bool(for: "isDone") }
        guard let calls = sentCalls[deviceId] else { return }
        DomoLog("[Hotspot] The phone \(packet.has("name") ? "told its hotspot's name" : "didn't tell its hotspot's name"), and \(packet.bool(for: "listens") ? "listens" : "doesn't listen") for calls")
        if let name = packet.string(for: "name"), !name.isEmpty {
            keep(HotspotAccess(name: name, password: packet.string(for: "password") ?? "", calls: calls, listens: packet.bool(for: "listens")), for: deviceId)
        } else if !packet.bool(for: "isPossible") {
            // Shizuku may just be off right now, and the calls are gone with that.
            if var old = access[deviceId] {
                old.calls = []
                keep(old, for: deviceId)
            }
        }
    }

    /// Over the connection that's there. False if the phone says that it
    /// couldn't. Many phones leave their Wi-Fi for the hotspot, and then nil:
    /// nobody is left to say that it's on.
    func turnOn(_ deviceId: String) async -> Bool? {
        // What it's called has to be known before the connection may go.
        if access[deviceId] == nil {
            ask(deviceId)
            await wait(for: 12) { self.access[deviceId] != nil }
        }
        outcome[deviceId] = nil
        ask(deviceId, turningOn: true)
        await wait(for: access[deviceId] == nil ? 14 : 5) { self.outcome[deviceId] != nil || !self.isConnected(deviceId) }
        return outcome[deviceId]
    }

    private func wait(for seconds: Double, until isDone: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !isDone(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// The phone won't listen for it again.
    func used(_ call: UUID, on deviceId: String) {
        guard var left = access[deviceId] else { return }
        left.calls.removeAll { $0 == call }
        keep(left, for: deviceId)
    }

    /// It wasn't heard, or didn't help: the next time it's another one's turn.
    func setAside(_ call: UUID, on deviceId: String) {
        guard var left = access[deviceId], let index = left.calls.firstIndex(of: call) else { return }
        left.calls.append(left.calls.remove(at: index))
        keep(left, for: deviceId)
    }

    #if DEBUG
    func showDemo(_ new: HotspotAccess?, for deviceId: String) { access[deviceId] = new }
    #endif
}
