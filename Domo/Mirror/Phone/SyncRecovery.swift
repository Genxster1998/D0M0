//
//  SyncRecovery.swift
//  Domo
//
//  Sometimes adb reaches a phone that KDE Connect doesn't: at an address that
//  discovery hasn't tried, or over a USB cable with no network at all. This
//  tells discovery the address, and leads KDE Connect through the cable.
//

import Foundation

final class SyncRecovery {
    static let shared = SyncRecovery(
        center: .shared,
        announce: { deviceId, host in DomoService.shared.didFindDevice(deviceId: deviceId, host: host) },
        connect: { deviceId, port, detour in
            DomoService.shared.connect(to: deviceId, host: "127.0.0.1", port: Int(port), detour: detour)
        })

    /// Settings › General › USB.
    static let cableKey = "domo_sync_over_usb"

    private struct Attempt {
        let routes: [PhoneRoute]
        let task: Task<Void, Never>
    }

    private let center: PhoneLinkCenter
    private let defaults: UserDefaults
    /// Seconds that KDE Connect's own ways get first. They usually do it.
    private let patience: Double
    private let announce: (_ deviceId: String, _ host: String) -> Void
    private let connect: (_ deviceId: String, _ port: UInt16, _ detour: Detour) -> Void
    private var attempts: [String: Attempt] = [:]

    init(center: PhoneLinkCenter, defaults: UserDefaults = .standard, patience: Double = 5,
         announce: @escaping (_ deviceId: String, _ host: String) -> Void,
         connect: @escaping (_ deviceId: String, _ port: UInt16, _ detour: Detour) -> Void) {
        self.center = center
        self.defaults = defaults
        self.patience = patience
        self.announce = announce
        self.connect = connect
    }

    func start() {
        center.onChange = { [weak self] in self?.update() }
        update()
    }

    private var usesCable: Bool { defaults.object(forKey: Self.cableKey) as? Bool ?? true }

    /// Starts on phones that went missing, and leaves alone those that are
    /// back. New connections of a phone start it over.
    func update() {
        var missing: [String: [PhoneRoute]] = [:]
        for link in center.phones {
            guard let deviceId = link.known.deviceId, center.isMissing(deviceId) else { continue }
            // KDE Connect encrypts by itself, wherever it goes.
            let routes = (link.routes + link.plainRoutes).filter { $0.kind != .usb || usesCable }
            if !routes.isEmpty { missing[deviceId] = routes }
        }
        for (deviceId, attempt) in attempts where missing[deviceId] != attempt.routes {
            attempt.task.cancel()
            attempts[deviceId] = nil
        }
        for (deviceId, routes) in missing where attempts[deviceId] == nil {
            let task = Task { [weak self] in
                guard let self else { return }
                await recover(deviceId, over: routes)
            }
            attempts[deviceId] = Attempt(routes: routes, task: task)
        }
    }

    private func recover(_ deviceId: String, over routes: [PhoneRoute]) async {
        try? await Task.sleep(for: .seconds(patience))
        guard !Task.isCancelled else { return }
        for host in routes.compactMap(\.host) {
            DomoLog("[Sync] KDE Connect doesn't have \(deviceId), and adb does: trying \(host)")
            announce(deviceId, host)
        }

        guard let cable = routes.first(where: { $0.kind == .usb }) else { return }
        // KDE Connect may not be running on the phone yet.
        var pause = patience
        while !Task.isCancelled {
            DomoLog("[Sync] Connecting to \(deviceId) over its USB cable")
            let detour = ADBDetour(client: center.client, serial: cable.serial)
            if let port = detour.port(to: UDPDiscoveryService.defaultPort) { connect(deviceId, port, detour) }
            pause = min(pause * 2, 60)
            try? await Task.sleep(for: .seconds(pause))
        }
    }
}
