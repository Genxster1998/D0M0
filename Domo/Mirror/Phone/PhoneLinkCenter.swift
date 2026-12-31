//
//  PhoneLinkCenter.swift
//  Domo
//
//  Every phone adb knows or has known. Sorts adb's connections by phone, and
//  finds out which KDE Connect device each phone is.
//

import AppKit
import Foundation
import Network
import Observation

/// A phone as KDE Connect sees it.
nonisolated struct Companion: Equatable, Sendable {
    var id: String
    var name: String
    /// Its address, while a network connects it.
    var host: String?
    var isConnected = false
}

@Observable
final class PhoneLinkCenter {
    static let shared = PhoneLinkCenter()

    enum ADBState: Equatable {
        /// Mirroring is off.
        case off
        /// Every phone does without it so far.
        case unneeded
        case starting, ready, noTool, noServer
    }

    enum Reach: Equatable {
        case connected
        /// Nothing answered.
        case silent
        case refused(String)
    }

    private(set) var adb = ADBState.off
    private(set) var phones: [PhoneLink] = []
    /// Connected, but this Mac isn't allowed in until the phone's owner says so.
    private(set) var unauthorized: [ADBDevice] = []
    /// adb couldn't read its key, so nobody can allow it anything.
    private(set) var isKeyless = false

    /// Called when a phone came or went, for adb or for KDE Connect.
    @ObservationIgnored var onChange: () -> Void = {}

    /// Uses adb over a local network even though it isn't encrypted, if there's
    /// nothing better.
    @ObservationIgnored var allowsPlain: Bool { didSet { if allowsPlain != oldValue { sort() } } }

    @ObservationIgnored let client: ADBClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let adbKey: ADBKey
    @ObservationIgnored private var isRunning = false
    /// Follows adb, once something needs it.
    @ObservationIgnored private var monitor: ADBMonitor?
    /// Seconds that phones get to come in through Shizuku before adb is started
    /// for them. Nil to start it at once.
    @ObservationIgnored private let shizukuFirst: Double?
    @ObservationIgnored private let cables: ADBCables
    @ObservationIgnored private var doubts: Task<Void, Never>?
    @ObservationIgnored private var undecided: Set<String> = []
    @ObservationIgnored private var missing: Task<Void, Never>?
    /// Those of adb, and those that go through Shizuku.
    @ObservationIgnored private var devices: [ADBDevice] = []
    @ObservationIgnored private var fromADB: [ADBDevice] = []
    @ObservationIgnored private var facts: [String: PhoneFacts] = [:]
    @ObservationIgnored private var reading = Set<String>()
    /// Connections that stopped answering, until adb lists them anew.
    @ObservationIgnored private var dead = Set<String>()
    @ObservationIgnored private var companions: [Companion] = []
    @ObservationIgnored private var paths: NWPathMonitor?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    private static let key = "mirror_phones"

    init(client: ADBClient = ADBClient(), defaults: UserDefaults = .standard, adbKey: ADBKey = ADBKey(), allowsPlain: Bool? = nil, shizukuFirst: Double? = 8, cables: ADBCables = ADBCables()) {
        self.shizukuFirst = shizukuFirst
        self.cables = cables
        self.allowsPlain = allowsPlain ?? defaults.bool(forKey: MirrorSettings.plainKey)
        self.client = client
        self.defaults = defaults
        self.adbKey = adbKey
        let known = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([KnownPhone].self, from: $0) } ?? []
        phones = known.map { PhoneLink(known: $0, center: self) }
    }

    // MARK: - Running

    func start() {
        guard !isRunning else { return }
        isRunning = true
        adb = .unneeded
        if shizukuFirst == nil {
            needADB("always")
        } else {
            cables.start { [weak self] in self?.reconsider() }
        }
        renew()
        reconsider()
        seekMissing()

        let paths = NWPathMonitor()
        paths.pathUpdateHandler = { [weak self] _ in
            Background.main { [weak self] in
                self?.phones.forEach { $0.checkNow() }
                self?.seekMissing()
            }
        }
        paths.start(queue: .main)
        self.paths = paths
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.phones.forEach { $0.checkNow() } }
        }
    }

    /// Mirroring was turned off. Leaves adb's server alone, as other apps may use it.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        monitor?.stop()
        monitor = nil
        cables.stop()
        doubts?.cancel()
        doubts = nil
        missing?.cancel()
        missing = nil
        paths?.cancel()
        paths = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        adb = .off
        take([], isKeyless: false)
    }

    /// After adb was installed or its place was chosen.
    func retry() {
        start()
        if let monitor { monitor.retry() } else { needADB("asked for") }
    }

    // MARK: - Whether adb is needed

    /// From now on, for as long as this runs.
    func needADB(_ reason: String) {
        guard isRunning, monitor == nil else { return }
        if shizukuFirst != nil { DomoLog("[ADB] Needed: \(reason)") }
        doubts?.cancel()
        doubts = nil
        adb = .starting
        let monitor = ADBMonitor(client: client, key: adbKey) { [weak self] event in
            Background.main { [weak self] in self?.take(event) }
        }
        self.monitor = monitor
        monitor.start()
    }

    private func hasDoor(_ deviceId: String?) -> Bool {
        deviceId.map { ShizukuDoor.find(ShizukuDoor.serial(for: $0)) != nil } ?? false
    }

    /// Why a phone can't do without adb, and whether that may still change in a moment.
    private var need: (reason: String, isCertain: Bool)? {
        for serial in cables.serials {
            guard let link = phones.first(where: { $0.id == serial }) else { return ("a phone on a cable", true) }
            if !hasDoor(link.known.deviceId) { return ("\(link.name) on a cable", link.known.usesShizuku != true) }
        }
        if let companion = companions.first(where: { $0.isConnected && !hasDoor($0.id) && !undecided.contains($0.id) }) {
            return ("\(companion.name) doesn't offer Shizuku", false)
        }
        return nil
    }

    /// Whether a phone has Shizuku, and only its owner's word is missing.
    func take(isUndecided: Bool, from deviceId: String) {
        guard undecided.contains(deviceId) != isUndecided else { return }
        if isUndecided { undecided.insert(deviceId) } else { undecided.remove(deviceId) }
        reconsider()
    }

    private func reconsider() {
        guard isRunning, monitor == nil, let shizukuFirst else { return }
        guard let need else {
            doubts?.cancel()
            doubts = nil
            return
        }
        if need.isCertain { return needADB(need.reason) }
        guard doubts == nil else { return }
        doubts = Task { [weak self] in
            try? await Task.sleep(for: .seconds(shizukuFirst))
            guard let self, !Task.isCancelled else { return }
            doubts = nil
            if let need = self.need { needADB(need.reason) }
        }
    }

    /// Without KDE Connect there's no Shizuku either. If a phone answers where
    /// adb would be, adb finds the way back to it. Nothing is started for one
    /// that isn't there.
    private func seekMissing() {
        guard isRunning, let shizukuFirst, phones.contains(where: isLost) else {
            missing?.cancel()
            missing = nil
            return
        }
        guard missing == nil else { return }
        missing = Task { [weak self] in
            // Those that never used Shizuku needn't get the time for it.
            for (pause, isForAll) in [(min(shizukuFirst, 1), false), (shizukuFirst * 4, true)] {
                try? await Task.sleep(for: .seconds(pause))
                guard let self, !Task.isCancelled else { return }
                for link in phones where isLost(link) && (isForAll || link.known.usesShizuku == false) {
                    _ = await connect(toBestOf: hosts(for: link))
                }
            }
            if !Task.isCancelled { self?.missing = nil }
        }
    }

    private func isLost(_ link: PhoneLink) -> Bool {
        link.known.deviceId.map(isMissing) != false && !link.isOnline && link.plainRoutes.isEmpty && !link.known.hosts.isEmpty
    }

    /// Waits for it to be up, if it's going to be.
    private func readyADB(_ reason: String) async -> ADBMonitor? {
        needADB(reason)
        let end = Date().addingTimeInterval(10)
        while adb == .starting, Date() < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        return adb == .ready ? monitor : nil
    }

    private func take(_ event: ADBMonitor.Event) {
        guard monitor != nil else { return }
        switch event {
        case .noTool: adb = .noTool
        case .noServer: adb = .noServer
        case .starting:
            adb = .starting
            take([], isKeyless: false)
        case .devices(let list, let isKeyless):
            adb = .ready
            take(list, isKeyless: isKeyless)
        }
    }

    private func take(_ list: [ADBDevice], isKeyless: Bool) {
        fromADB = list
        self.isKeyless = isKeyless
        renew()
    }

    /// The phone's app offers what adb would, or doesn't anymore.
    func take(_ door: ShizukuDoor?, from deviceId: String) {
        let serial = ShizukuDoor.serial(for: deviceId)
        guard ShizukuDoor.find(serial) != door else { return }
        ShizukuDoor.set(door, for: serial)
        dead.remove(serial)
        renew()
        reconsider()
    }

    private func renew() {
        let doors = !isRunning ? [] : ShizukuDoor.serials.map { ADBDevice(serial: $0, state: .ready, model: "", isUSB: false) }
        let list = fromADB + doors
        // A connection adb lists again is a new one.
        let ready = Set(list.filter { $0.state == .ready }.map(\.serial))
        let before = Set(devices.filter { $0.state == .ready }.map(\.serial))
        dead.formIntersection(ready)
        for serial in before.subtracting(ready) { facts[serial] = nil }
        devices = list
        unauthorized = list.filter { $0.state == .unauthorized }
        for device in list where device.state == .ready && facts[device.serial] == nil { read(device.serial) }
        sort()
    }

    /// Asks a new connection which phone it is.
    private func read(_ serial: String) {
        guard reading.insert(serial).inserted else { return }
        Task {
            defer { reading.remove(serial) }
            for attempt in 0..<4 {
                guard devices.contains(where: { $0.serial == serial && $0.state == .ready }) else { return }
                do {
                    let client = self.client
                    facts[serial] = try await Background.run { try PhoneFacts.read(from: serial, adb: client) }
                    sort()
                    return
                } catch {
                    DomoLog("[Mirror] \(serial) didn't say what it is: \(error.localizedDescription)")
                    try? await Task.sleep(for: .seconds(Double(attempt + 1)))
                }
            }
        }
    }

    /// Hands each phone its connections.
    private func sort() {
        var routes: [String: [PhoneRoute]] = [:]
        var newest: [String: PhoneFacts] = [:]
        // Nobody has to guess which device it is that offers Shizuku.
        var owners: [String: String] = [:]
        for device in devices where device.state == .ready && !dead.contains(device.serial) {
            guard let facts = self.facts[device.serial] else { continue }
            routes[facts.serial, default: []].append(PhoneRoute(device, facts: facts))
            newest[facts.serial] = facts
            if let owner = ShizukuDoor.deviceId(in: device.serial) { owners[facts.serial] = owner }
        }
        for (id, facts) in newest where !phones.contains(where: { $0.id == id }) {
            phones.append(PhoneLink(known: KnownPhone(id: id, name: facts.name, model: facts.model), center: self))
        }
        for link in phones {
            if let facts = newest[link.id] {
                var known = link.known
                known.learn(facts, routes: routes[link.id] ?? [])
                if let owner = owners[link.id], known.deviceId != owner {
                    for other in phones where other.known.deviceId == owner { other.known.deviceId = nil }
                    known.deviceId = owner
                }
                if owners[link.id] != nil { known.usesShizuku = true } else if known.usesShizuku == nil { known.usesShizuku = false }
                link.known = known
            }
            link.update(routes: routes[link.id] ?? [], facts: newest[link.id], allowsPlain: allowsPlain)
        }
        match()
        save()
        onChange()
    }

    /// A connection that no longer answers. adb would keep listing it, and
    /// refuse to connect anew, until it noticed by itself.
    func drop(_ serial: String) {
        dead.insert(serial)
        if let deviceId = ShizukuDoor.deviceId(in: serial) { DomoService.shared.doubt(deviceId) }
        let isNetwork = ShizukuDoor.deviceId(in: serial) == nil && devices.contains { $0.serial == serial && !$0.isUSB }
        let client = self.client
        Task {
            if isNetwork {
                try? await Background.run { client.disconnect(from: serial) }
            } else {
                // A cable can't be redialled, and Shizuku needs no dialling.
                // Give it another chance in a bit.
                try? await Task.sleep(for: .seconds(4))
                dead.remove(serial)
                sort()
            }
        }
        sort()
    }

    // MARK: - Reaching out

    /// What keeps adb out of a phone that it found.
    var obstacle: String? {
        if unauthorized.isEmpty { return nil }
        return isKeyless ? "adb can't read its key in ~/.android" : "Unlock the phone and allow this Mac"
    }

    /// Where to look for a phone, best first.
    func hosts(for link: PhoneLink) -> [PhoneHost] {
        var hosts = link.known.hosts
        if let host = companions.first(where: { $0.id == link.known.deviceId })?.host {
            hosts.insert(PhoneHost(ip: host, port: hosts.first?.port ?? PhoneHost.defaultPort, kind: RouteKind(host: host)), at: 0)
        }
        var seen = Set<String>()
        return hosts.filter { seen.insert($0.address).inserted }
    }

    func connect(toBestOf hosts: [PhoneHost]) async -> Reach {
        guard isRunning, !hosts.isEmpty else { return .silent }
        // The key may be there by now.
        if isKeyless, let monitor { _ = try? await Background.run { monitor.replaceServer() } }
        // No use in starting adb for a phone that isn't there.
        guard let host = await PhoneProbe.best(of: hosts), let monitor = await readyADB("a phone answers at its port") else { return .silent }
        let address = host.address
        let isStale = devices.contains { $0.serial == address && $0.state == .offline } || dead.contains(address)
        let client = self.client
        // They would lose their phone.
        let hasWindows = !MirrorCenter.shared.windows.isEmpty
        do {
            try await Background.run {
                if isStale { client.disconnect(from: address) }
                let replacements = monitor.replacements
                do {
                    try client.connect(to: address)
                } catch {
                    // A phone turns away a server that has no key. The next one is no stranger to it.
                    monitor.replaceServer()
                    guard monitor.replacements > replacements || !hasWindows && ADBMonitor.isBlocked(error) && monitor.replaceBlockedServer() else { throw error }
                    try client.connect(to: address)
                }
            }
            return .connected
        } catch {
            return .refused(error.localizedDescription)
        }
    }

    /// What adb has a device under, after a quick try to reach it.
    func serial(for deviceId: String) async -> String? {
        guard let link = link(for: deviceId) else { return nil }
        // Best first, and Shizuku is the last of them.
        func known() -> String? { link.route?.serial }
        if known() == nil, await connect(toBestOf: hosts(for: link)) == .connected {
            // It shows up once it said who it is.
            for _ in 0..<30 where known() == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        return known()
    }

    /// First contact with a KDE Connect device that adb doesn't know yet.
    func reach(_ deviceId: String) async -> Reach {
        guard let host = companions.first(where: { $0.id == deviceId })?.host else { return .silent }
        return await connect(toBestOf: [PhoneHost(ip: host, kind: RouteKind(host: host))])
    }

    // MARK: - Who is who

    func update(companions new: [Companion]) {
        guard new != companions else { return }
        companions = new
        match()
        save()
        for link in phones where !link.isOnline { link.checkNow() }
        onChange()
        reconsider()
        seekMissing()
    }

    /// Paired, and not connected right now.
    func isMissing(_ deviceId: String) -> Bool { companions.contains { $0.id == deviceId && !$0.isConnected } }

    func link(for deviceId: String?) -> PhoneLink? {
        guard let deviceId else { return nil }
        return phones.first { $0.known.deviceId == deviceId }
    }

    /// Phones that aren't known to be any KDE Connect device.
    var unmatched: [PhoneLink] {
        phones.filter { link in link.isOnline && !companions.contains { $0.id == link.known.deviceId } }
    }

    /// The owner says which device a phone is.
    func assign(_ link: PhoneLink, to deviceId: String) {
        for other in phones where other.known.deviceId == deviceId { other.known.deviceId = nil }
        link.known.deviceId = deviceId
        save()
        onChange()
    }

    func forget(_ link: PhoneLink) {
        phones.removeAll { $0 === link }
        save()
        onChange()
    }

    private func match() {
        for link in phones where link.isOnline || !link.plainRoutes.isEmpty {
            if companions.contains(where: { $0.id == link.known.deviceId }) { continue }
            let free = companions.filter { companion in !phones.contains { $0.known.deviceId == companion.id } }
            if let match = Self.match(free, name: link.name, addresses: Set((link.facts?.addresses ?? []).map(\.ip))) {
                DomoLog("[Mirror] \(link.name) is the KDE Connect device \(match.name)")
                link.known.deviceId = match.id
            }
        }
    }

    /// The same address is proof; the same name is enough when only one has it.
    nonisolated static func match(_ companions: [Companion], name: String, addresses: Set<String>) -> Companion? {
        if let same = companions.first(where: { $0.host.map(addresses.contains) ?? false }) { return same }
        let named = companions.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return named.count == 1 ? named.first : nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(phones.map(\.known)) { defaults.set(data, forKey: Self.key) }
    }
}

#if DEBUG
extension PhoneLinkCenter {
    /// Pretend phones, for screenshots and design work.
    func showDemo(_ links: [PhoneLink], adb state: ADBState = .ready) {
        adb = state
        phones = links
    }
}
#endif
