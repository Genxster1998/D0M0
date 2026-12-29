//
//  InstantHotspot.swift
//  Domo
//
//  This Mac goes online with a phone's hotspot, which nobody has to turn on:
//  the phone does that when it's told, over the connection that's there or, on
//  the road, over Bluetooth.
//

import AppKit
import CoreBluetooth
import CoreLocation
import CoreWLAN
import Observation

@Observable
final class InstantHotspot {
    static let shared = InstantHotspot()

    enum Phase: Equatable {
        case asking, looking, joining, online
        case failed(String)

        var isBusy: Bool { self == .asking || self == .looking || self == .joining }

        var text: String {
            switch self {
            case .asking: "Turning on its hotspot…"
            case .looking: "Looking for its hotspot…"
            case .joining: "Joining its hotspot…"
            case .online: "On its hotspot"
            case .failed(let why): why
            }
        }
    }

    private(set) var phases: [String: Phase] = [:]
    private var plugin: HotspotPlugin { DomoService.shared.hotspotPlugin }

    /// Whether there's a way to turn it on right now.
    func canStart(_ deviceId: String) -> Bool {
        guard let access = plugin.access[deviceId] else { return false }
        return plugin.isConnected(deviceId) || access.listens && !access.calls.isEmpty
    }

    /// Whether to show it: a connected phone can still be asked for it.
    func isOffered(_ deviceId: String) -> Bool { canStart(deviceId) || plugin.isConnected(deviceId) }

    /// What's missing on a connected phone. Has it ask its owner, if it can.
    private func askFirst(_ deviceId: String) -> String? {
        let control = DomoService.shared.shizukuPlugin
        guard plugin.isConnected(deviceId), let state = control.states[deviceId], !(state.isAllowed && state.helper == .ready) else { return nil }
        guard state.isWorthAsking else { return state.advice }
        control.ask(deviceId)
        return "Allow it on the phone, then try again."
    }

    func start(_ deviceId: String) {
        guard !phases.values.contains(where: \.isBusy) else { return }
        if let missing = askFirst(deviceId) {
            phases[deviceId] = .failed(missing)
            Task {
                try? await Task.sleep(for: .seconds(15))
                if phases[deviceId] == .failed(missing) { phases[deviceId] = nil }
            }
            return
        }
        phases[deviceId] = .asking
        Task {
            let end: Phase
            do {
                try await join(deviceId)
                end = .online
            } catch {
                end = .failed(error.localizedDescription)
                DomoLog("[Hotspot] \(error.localizedDescription)")
            }
            phases[deviceId] = end
            if end == .online { DomoService.shared.refreshDiscovery() }
            try? await Task.sleep(for: .seconds(end == .online ? 5 : 12))
            if phases[deviceId] == end { phases[deviceId] = nil }
        }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// How long to wait for the hotspot to show up. A phone in somebody's
    /// pocket looks for calls every few seconds only.
    private static let patience: TimeInterval = 50

    private func join(_ deviceId: String) async throws {
        var beacon: HotspotBeacon?, call: UUID?
        defer { beacon?.stop() }
        // While this Mac is still online, and before the phone does anything.
        let mayJoin = await NetworkNames().ask()
        if plugin.isConnected(deviceId) {
            guard await plugin.turnOn(deviceId) != false else { throw Failure("The phone couldn't turn on its hotspot.") }
        } else {
            guard let next = plugin.access[deviceId]?.calls.first else { throw Failure("Connect the phone once, so that it knows this Mac's calls.") }
            let new = HotspotBeacon()
            try await new.send(next)
            (beacon, call) = (new, next)
        }
        // Just told, if the phone is connected.
        guard let access = plugin.access[deviceId] else { throw Failure("The phone didn't tell the name of its hotspot.") }
        phases[deviceId] = .looking
        let end = Date().addingTimeInterval(Self.patience)
        var wasFound = false
        while !wasFound, Date() < end {
            wasFound = try await Background.run { try HotspotRadio.isThere(access.name) }
            if !wasFound { try? await Task.sleep(for: .seconds(1)) }
        }
        beacon?.stop()
        guard wasFound else {
            if let call { plugin.setAside(call, on: deviceId) }
            throw Failure(call == nil ? "This Mac doesn't find the hotspot." : "The phone didn't answer. Is it near, with Bluetooth and Shizuku on?")
        }
        if let call { plugin.used(call, on: deviceId) }
        guard mayJoin else {
            throw Failure("It's on. Choose it in the Wi-Fi menu, or allow Domo in System Settings › Privacy & Security › Location Services.")
        }
        phases[deviceId] = .joining
        do {
            try await Background.run { try HotspotRadio.join(access.name, password: access.password) }
        } catch {
            DomoLog("[Hotspot] macOS didn't join: \(error)")
            throw Failure("macOS didn't join. Choose the hotspot in the Wi-Fi menu.")
        }
        DomoLog("[Hotspot] Joined \(TrustStore.shared.pairedDevice(for: deviceId)?.deviceName ?? "a phone")'s hotspot")
    }

    #if DEBUG
    func showDemo(_ phase: Phase?, for deviceId: String) { phases[deviceId] = phase }
    #endif
}

/// macOS tells the names of networks only to apps that may know the location,
/// and can't join one for an app that doesn't know its name.
private final class NetworkNames: NSObject, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var answer: CheckedContinuation<Bool, Never>?

    /// macOS asks the first time. No answer within a minute counts as no.
    func ask() async -> Bool {
        let late = Task {
            try await Task.sleep(for: .seconds(60))
            finish(false)
        }
        defer { late.cancel() }
        return await withCheckedContinuation { waiting in
            answer = waiting
            let manager = CLLocationManager()
            self.manager = manager
            manager.delegate = self
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { look() }
        }
    }

    private func look() {
        guard let status = manager?.authorizationStatus, status != .notDetermined else { return }
        finish(status == .authorizedAlways || status == .authorized)
    }

    private func finish(_ isAllowed: Bool) {
        answer?.resume(returning: isAllowed)
        answer = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { look() }
    }
}

/// This Mac's Wi-Fi. Looking for a name that's known needs no permission,
/// joining does.
private nonisolated enum HotspotRadio {
    private static func radio() throws -> CWInterface {
        guard let radio = CWWiFiClient.shared().interface() else { throw InstantHotspot.Failure("This Mac has no Wi-Fi.") }
        if !radio.powerOn() { try radio.setPower(true) }
        return radio
    }

    private static func find(_ name: String) throws -> CWNetwork? {
        let radio = try radio()
        // It's busy now and then.
        return (try? radio.scanForNetworks(withSSID: Data(name.utf8)))?.max { $0.rssiValue < $1.rssiValue }
    }

    static func isThere(_ name: String) throws -> Bool { try find(name) != nil }

    static func join(_ name: String, password: String) throws {
        for attempt in 0..<3 {
            // It may be on already: macOS rejoins those it knows.
            if try radio().ssid() == name { return }
            guard let network = try find(name) else { continue }
            // Trying without a name only drops the Wi-Fi that's there.
            guard network.ssid != nil else { throw InstantHotspot.Failure("macOS keeps the network's name to itself.") }
            do {
                return try radio().associate(to: network, password: password.isEmpty ? nil : password)
            } catch where attempt < 2 {
                // A hotspot that has only just started may not be ready.
                Thread.sleep(forTimeInterval: 1.5)
            }
        }
        throw InstantHotspot.Failure("The hotspot is gone again.")
    }
}

/// Sends out a call over Bluetooth until it's told to stop.
private final class HotspotBeacon: NSObject, CBPeripheralManagerDelegate {
    private var manager: CBPeripheralManager?
    private var isOn: CheckedContinuation<CBManagerState, Never>?

    /// macOS asks the first time whether Domo may use Bluetooth.
    func send(_ call: UUID) async throws {
        let state = await withCheckedContinuation { waiting in
            isOn = waiting
            manager = CBPeripheralManager(delegate: self, queue: .main)
        }
        switch state {
        case .poweredOn: manager?.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [CBUUID(nsuuid: call)]])
        case .unauthorized: throw InstantHotspot.Failure("Allow Domo in System Settings › Privacy & Security › Bluetooth.")
        case .poweredOff: throw InstantHotspot.Failure("Turn on Bluetooth on this Mac, so that the phone hears it.")
        default: throw InstantHotspot.Failure("Bluetooth doesn't work on this Mac right now.")
        }
    }

    func stop() {
        manager?.stopAdvertising()
        manager = nil
    }

    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let state = peripheral.state
        MainActor.assumeIsolated {
            guard state != .unknown, state != .resetting else { return }
            isOn?.resume(returning: state)
            isOn = nil
        }
    }
}
