//
//  PhoneLink.swift
//  Domo
//
//  One phone, whichever way it is connected. While something uses the phone (a
//  mirror window, the Screen section) its link watches the connection, and
//  looks for the phone at every address it has had when the connection is gone.
//

import Foundation
import Observation

/// What is remembered about a phone between launches.
nonisolated struct KnownPhone: Codable, Equatable, Sendable {
    /// The hardware's serial number.
    let id: String
    var name: String
    var model: String
    /// The KDE Connect device this phone is.
    var deviceId: String?
    /// Where adb may find it, best first.
    var hosts: [PhoneHost] = []
    var lastSeen = Date()
    /// It has let this Mac in through Shizuku, so adb is only its spare way.
    var usesShizuku: Bool?

    /// Adds what the phone says its addresses are now. Old ones stay for a
    /// while: a phone has another address on every network it visits.
    mutating func learn(_ facts: PhoneFacts, routes: [PhoneRoute], now: Date = Date()) {
        name = facts.name
        model = facts.model
        lastSeen = now
        var port = PhoneHost.defaultPort
        for route in routes where route.host != nil {
            if let end = route.serial.split(separator: ":").last, let used = Int(end) { port = used }
        }
        let current = facts.addresses.compactMap { address in
            RouteKind(interface: address.interface, ip: address.ip).map { PhoneHost(ip: address.ip, port: port, kind: $0) }
        }
        let older = hosts.filter { host in !current.contains { $0.ip == host.ip } }
        hosts = Array((current + older).prefix(8)).sorted { $0.kind < $1.kind }
    }
}

@Observable
final class PhoneLink: Identifiable {
    let id: String
    var known: KnownPhone
    /// Read when the phone connected; nil while it hasn't since launch.
    private(set) var facts: PhoneFacts?
    /// Working connections, best first.
    private(set) var routes: [PhoneRoute] = []
    /// Working ones that aren't used, since others could read along. They only
    /// serve to find the phone, and to start Shizuku.
    private(set) var plainRoutes: [PhoneRoute] = []
    private(set) var isSearching = false
    /// Round trip to the phone and back, while something uses it.
    private(set) var latency: TimeInterval?
    /// Why the last try to reach it failed, when the phone gave a reason.
    private(set) var problem: String?
    /// Nobody answered when it was looked for last.
    private(set) var isOutOfReach = false
    /// Its encoders, once somebody asked for them.
    private(set) var encoders: PhoneEncoders?

    /// Keeps it awake for its apps in this Mac's windows.
    @ObservationIgnored private(set) lazy var waker = PhoneWaker(link: self, client: center.client)

    /// The switches from its quick settings.
    @ObservationIgnored private(set) lazy var quick = QuickSettings(link: self, client: center.client)

    @ObservationIgnored private let center: PhoneLinkCenter
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var heartbeat: Heartbeat?
    @ObservationIgnored private var search: Task<Void, Never>?
    /// Who waits for a connection.
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// Made up for screenshots, so there is nothing to look for.
    @ObservationIgnored private var isDemo = false

    init(known: KnownPhone, center: PhoneLinkCenter) {
        id = known.id
        self.known = known
        self.center = center
    }

    var name: String { known.name.isEmpty ? known.model : known.name }
    var route: PhoneRoute? { routes.first }
    var isOnline: Bool { !routes.isEmpty }
    /// Connected, or likely to be in a moment: that only happens once something
    /// needs it.
    var isWithinReach: Bool { isOnline || !isOutOfReach && !center.hosts(for: self).isEmpty }

    // MARK: - In use

    /// Counts who needs the phone. The first one starts looking for it, and
    /// nothing runs on the phone once the last one is gone.
    func hold() {
        users += 1
        if users == 1 { watch() }
    }

    func release() {
        users -= 1
        guard users == 0 else { return }
        heartbeat?.stop()
        heartbeat = nil
        latency = nil
        search?.cancel()
        search = nil
        isSearching = false
    }

    var isInUse: Bool { users > 0 }

    /// Keeps it connected as long as the task runs.
    func keep() async {
        hold()
        defer { release() }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Whether it's connected, or gets there in time.
    func connects(within seconds: Double) async -> Bool {
        if isOnline { return true }
        hold()
        defer { release() }
        let end = Date().addingTimeInterval(seconds)
        while !isOnline, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        return isOnline
    }

    static let onlyPlain = "Only found over Wi-Fi without encryption. Allow Domo in Shizuku, use Tailscale or a cable, or turn on unencrypted adb in Settings."

    func update(routes all: [PhoneRoute], facts newFacts: PhoneFacts?, allowsPlain: Bool = true) {
        if let newFacts, newFacts != facts { facts = newFacts }
        let sorted = all.filter { allowsPlain || !$0.isPlain }
            .sorted { $0.isBetter(than: $1) || !$1.isBetter(than: $0) && $0.serial < $1.serial }
        let unused = allowsPlain ? [] : all.filter(\.isPlain)
        if unused != plainRoutes { plainRoutes = unused }
        if sorted.isEmpty, !unused.isEmpty {
            problem = Self.onlyPlain
            isOutOfReach = true
        } else if problem == Self.onlyPlain {
            problem = nil
        }
        guard sorted != routes else { return }
        routes = sorted
        if let route { DomoLog("[Mirror] \(name): \(route.kind.title) (\(sorted.count) connection\(sorted.count == 1 ? "" : "s"))") }
        if isOnline {
            problem = nil
            isOutOfReach = false
            waiting.values.forEach { $0.resume() }
            waiting = [:]
        }
        watch()
    }

    /// Brings the heartbeat or the search in line with where things stand.
    private func watch() {
        guard isInUse, !isDemo else { return }
        guard let route else {
            heartbeat?.stop()
            heartbeat = nil
            latency = nil
            startSearch()
            return
        }
        search?.cancel()
        search = nil
        isSearching = false
        guard heartbeat?.serial != route.serial else { return }
        heartbeat?.stop()
        let beat = Heartbeat(serial: route.serial, patience: route.network == .tailscale ? 9 : 5, client: center.client)
        heartbeat = beat
        beat.start(onBeat: { [weak self] time in
            Background.main { [weak self] in self?.beat(time, from: beat) }
        }, onLost: { [weak self] in
            Background.main { [weak self] in self?.lost(beat) }
        })
    }

    private func beat(_ time: TimeInterval, from beat: Heartbeat) {
        guard beat === heartbeat else { return }
        // Smoothed, as a single slow answer says little.
        latency = latency.map { $0 * 0.6 + time * 0.4 } ?? time
    }

    private func lost(_ beat: Heartbeat) {
        guard beat === heartbeat else { return }
        DomoLog("[Mirror] \(name) stopped answering over \(route?.kind.title ?? "adb")")
        heartbeat = nil
        latency = nil
        center.drop(beat.serial)
    }

    // MARK: - Looking for it

    private func startSearch() {
        guard search == nil else { return }
        isSearching = true
        search = Task { [weak self] in
            var pause = 1.0
            while !Task.isCancelled {
                guard let self, self.isInUse, !self.isOnline else { return }
                await self.look()
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 1.6, 15)
            }
        }
    }

    private func look() async {
        // Connected there already, and that doesn't help.
        let hosts = center.hosts(for: self).filter { plainRoutes.isEmpty || $0.kind != .local }
        guard plainRoutes.isEmpty || !hosts.isEmpty else { return }
        let reach = await center.connect(toBestOf: hosts)
        guard !isOnline, plainRoutes.isEmpty else { return }
        switch reach {
        case .connected: break
        // Without adb, nobody has asked the phone yet.
        case .silent: isOutOfReach = center.adb != .starting
        case .refused(let reason):
            problem = reason
            isOutOfReach = true
        }
    }

    /// The network changed or the Mac woke up: what was true may not be now.
    func checkNow() {
        isOutOfReach = false
        heartbeat?.check()
        guard isInUse, !isOnline else { return }
        search?.cancel()
        search = nil
        startSearch()
    }

    /// Waits until the phone can be reached. Nil when cancelled.
    func nextRoute() async -> PhoneRoute? {
        while !Task.isCancelled {
            if let route { return route }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    if Task.isCancelled { continuation.resume() } else { waiting[id] = continuation }
                }
            } onCancel: {
                Background.main { [weak self] in self?.waiting.removeValue(forKey: id)?.resume() }
            }
        }
        return nil
    }

    // MARK: - Commands

    /// Who may read along with a command.
    enum Privacy {
        /// Whoever the owner of this Mac has allowed to.
        case usual
        /// Nobody, whatever is allowed otherwise.
        case secret
        /// Everybody, as nothing in it is private.
        case open
    }

    /// Bluetooth, while nothing better leads to it. Encrypted like Shizuku's other connections.
    private var spare: String? {
        guard let serial = known.deviceId.map(ShizukuDoor.serial), ShizukuDoor.find(serial)?.isSlow == true else { return nil }
        return serial
    }

    /// Whether short commands get through.
    var takesCommands: Bool { isOnline || spare != nil }

    /// Runs a short command on the phone, also over Bluetooth.
    func runShort(_ command: String, input: String? = nil, _ privacy: Privacy = .usual, timeout: TimeInterval = 20) async throws -> ShellResult {
        guard !isOnline, let spare else { return try await run(command, input: input, privacy, timeout: timeout) }
        let client = center.client
        return try await Background.run { try client.run(command, on: spare, input: input, timeout: timeout) }
    }

    /// Runs a command on the phone over its best connection.
    @discardableResult
    func run(_ command: String, input: String? = nil, _ privacy: Privacy = .usual, timeout: TimeInterval = 20) async throws -> ShellResult {
        guard let route = route ?? (privacy == .open ? plainRoutes.first : nil) else { throw ADBFailure.refused("\(name) isn't connected.") }
        try check(privacy, on: route)
        let serial = route.serial
        let client = center.client
        return try await Background.run { try client.run(command, on: serial, input: input, timeout: timeout) }
    }

    /// Throws if a short command like that can't be run right now.
    func check(_ privacy: Privacy) throws {
        if !isOnline, spare != nil { return }
        guard let route else { throw ADBFailure.refused("\(name) isn't connected.") }
        try check(privacy, on: route)
    }

    private func check(_ privacy: Privacy, on route: PhoneRoute) throws {
        guard privacy != .secret || !route.isPlain else {
            throw ADBFailure.refused("\(name) is only connected over Wi-Fi without encryption, and Domo never sends a PIN that way. Allow Domo in Shizuku on the phone, or use Tailscale or a cable.")
        }
    }

    /// The same as root. The phone may ask its owner the first time.
    @discardableResult
    func runAsRoot(_ command: String, timeout: TimeInterval = 20) async throws -> ShellResult {
        try await run("su -c \(ADBClient.quote(command))", timeout: timeout)
    }

    func readEncoders() async {
        guard encoders == nil, !isDemo, let serial = route?.serial else { return }
        let client = center.client
        encoders = try? await Background.run { try ScrcpyServer.encoders(on: serial, adb: client) }
    }

    func powerReport() async throws -> PowerReport? {
        PowerReport.parse(try await run(PowerReport.command, timeout: 4).text)
    }

    /// Does nothing when it's asleep already, unlike the power button.
    func putToSleep() async throws { try await run("input keyevent KEYCODE_SLEEP", timeout: 4) }

    enum Wireless { case forGood, untilRestart }

    /// Lets adb in over the network. With root it stays on when the phone
    /// restarts. Either way adb starts anew on the phone, so every connection
    /// to it is gone for a moment.
    func turnOnWireless() async throws -> Wireless {
        guard let serial = route?.serial else { throw ADBFailure.refused("\(name) isn't connected.") }
        let port = PhoneHost.defaultPort
        let settings = "setprop persist.adb.tcp.port \(port); setprop service.adb.tcp.port \(port); getprop persist.adb.tcp.port"
        // Its owner may have to find the phone first, to allow root.
        if let answer = try? await runAsRoot(settings, timeout: 40).text, answer.trimmingCharacters(in: .whitespacesAndNewlines) == "\(port)" {
            // Never answers, as its own connection ends with it.
            _ = try? await runAsRoot("setprop ctl.restart adbd", timeout: 4)
            return .forGood
        }
        let client = center.client
        try await Background.run { try client.listenOnNetwork(port: port, on: serial) }
        return .untilRestart
    }
}

#if DEBUG
extension PhoneLink {
    /// A pretend connection, for screenshots and design work.
    func showDemo(_ facts: PhoneFacts, routes: [PhoneRoute], latency: TimeInterval?, encoders: PhoneEncoders? = nil) {
        isDemo = true
        self.encoders = encoders
        self.facts = facts
        self.routes = routes
        self.latency = latency
    }
}
#endif
