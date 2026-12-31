//
//  PhoneFacts.swift
//  Domo
//
//  What a phone says about itself over adb, read in one go. The hardware's
//  serial number ties together its USB, Wi-Fi and Tailscale connections, which
//  adb lists as separate devices.
//

import Foundation

nonisolated struct PhoneFacts: Equatable, Sendable {
    nonisolated struct Address: Hashable, Sendable {
        var interface: String
        var ip: String
    }

    var serial = ""
    /// The name set on the phone, which KDE Connect starts out with too.
    var name = ""
    var model = ""
    var android = 0
    var width = 0
    var height = 0
    var density = 0
    var addresses: [Address] = []
    /// adb over the network stays on when the phone restarts.
    var keepsWirelessOn = false
    /// Where Android's own wireless debugging listens, which encrypts. The
    /// older kind of adb over a network doesn't.
    var encryptedPort: Int?
    /// Apps on a display of their own can't be used while the phone sleeps. Up
    /// to Android 12, and again since a later release of 16, that display is
    /// off. In between it stays on, but touches may go nowhere, as on Xiaomi's
    /// Android 14.
    var appsNeedPhoneAwake = false

    private static let mark = "@@"

    static let command = [
        "serial": "getprop ro.serialno; getprop ro.boot.serialno",
        "name": "settings get global device_name",
        "model": "getprop ro.product.model",
        "android": "getprop ro.build.version.sdk",
        "size": "wm size",
        "density": "wm density",
        "port": "getprop persist.adb.tcp.port",
        "tls": "getprop service.adb.tls.port",
        "sleep": "[ \"$(getprop ro.build.version.sdk)\" -lt 36 ] || dumpsys display 2>/dev/null | grep -m1 separate_timeouts:",
        "addresses": "ip -o -4 addr show",
    ].map { "echo \(mark)\($0.key); \($0.value)" }.joined(separator: "; ")

    static func read(from serial: String, adb: ADBClient) throws -> PhoneFacts {
        let text = try adb.shell(command, on: serial, timeout: 10).text
        guard let facts = parse(text) else { throw ADBFailure.commandFailed("The phone didn't say what it is.") }
        return facts
    }

    static func parse(_ text: String) -> PhoneFacts? {
        var sections: [String: [String]] = [:]
        var section = ""
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix(mark) {
                section = String(line.dropFirst(mark.count))
            } else {
                sections[section, default: []].append(line)
            }
        }
        func first(_ name: String) -> String? {
            sections[name]?.first { !$0.isEmpty && $0 != "null" && $0 != "unknown" }
        }
        // An override, when there is one, comes after the physical value.
        func last(_ name: String) -> [Int] {
            (sections[name]?.last ?? "").matches(of: #/\d+/#).compactMap { Int($0.output) }
        }
        guard let serial = first("serial") else { return nil }

        var facts = PhoneFacts()
        facts.serial = serial
        facts.model = first("model") ?? ""
        facts.name = first("name") ?? facts.model
        facts.android = first("android").flatMap { Int($0) } ?? 0
        let size = last("size")
        if size.count == 2 { (facts.width, facts.height) = (size[0], size[1]) }
        facts.density = last("density").first ?? 0
        facts.keepsWirelessOn = first("port").flatMap { Int($0) }.map { $0 > 0 } ?? false
        facts.encryptedPort = first("tls").flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        // "separate_timeouts:      true (def:true)"
        facts.appsNeedPhoneAwake = (1..<36).contains(facts.android) || first("sleep")?.contains(#/separate_timeouts:\s*true/#) ?? false
        // "12: wlan0    inet 192.168.1.20/24 brd …"
        facts.addresses = (sections["addresses"] ?? []).compactMap { line in
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let at = words.firstIndex(of: "inet"), at > 0, at + 1 < words.count,
                  let ip = words[at + 1].split(separator: "/").first else { return nil }
            return Address(interface: String(words[at - 1]), ip: String(ip))
        }
        return facts
    }
}

/// A way to reach a phone, from best to worst.
nonisolated enum RouteKind: Int, Codable, CaseIterable, Comparable, Sendable {
    case usb, usbNetwork, local, tailscale
    /// Not adb at all, see `ShizukuDoor`.
    case shizuku

    /// The local network comes last, as adb usually doesn't encrypt there.
    static func < (a: RouteKind, b: RouteKind) -> Bool { a.rank < b.rank }
    private var rank: Int { self == .local ? 9 : rawValue }

    var title: String {
        switch self {
        case .usb: "USB"
        case .usbNetwork: "USB network"
        case .local: "Local network"
        case .tailscale: "Tailscale"
        case .shizuku: "Shizuku"
        }
    }

    var symbol: String {
        switch self {
        case .usb, .usbNetwork: "cable.connector"
        case .local: "wifi"
        case .tailscale: "point.3.connected.trianglepath.dotted"
        case .shizuku: "lock.iphone"
        }
    }

    /// How to reach one of the phone's own addresses; nil when a Mac can't,
    /// such as over the mobile network.
    init?(interface: String, ip: String) {
        func isOne(of prefixes: String...) -> Bool { prefixes.contains { interface.hasPrefix($0) } }
        if isOne(of: "usb", "rndis", "ncm") {
            self = .usbNetwork
        } else if isOne(of: "tailscale", "tun") {
            guard Self.isTailscale(ip) else { return nil }
            self = .tailscale
        } else if isOne(of: "wlan", "swlan", "p2p", "ap", "softap", "wifi", "eth", "br") {
            self = .local
        } else {
            return nil
        }
    }

    init(host: String) { self = Self.isTailscale(host) || host.hasSuffix(".ts.net") ? .tailscale : .local }

    /// Tailscale gives every device an address in 100.64.0.0/10.
    static func isTailscale(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }
}

/// An address adb may answer on.
nonisolated struct PhoneHost: Codable, Hashable, Sendable {
    static let defaultPort = 5555

    var ip: String
    var port = PhoneHost.defaultPort
    var kind: RouteKind

    var address: String { "\(ip):\(port)" }

    /// From "192.168.1.20" or "192.168.1.20:5555", as someone types it.
    init?(typed text: String) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), !parts[0].isEmpty, !parts[0].contains(" ") else { return nil }
        if parts.count == 2 {
            guard let number = UInt16(parts[1]), number > 0 else { return nil }
            port = Int(number)
        }
        ip = String(parts[0])
        kind = RouteKind(host: ip)
    }

    init(ip: String, port: Int = PhoneHost.defaultPort, kind: RouteKind) {
        self.ip = ip
        self.port = port
        self.kind = kind
    }
}

/// A connection to a phone right now.
nonisolated struct PhoneRoute: Hashable, Sendable {
    let serial: String
    let kind: RouteKind
    /// What carries it, which says how fast it may be.
    let network: RouteKind
    /// Others on the same network could read along: adb asks who's there, but
    /// doesn't encrypt.
    let isPlain: Bool

    init(serial: String, kind: RouteKind, network: RouteKind? = nil, isPlain: Bool? = nil) {
        self.isPlain = isPlain ?? (kind == .local)
        self.serial = serial
        self.kind = kind
        self.network = network ?? kind
    }

    init(_ device: ADBDevice, facts: PhoneFacts) {
        if ShizukuDoor.deviceId(in: device.serial) != nil {
            let network = ShizukuDoor.find(device.serial).map { RouteKind(host: $0.host) }
            self.init(serial: device.serial, kind: .shizuku, network: network ?? .local)
        } else {
            let kind = Self.kind(of: device, facts: facts)
            self.init(serial: device.serial, kind: kind, isPlain: kind == .local && !Self.isEncrypted(device, facts))
        }
    }

    private static func isEncrypted(_ device: ADBDevice, _ facts: PhoneFacts) -> Bool {
        guard let host = device.host else { return !device.serial.contains("._adb._tcp") }
        if host == "127.0.0.1" || host == "localhost" { return true }
        return facts.encryptedPort.map { device.serial.hasSuffix(":\($0)") } ?? false
    }

    /// Not encrypted is worse than anything else. Shizuku comes first: it goes
    /// where KDE Connect goes, and needs neither adb nor its key on this Mac.
    func isBetter(than other: PhoneRoute) -> Bool {
        if isPlain != other.isPlain { return !isPlain }
        if (kind == .shizuku) != (other.kind == .shizuku) { return kind == .shizuku }
        return kind.rawValue < other.kind.rawValue
    }

    private static func kind(of device: ADBDevice, facts: PhoneFacts) -> RouteKind {
        if device.isUSB {
            return .usb
        } else if let host = device.host {
            let interface = facts.addresses.first { $0.ip == host }?.interface
            return interface.flatMap { RouteKind(interface: $0, ip: host) } ?? RouteKind(host: host)
        } else {
            return .local   // found by Android's own wireless debugging
        }
    }

    /// The phone's address, when a network leads to it.
    var host: String? { kind == .usb || kind == .shizuku ? nil : ADBDevice.host(in: serial) }
}

nonisolated enum PhoneProbe {
    /// The best of these addresses whose adb answers. Tries all at once and
    /// doesn't wait for worse ones.
    static func best(of hosts: [PhoneHost]) async -> PhoneHost? {
        let answers = AsyncStream<(PhoneHost, Bool)> { continuation in
            let group = DispatchGroup()
            for host in hosts {
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    let patience = host.kind == .tailscale ? 3.0 : 1.5
                    let socket = try? ByteSocket.connect(host: host.ip, port: UInt16(clamping: host.port), timeout: patience)
                    socket?.close()
                    continuation.yield((host, socket != nil))
                }
            }
            group.notify(queue: .global()) { continuation.finish() }
        }
        var waiting = Set(hosts)
        var found: PhoneHost?
        for await (host, isOpen) in answers {
            waiting.remove(host)
            if isOpen, found.map({ host.kind < $0.kind }) ?? true { found = host }
            if let found, !waiting.contains(where: { $0.kind < found.kind }) { break }
        }
        return found
    }
}
