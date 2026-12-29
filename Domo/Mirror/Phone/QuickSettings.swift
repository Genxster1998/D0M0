//
//  QuickSettings.swift
//  Domo
//
//  The switches from a phone's quick settings, without root. Domo for Android
//  tells about them and switches them itself. Over adb, what runs on the phone
//  is in Resources/quick-tiles.txt and, for the light, phone/Torch.java.
//

import Foundation
import Observation

nonisolated enum QuickTile: String, CaseIterable, Identifiable, Sendable {
    case flashlight, dnd, wifi, data, hotspot, bluetooth, rotate, dark, saver, location, airplane, nfc

    var id: Self { self }

    var title: String {
        switch self {
        case .flashlight: "Flashlight"
        case .dnd: "Do Not Disturb"
        case .wifi: "Wi-Fi"
        case .data: "Mobile Data"
        case .hotspot: "Hotspot"
        case .bluetooth: "Bluetooth"
        case .rotate: "Auto-Rotate"
        case .dark: "Dark Mode"
        case .saver: "Battery Saver"
        case .location: "Location"
        case .airplane: "Airplane Mode"
        case .nfc: "NFC"
        }
    }

    /// Under the symbol, where there's little room.
    var shortTitle: String {
        switch self {
        case .flashlight: "Light"
        case .dnd: "DND"
        case .data: "Data"
        case .rotate: "Rotate"
        case .dark: "Dark"
        case .saver: "Saver"
        case .airplane: "Airplane"
        default: title
        }
    }

    func symbol(isOn: Bool) -> String {
        switch self {
        case .flashlight: isOn ? "flashlight.on.fill" : "flashlight.off.fill"
        case .dnd: isOn ? "moon.fill" : "moon"
        case .wifi: isOn ? "wifi" : "wifi.slash"
        case .data: "antenna.radiowaves.left.and.right"
        case .hotspot: "personalhotspot"
        case .bluetooth: "dot.radiowaves.right"
        case .rotate: "rectangle.portrait.rotate"
        case .dark: "circle.lefthalf.filled"
        case .saver: "leaf"
        case .location: isOn ? "location.fill" : "location"
        case .airplane: "airplane"
        case .nfc: "wave.3.right"
        }
    }

    /// Whether the phone, or whoever is online through it, may be gone after
    /// that. Only a cable is safe from it.
    func mayCutOff(turningOn isOn: Bool, over route: RouteKind?) -> Bool {
        guard route != .usb else { return false }
        return switch self {
        case .wifi, .data: !isOn
        case .airplane: isOn
        // The phone's Wi-Fi may start over with it.
        case .hotspot: true
        default: false
        }
    }

    // MARK: - On the phone

    private static let script: String? = Bundle.main.url(forResource: "quick-tiles", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// The program with what to do in front of it. Nil if the app came without.
    static func command(_ words: String...) -> String? { script.map { "set -- \(words.joined(separator: " "))\n\($0)" } }

    /// "wifi=on" in a line of its own for each thing that the phone can switch.
    static func parse(_ text: String) -> [QuickTile: Bool] {
        var states: [QuickTile: Bool] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let tile = QuickTile(rawValue: parts[0]), ["on", "off"].contains(parts[1]) else { continue }
            states[tile] = parts[1] == "on"
        }
        return states
    }
}

@Observable
final class QuickSettings {
    /// What the phone can switch, and how that is right now.
    var states: [QuickTile: Bool] { told ?? asked }
    /// From Domo for Android, which tells every change.
    private var told: [QuickTile: Bool]? { link.known.deviceId.flatMap { DomoService.shared.quickTilesPlugin.states[$0] } }
    /// Over adb.
    private var asked: [QuickTile: Bool] = [:]
    /// On their way to the phone.
    private(set) var waiting: Set<QuickTile> = []
    /// Why the last one didn't work, for a moment.
    private(set) var problem: String?

    @ObservationIgnored private unowned let link: PhoneLink
    @ObservationIgnored private let client: ADBClient
    @ObservationIgnored private var light: PhoneTorch?
    @ObservationIgnored private var isDemo = false

    init(link: PhoneLink, client: ADBClient) {
        self.link = link
        self.client = client
    }

    /// Whether the phone does this by itself, without adb.
    private func isDirect(_ tile: QuickTile) -> Bool {
        guard told != nil, let deviceId = link.known.deviceId else { return false }
        if tile == .flashlight { return true }
        guard let control = DomoService.shared.shizukuPlugin.states[deviceId] else { return false }
        return control.isAllowed && control.helper == .ready
    }

    func canSwitch(_ tile: QuickTile) -> Bool { link.isOnline || isDirect(tile) }

    /// Looks every few seconds, as they're switched on the phone too.
    func follow() async {
        while !Task.isCancelled {
            // Nobody looks while the window is covered.
            if link.isInUse { await refresh() }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    func refresh() async {
        guard !isDemo, told == nil, link.isOnline, waiting.isEmpty, let command = QuickTile.command("state") else { return }
        guard let text = try? await link.run(command, timeout: 8).text, waiting.isEmpty else { return }
        take(QuickTile.parse(text))
    }

    private func take(_ new: [QuickTile: Bool]) {
        guard !new.isEmpty else { return }
        var new = new
        if new[.flashlight] != nil { new[.flashlight] = light != nil }
        if new != asked { asked = new }
    }

    func toggle(_ tile: QuickTile) async {
        guard let isOn = states[tile], waiting.isEmpty else { return }
        waiting.insert(tile)
        problem = nil
        defer { waiting.remove(tile) }
        do {
            if isDirect(tile), let deviceId = link.known.deviceId {
                await setDirectly(tile, to: !isOn, on: deviceId)
            } else if tile == .flashlight {
                try await setLight(!isOn)
            } else {
                try await set(tile, to: !isOn)
            }
        } catch {
            complain(error.localizedDescription)
        }
    }

    private func setDirectly(_ tile: QuickTile, to isOn: Bool, on deviceId: String) async {
        // The phone tries for up to twelve seconds.
        let outcome = await DomoService.shared.quickTilesPlugin.set(tile, to: isOn, on: deviceId, within: 14)
        // Without a connection, nobody is left to say that it worked.
        if outcome == .done || outcome == .silent && told == nil { return }
        complain(tile == .flashlight ? "\(link.name) couldn't turn on its light. Its camera may be in use." : refusal(tile, isOn))
    }

    private func refusal(_ tile: QuickTile, _ isOn: Bool) -> String { "\(link.name) didn't turn \(isOn ? "on" : "off") \(tile.title)." }

    private func set(_ tile: QuickTile, to isOn: Bool) async throws {
        guard let command = QuickTile.command(tile.rawValue, isOn ? "on" : "off") else { throw ScrcpyFailure.missingFromApp }
        let cutsOff = tile.mayCutOff(turningOn: isOn, over: link.route?.network)
        do {
            take(QuickTile.parse(try await link.run(command, timeout: cutsOff ? 14 : 20).text))
        } catch {
            // Then nobody is left to say that it worked.
            guard cutsOff else { throw error }
            asked[tile] = isOn
            return
        }
        if asked[tile] != isOn { complain(refusal(tile, isOn)) }
    }

    private func setLight(_ isOn: Bool) async throws {
        guard isOn else {
            light?.close()
            light = nil
            asked[.flashlight] = false
            return
        }
        guard let serial = link.route?.serial else { throw ADBFailure.refused("\(link.name) isn't connected.") }
        let client = self.client
        let new = try await Background.run { try PhoneTorch.light(on: serial, adb: client) }
        light = new
        asked[.flashlight] = true
        new.follow { [weak self] in
            Background.main { [weak self] in
                guard let self, self.light === new else { return }
                self.light = nil
                self.asked[.flashlight] = false
            }
        }
    }

    private func complain(_ text: String) {
        problem = text
        Task {
            try? await Task.sleep(for: .seconds(6))
            if problem == text { problem = nil }
        }
    }

    #if DEBUG
    /// Made up, for screenshots and design work.
    func showDemo(_ states: [QuickTile: Bool]) {
        isDemo = true
        asked = states
    }
    #endif
}

/// The phone's flashlight, for as long as this is open. Android turns it off
/// when the program that asked for it ends.
nonisolated final class PhoneTorch: Sendable {
    /// Seconds between signs of life. The phone waits for about three of them.
    private static let pulse = 10.0
    private let shell: ShellStream

    private init(_ shell: ShellStream) { self.shell = shell }

    /// Blocks until the light is on.
    static func light(on serial: String, adb: ADBClient) throws -> PhoneTorch {
        guard let program = AndroidIcons.program else { throw ScrcpyFailure.missingFromApp }
        return try program.installing(on: serial, adb: adb) {
            let shell = ShellStream(try adb.open("shell,v2,raw:\(command(with: program))", on: serial))
            do {
                shell.socket.setReadTimeout(8)
                try waitForLight(shell)
                shell.socket.setReadTimeout(nil)
                return PhoneTorch(shell)
            } catch {
                shell.close()
                throw error
            }
        }
    }

    static func command(with program: PhoneProgram) -> String {
        "\(program.check)export CLASSPATH=\(program.path); exec app_process / domo.Torch"
    }

    private static func waitForLight(_ shell: ShellStream) throws {
        var complaint = ""
        while let packet = try shell.next() {
            switch packet {
            case .output(let data):
                if String(decoding: data, as: UTF8.self).contains("on") { return }
            case .errors(let data): complaint += String(decoding: data, as: UTF8.self)
            case .exit(let status):
                if status == PhoneProgram.isMissing { throw ScrcpyFailure.notInstalled }
                // The last one of these is about its own end.
                let reason = [3, 4].contains(status) ? complaint.trimmingCharacters(in: .whitespacesAndNewlines) : ""
                throw ADBFailure.commandFailed(reason.isEmpty ? "The phone couldn't turn on its light." : reason)
            }
        }
        throw SocketFailure.closed
    }

    func follow(onEnd: @escaping @Sendable () -> Void) {
        Background.thread("phone.light") { [shell] in
            while let packet = try? shell.next() {
                if case .exit = packet { break }
            }
            shell.close()
            onEnd()
        }
        Background.thread("phone.light.pulse") { [shell] in
            while (try? shell.write("\n")) != nil { Thread.sleep(forTimeInterval: Self.pulse) }
        }
    }

    func close() { shell.close() }
}
