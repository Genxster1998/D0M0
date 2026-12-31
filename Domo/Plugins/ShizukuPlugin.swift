//
//  ShizukuPlugin.swift
//  Domo
//
//  Asks Domo for Android for the rights that adb has. The phone's owner allows
//  this Mac once, and can end it at any time. From then on the phone tells
//  where its door is whenever it's connected.
//

import Foundation
import Observation

/// Where a phone stands with that.
struct ShizukuState: Equatable {
    enum Helper: String {
        case ready
        /// Domo for Android may not use Shizuku yet.
        case denied
        case stopped, missing
    }

    var isAllowed = false
    /// The owner said no, and has to change it on the phone.
    var isRefused = false
    /// The phone may show notifications, so it can ask.
    var canAsk = true
    var helper = Helper.ready
    var port: UInt16?

    init(isAllowed: Bool = false, isRefused: Bool = false, canAsk: Bool = true, helper: Helper = .ready, port: UInt16? = nil) {
        (self.isAllowed, self.isRefused, self.canAsk, self.helper, self.port) = (isAllowed, isRefused, canAsk, helper, port)
    }

    init(_ packet: NetworkPacket) {
        self.init(isAllowed: packet.bool(for: "isAllowed", default: false), isRefused: packet.bool(for: "isRefused", default: false),
                  canAsk: packet.bool(for: "canAsk", default: true),
                  helper: packet.string(for: "shizuku").flatMap(Helper.init) ?? .stopped,
                  port: UInt16(exactly: packet.int64(for: "port")).flatMap { $0 == 0 ? nil : $0 })
    }

    /// The way that Shizuku documents, for a computer with adb.
    static let start = "apk=$(pm path moe.shizuku.privileged.api | head -n 1); [ -n \"$apk\" ] && $(dirname \"${apk#package:}\")/lib/*/libshizuku.so"

    /// What's to be done, and by whom.
    var advice: String {
        switch helper {
        case .missing: "Install Shizuku on the phone and start it."
        case .stopped: "Open Shizuku on the phone and start it."
        case _ where isRefused: "This Mac was turned away. To allow it, open this Mac in Domo on the phone, then Plugin settings. Tap the words “Full control”, not the switch, and turn on “Allow this computer”."
        case _ where !isAllowed && !canAsk: "Open this Mac in Domo on the phone, then Plugin settings. Tap the words “Full control”, not the switch, and turn on “Allow this computer”."
        case _ where !isAllowed: "Works over the same connection as everything else. The phone asks you once."
        case .denied: "Allow Domo in Shizuku on the phone."
        case .ready: port == nil ? "The phone is getting ready." : "Connecting…"
        }
    }

    /// Whether the phone would show something when asked.
    var isWorthAsking: Bool {
        guard helper == .ready || helper == .denied else { return false }
        return isAllowed ? helper == .denied : !isRefused && canAsk
    }
}

@Observable
final class ShizukuPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.control.request"
    nonisolated static let stateType = "kdeconnect.domo.control"

    let supportedPacketTypes = [ShizukuPlugin.stateType]
    /// Of connected phones that know what this is.
    private(set) var states: [String: ShizukuState] = [:]
    /// Where the question is on the phone's screen, or was.
    private(set) var asked: Set<String> = []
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
        asked.remove(deviceId)
        PhoneLinkCenter.shared.take(isUndecided: false, from: deviceId)
        PhoneLinkCenter.shared.take(nil, from: deviceId)
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, connections[deviceId] === connection,
              let phone = TrustStore.shared.pairedDevice(for: deviceId) else { return }
        let state = ShizukuState(packet)
        if states[deviceId] != state { DomoLog("[Shizuku] \(phone.deviceName): \(state.helper.rawValue), \(state.isAllowed ? "allowed" : "not allowed")") }
        states[deviceId] = state
        if !state.isWorthAsking { asked.remove(deviceId) }
        PhoneLinkCenter.shared.take(isUndecided: state.isWorthAsking || connection.detour?.isSlow == true, from: deviceId)
        startAgain(deviceId, state)
        DomoService.shared.hotspotPlugin.controlChanged(deviceId, isAllowed: state.isAllowed, isReady: state.helper == .ready)
        // Through a cable's detour only KDE Connect's own port can be reached,
        // and adb is there anyway.
        let isSlow = connection.detour?.isSlow == true
        guard let own = state.port, connection.detour == nil || isSlow, let port = isSlow ? connection.detour?.port(to: own) : own, !phone.certificateFingerprint.isEmpty,
              let identity = DeviceIdentity.shared.createSecIdentityProtocol() else {
            return PhoneLinkCenter.shared.take(nil, from: deviceId)
        }
        PhoneLinkCenter.shared.take(ShizukuDoor(host: connection.host, port: port, isSlow: isSlow, fingerprint: phone.certificateFingerprint, identity: identity),
                                    from: deviceId)
    }

    /// Phones where that was tried since Shizuku last ran.
    @ObservationIgnored private var started: Set<String> = []

    /// After a reboot, or when the phone ended it, adb can start Shizuku. It
    /// has the same rights, and the owner has allowed both.
    private func startAgain(_ deviceId: String, _ state: ShizukuState) {
        if state.helper == .ready { started.remove(deviceId) }
        guard state.helper == .stopped, state.isAllowed, !isSlow(deviceId), started.insert(deviceId).inserted else { return }
        Task {
            // It may be about to start by itself.
            try? await Task.sleep(for: .seconds(20))
            guard states[deviceId]?.helper == .stopped, let link = PhoneLinkCenter.shared.link(for: deviceId) else {
                // The next word from the phone is another chance.
                started.remove(deviceId)
                return
            }
            if link.plainRoutes.isEmpty, await !link.connects(within: 10), link.plainRoutes.isEmpty {
                started.remove(deviceId)
                return
            }
            do {
                // Then there's an encrypted way to everything else.
                let result = try await link.run(ShizukuState.start, .open, timeout: 20)
                DomoLog("[Shizuku] Started it on \(link.name) over adb (\(result.status))")
            } catch {
                DomoLog("[Shizuku] Couldn't start it on \(link.name): \(error.localizedDescription)")
            }
        }
    }

    /// False for a phone that isn't connected. Replaced in tests.
    @ObservationIgnored lazy var sendQuestion: (String) -> Bool = { [unowned self] deviceId in
        guard let connection = connections[deviceId] else { return false }
        DomoLog("[Shizuku] Asking \(connection.peerDeviceInfo?.deviceName ?? "the phone") to let this Mac in")
        connection.send(packet: NetworkPacket(type: Self.requestType, body: ["ask": true]))
        return true
    }

    /// Has the phone ask its owner.
    func ask(_ deviceId: String) {
        if sendQuestion(deviceId) { asked.insert(deviceId) }
    }

    /// The same for somebody who wants to use the phone right now, if there's
    /// no other way to it.
    func askIfNeeded(for link: PhoneLink) {
        guard !link.isOnline, let deviceId = link.known.deviceId, states[deviceId]?.isWorthAsking == true else { return }
        Task {
            // Over adb it may be there in a moment.
            if link.known.usesShizuku != true, await link.connects(within: 5) { return }
            guard !link.isOnline, states[deviceId]?.isWorthAsking == true else { return }
            ask(deviceId)
        }
    }

    /// Whether only Bluetooth leads to it.
    func isSlow(_ deviceId: String) -> Bool { connections[deviceId]?.detour?.isSlow == true }

    /// Why a phone can't even be unlocked.
    func obstacle(for link: PhoneLink) -> String {
        guard let deviceId = link.known.deviceId, isSlow(deviceId) else {
            return request(for: link) ?? "\(link.name) can't be reached. This needs Shizuku with full control allowed on the phone, or adb."
        }
        guard let state = states[deviceId] else { return "This needs Shizuku and Domo for Android on \(link.name)." }
        if state.isWorthAsking { return "Look at \(link.name), and allow this Mac there. Then try again." }
        return state.helper == .ready && state.isAllowed ? "\(link.name) doesn't answer over Bluetooth. Try again, or turn on its Wi-Fi." : state.advice
    }

    /// What the owner has to do on a phone that only opens that way.
    func request(for link: PhoneLink) -> String? {
        guard !link.isOnline, let deviceId = link.known.deviceId, let state = states[deviceId] else { return nil }
        if isSlow(deviceId) { return "\(link.name) is only connected over Bluetooth. This needs Wi-Fi, Tailscale or a cable." }
        if state.isWorthAsking, asked.contains(deviceId) { return "Look at \(link.name), and allow this Mac there." }
        guard link.known.usesShizuku == true, state.helper != .ready || !state.isAllowed else { return nil }
        return state.isWorthAsking ? "\(link.name) hasn't allowed this Mac yet." : state.advice
    }

    #if DEBUG
    func showDemo(_ state: ShizukuState?, for deviceId: String) { states[deviceId] = state }
    #endif
}
