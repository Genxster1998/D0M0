//
//  BluetoothRecovery.swift
//  Domo
//
//  Connects KDE Connect over Bluetooth while no network leads to a phone.
//  Networks go on being tried, and take over.
//
//  The phone sends its number only once it has lost this Mac, and knows at once
//  when it leaves a network. So this Mac also listens for phones that seem to be
//  connected: it would find out by itself only after most of a minute.
//

import AppKit
import Foundation

final class BluetoothRecovery {
    static let shared = BluetoothRecovery()

    /// Seconds that networks get first. They usually do it.
    private static let patience = 1.5

    private let radio = BluetoothRadio()
    private var search: Task<Void, Never>?
    private var missing: [String: BluetoothCode] = [:]
    /// Phones in a network, and since when.
    private var present: [String: (code: BluetoothCode, since: Date)] = [:]
    /// Phones that are being connected.
    private var busy: Set<String> = []
    private var wakeObserver: NSObjectProtocol?
    private var plugin: BluetoothPlugin { DomoService.shared.bluetoothPlugin }

    func start() {
        plugin.onChange = { [weak self] in self?.update() }
        plugin.onAddress = { deviceId, host in DomoService.shared.didFindDevice(deviceId: deviceId, host: host) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookNow() }
        }
        plugin.load()
        update()
    }

    /// A phone came or went.
    func update() {
        let service = DomoService.shared, old = present
        var away: [String: BluetoothCode] = [:]
        present = [:]
        for (id, code) in plugin.isEnabled ? plugin.codes : [:] where TrustStore.shared.pairedDevice(for: id) != nil {
            let obstacle = plugin.obstacles[id]
            if let connection = service.connectedDevices[id] {
                if connection.detour == nil, obstacle == nil { present[id] = (code, old[id]?.since ?? Date()) }
            } else if obstacle == nil || obstacle == .off {
                away[id] = code
            }
        }
        let isNew = !away.keys.allSatisfy { missing[$0] != nil }
        missing = away
        if missing.isEmpty, present.isEmpty { stop() } else if isNew || search == nil { lookNow() }
    }

    /// Doesn't wait for the next look.
    func lookNow() {
        guard !missing.isEmpty || !present.isEmpty else { return }
        stop()
        search = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.patience))
            var turn = 0
            while let self, !Task.isCancelled {
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                let (look, pause) = Self.rhythm(turn: turn, isMissing: !missing.isEmpty, isPresent: !present.isEmpty, isIdle: idle > 120)
                scan()
                try? await Task.sleep(for: .seconds(look))
                guard !Task.isCancelled else { return }
                radio.rest()
                try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause / 5))
                turn += 1
            }
        }
    }

    /// Seconds to listen, and to rest after it. A phone sends ten times a
    /// second at first, and each second after that.
    nonisolated static func rhythm(turn: Int, isMissing: Bool, isPresent: Bool, isIdle: Bool) -> (look: Double, pause: Double) {
        let watching = (look: 1.2, pause: isIdle ? 10.0 : 2.3)
        guard isMissing else { return watching }
        let pauses = [1.0, 1, 2, 4, 8, 15, 30], pause = pauses[min(turn, pauses.count - 1)]
        guard isPresent else { return (6, pause) }
        return (turn < 4 ? 6 : watching.look, min(pause, watching.pause))
    }

    private func stop() {
        search?.cancel()
        search = nil
        radio.rest()
    }

    private func scan() {
        var owners: [UUID: String] = [:]
        for (id, code) in missing.merging(present.mapValues(\.code), uniquingKeysWith: { first, _ in first }) where !busy.contains(id) {
            for beacon in code.beacons() { owners[beacon] = id }
        }
        guard !owners.isEmpty else { return }
        radio.look(for: Array(owners.keys)) { found in
            Background.main { [weak self] in
                guard let self, let id = owners[found.beacon] else { return }
                connect(id, found)
            }
        }
    }

    private func connect(_ deviceId: String, _ found: BluetoothRadio.Found) {
        let service = DomoService.shared
        // It may take the phone a moment to stop sending once it's back.
        if let since = present[deviceId]?.since, -since.timeIntervalSinceNow < 3 { return }
        guard let code = missing[deviceId] ?? present[deviceId]?.code, busy.insert(deviceId).inserted else { return }
        let hasLeft = present[deviceId] != nil
        DomoLog("[Bluetooth] Found \(TrustStore.shared.pairedDevice(for: deviceId)?.deviceName ?? deviceId)\(hasLeft ? ", which has left the network" : "")")
        let radio = radio
        Task {
            if hasLeft {
                service.connectedDevices[deviceId]?.disconnect()
                for _ in 0..<20 where service.connectedDevices[deviceId] != nil { try? await Task.sleep(for: .seconds(0.05)) }
            }
            let detour = BluetoothDetour(code: code, channel: { try radio.channel(to: found) }, onEnd: { radio.leave(found) })
            if let port = detour.port(to: 0) { service.connect(to: deviceId, host: "127.0.0.1", port: Int(port), detour: detour) }
            // By then it's connected, or it's worth another try.
            for _ in 0..<40 where service.isConnecting(to: deviceId) { try? await Task.sleep(for: .seconds(0.5)) }
            busy.remove(deviceId)
            if missing[deviceId] != nil { lookNow() }
        }
    }
}
