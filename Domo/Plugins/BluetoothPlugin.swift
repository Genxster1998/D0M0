//
//  BluetoothPlugin.swift
//  Domo
//
//  Agrees with Domo for Android on a key for Bluetooth, over the connection
//  that's encrypted already. With it the two find each other when there's no
//  network. The keys are encrypted on the disk.
//

import Foundation
import Observation

@Observable
final class BluetoothPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.bluetooth.request"
    nonisolated static let answerType = "kdeconnect.domo.bluetooth"
    /// Settings › General › Bluetooth.
    nonisolated static let settingKey = "domo_sync_over_bluetooth"

    /// Why a phone can't be reached that way.
    enum Obstacle: String {
        case old, missing, permission, off

        var text: String {
            switch self {
            case .old: "It needs Android 10 or later."
            case .missing: "This phone can't be found over Bluetooth."
            case .permission: "Allow “Nearby devices” for Domo on the phone."
            case .off: "Turn on Bluetooth on the phone."
            }
        }
    }

    let supportedPacketTypes = [BluetoothPlugin.answerType]
    /// Of paired phones that took one.
    private(set) var codes: [String: BluetoothCode] = [:]
    private(set) var obstacles: [String: Obstacle] = [:]
    @ObservationIgnored var onChange: () -> Void = {}
    /// Another address where a phone may be, once it's back in a network.
    @ObservationIgnored var onAddress: (_ deviceId: String, _ host: String) -> Void = { _, _ in }
    @ObservationIgnored private var offered: [String: BluetoothCode] = [:]
    @ObservationIgnored private var connections: [String: DeviceConnection] = [:]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private let defaults: UserDefaults

    init(file: URL = .applicationSupportDirectory.appendingPathComponent("Domo/bluetooth.sealed"), vault: Vault = .shared, defaults: UserDefaults = .standard) {
        (self.file, self.vault, self.defaults) = (file, vault, defaults)
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.settingKey) }

    /// From the last time.
    func load() {
        guard codes.isEmpty, FileManager.default.fileExists(atPath: file.path) else { return }
        let (file, vault) = (self.file, self.vault)
        Task {
            guard let known = try? await Background.run({ Self.read(file, with: vault) }) else { return }
            for (id, code) in known where codes[id] == nil && TrustStore.shared.pairedDevice(for: id) != nil { codes[id] = code }
            onChange()
        }
    }

    nonisolated static func read(_ file: URL, with vault: Vault) -> [String: BluetoothCode] {
        guard let sealed = try? Data(contentsOf: file), let data = vault.open(sealed, about: "bluetooth"),
              let keys = try? JSONDecoder().decode([String: Data].self, from: data) else { return [:] }
        return keys.filter { $0.value.count == BluetoothCode.keyLength }.mapValues(BluetoothCode.init)
    }

    private func keep(_ code: BluetoothCode?, for deviceId: String) {
        guard codes[deviceId] != code else { return }
        codes[deviceId] = code
        let (file, vault, all) = (self.file, self.vault, codes.mapValues(\.key))
        Task {
            try? await Background.run {
                guard !all.isEmpty else { return try FileManager.default.removeItem(at: file) }
                guard let sealed = vault.seal(try JSONEncoder().encode(all), about: "bluetooth") else { return }
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try sealed.write(to: file, options: .atomic)
            }
        }
    }

    // MARK: - With the phone

    func onConnected(connection: DeviceConnection) {
        guard let info = connection.peerDeviceInfo else { return }
        if info.incomingCapabilities.contains(Self.requestType) {
            connections[info.deviceId] = connection
            offer(info.deviceId)
        }
        onChange()
    }

    func onDisconnected(connection: DeviceConnection) {
        // A newer connection may have taken over already.
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection else { return onChange() }
        connections[deviceId] = nil
        onChange()
    }

    /// It was turned on or off in the settings.
    func settingChanged() {
        if !isEnabled { obstacles = [:] }
        connections.keys.forEach(offer)
        onChange()
    }

    private func offer(_ deviceId: String) {
        guard let connection = connections[deviceId] else { return }
        guard isEnabled else {
            // The phone needn't send out anything anymore.
            guard codes[deviceId] != nil else { return }
            connection.send(packet: NetworkPacket(type: Self.requestType, body: ["key": ""]))
            return keep(nil, for: deviceId)
        }
        let code = codes[deviceId] ?? .new()
        offered[deviceId] = code
        connection.send(packet: NetworkPacket(type: Self.requestType, body: ["key": code.key.base64EncodedString()]))
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection,
              TrustStore.shared.pairedDevice(for: deviceId) != nil else { return }
        if connection.detour?.isSlow == true {
            for host in packet.stringArray(for: "addresses").prefix(8) { onAddress(deviceId, host) }
        }
        guard isEnabled, let code = offered[deviceId] else { return }
        let obstacle = packet.string(for: "obstacle").flatMap(Obstacle.init)
        if obstacles[deviceId] != obstacle || codes[deviceId] == nil {
            DomoLog("[Bluetooth] \(connection.peerDeviceInfo?.deviceName ?? "The phone"): \(obstacle?.rawValue ?? "ready")")
        }
        obstacles[deviceId] = obstacle
        keep(code, for: deviceId)
        onChange()
    }

    func forget(_ deviceId: String) {
        offered[deviceId] = nil
        obstacles[deviceId] = nil
        keep(nil, for: deviceId)
        onChange()
    }

    #if DEBUG
    func showDemo(_ code: BluetoothCode?, for deviceId: String) { codes[deviceId] = code }
    #endif
}
