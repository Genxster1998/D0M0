//
//  CallControlPlugin.swift
//  Domo
//
//  Calls through KDE Connect. Its regular Android app can't do that, but the
//  one with Shizuku that goes with Domo can, once it's allowed to manage
//  calls. It says so by itself after connecting.
//

import Foundation
import Observation

@Observable
final class CallControlPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let type = "kdeconnect.callcontrol"
    nonisolated static let requestType = "kdeconnect.callcontrol.request"

    let supportedPacketTypes = [CallControlPlugin.type]

    /// The phones that would do it.
    private(set) var ready: Set<String> = []
    /// Questions without an answer yet, by their number.
    @ObservationIgnored private var waiting: [String: (deviceId: String, answer: CheckedContinuation<String?, Never>)] = [:]

    func onConnected(connection: DeviceConnection) {}

    func onDisconnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        forget(deviceId)
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        take(packet, from: deviceId)
    }

    func forget(_ deviceId: String) {
        ready.remove(deviceId)
        for id in waiting.filter({ $0.value.deviceId == deviceId }).keys { finish(id, with: nil) }
    }

    func take(_ packet: NetworkPacket, from deviceId: String) {
        if let id = packet.string(for: "requestId") {
            guard waiting[id]?.deviceId == deviceId else { return }
            finish(id, with: packet.string(for: "result") ?? "failed")
        } else if packet.bool(for: "canControl", default: false) {
            ready.insert(deviceId)
        } else {
            ready.remove(deviceId)
        }
    }

    /// What the phone made of it: "done", "late", "busy" or "failed". Nil if it
    /// can't do this, or doesn't answer.
    func ask(_ action: String, number: String? = nil, of deviceId: String, patience: Double = 5,
             send: (NetworkPacket) -> Void = { _ in }) async -> String? {
        guard ready.contains(deviceId) else { return nil }
        let id = UUID().uuidString
        var body: [String: Any] = ["requestId": id, "action": action]
        if let number { body["phoneNumber"] = number }
        return await withCheckedContinuation { answer in
            waiting[id] = (deviceId, answer)
            send(NetworkPacket(type: Self.requestType, body: body))
            Task {
                try? await Task.sleep(for: .seconds(patience))
                finish(id, with: nil)
            }
        }
    }

    private func finish(_ id: String, with result: String?) { waiting.removeValue(forKey: id)?.answer.resume(returning: result) }
}
