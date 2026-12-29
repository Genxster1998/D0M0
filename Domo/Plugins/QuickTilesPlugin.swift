//
//  QuickTilesPlugin.swift
//  Domo
//
//  Domo for Android tells how its quick settings are whenever one changes, so
//  nobody has to keep asking. It turns on the flashlight by itself, and the
//  others through Shizuku once its owner allowed this Mac to control it.
//

import Foundation
import Observation

@Observable
final class QuickTilesPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.tiles.request"
    nonisolated static let stateType = "kdeconnect.domo.tiles"

    let supportedPacketTypes = [QuickTilesPlugin.stateType]
    /// Of connected phones that tell.
    private(set) var states: [String: [QuickTile: Bool]] = [:]
    @ObservationIgnored private var refused: [String: QuickTile] = [:]
    @ObservationIgnored private var connections: [String: DeviceConnection] = [:]

    func onConnected(connection: DeviceConnection) {
        guard let info = connection.peerDeviceInfo, info.incomingCapabilities.contains(Self.requestType) else { return }
        connections[info.deviceId] = connection
        connection.send(packet: NetworkPacket(type: Self.requestType))
    }

    func onDisconnected(connection: DeviceConnection) {
        // A newer connection may have taken over already.
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection else { return }
        connections[deviceId] = nil
        states[deviceId] = nil
        QuietSync.shared.phone(deviceId, isQuiet: nil)
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection,
              TrustStore.shared.pairedDevice(for: deviceId) != nil else { return }
        let new = Self.read(packet)
        if states[deviceId] != new { states[deviceId] = new }
        if let isQuiet = new[.dnd] { QuietSync.shared.phone(deviceId, isQuiet: isQuiet) }
        if let tile = packet.string(for: "failed").flatMap(QuickTile.init) { refused[deviceId] = tile }
    }

    static func read(_ packet: NetworkPacket) -> [QuickTile: Bool] {
        var states: [QuickTile: Bool] = [:]
        for (name, value) in packet.object(for: "states") ?? [:] {
            if let tile = QuickTile(rawValue: name), let isOn = value as? Bool { states[tile] = isOn }
        }
        return states
    }

    enum Outcome { case done, refused, silent }

    /// Returns once the phone says that it happened, or that it didn't.
    func set(_ tile: QuickTile, to isOn: Bool, on deviceId: String, within seconds: Double) async -> Outcome {
        refused[deviceId] = nil
        connections[deviceId]?.send(packet: NetworkPacket(type: Self.requestType, body: ["tile": tile.rawValue, "isOn": isOn]))
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled {
            if states[deviceId]?[tile] == isOn { return .done }
            if refused[deviceId] == tile { return .refused }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return .silent
    }

    #if DEBUG
    func showDemo(_ new: [QuickTile: Bool]?, for deviceId: String) { states[deviceId] = new }
    #endif
}
