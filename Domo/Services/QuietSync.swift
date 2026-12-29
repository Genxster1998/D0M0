//
//  QuietSync.swift
//  Domo
//
//  Do Not Disturb on the phone and on the Mac. While the phone wants quiet, its
//  notifications come without a banner here. That needs nothing. macOS lets
//  only its Shortcuts app switch Do Not Disturb or tell about it, so keeping
//  both in step takes shortcuts that the Mac's owner makes once.
//

import Foundation
import Observation

/// What follows from a change, on this Mac or on one of the phones.
nonisolated struct QuietSteps {
    enum Step: Equatable, Sendable {
        case mac(Bool)
        case phone(String, Bool)
    }

    /// As far as anybody has told.
    private(set) var mac: Bool?
    private var phones: [String: Bool] = [:]

    mutating func macChanged(to isOn: Bool) -> [Step] {
        guard mac != isOn else { return [] }
        mac = isOn
        return others(than: isOn)
    }

    mutating func phoneChanged(_ id: String, to isOn: Bool) -> [Step] {
        let old = phones.updateValue(isOn, forKey: id)
        // Nobody changed anything on a phone that just connected.
        guard let old, old != isOn else { return [] }
        guard mac != isOn else { return [] }
        mac = isOn
        return [.mac(isOn)] + others(than: isOn)
    }

    mutating func phoneLeft(_ id: String) { phones[id] = nil }

    /// It didn't work, so it's anybody's guess.
    mutating func macRefused() { mac = nil }

    private func others(than isOn: Bool) -> [Step] {
        phones.filter { $0.value != isOn }.keys.sorted().map { .phone($0, isOn) }
    }
}

@Observable
final class QuietSync {
    static let shared = QuietSync()

    static let mutesKey = "domo_quiet_with_phone"
    static let syncKey = "domo_quiet_in_step"
    static let shortcutOn = "Domo Quiet On", shortcutOff = "Domo Quiet Off"
    static let linkOn = "domo://quiet/on", linkOff = "domo://quiet/off"

    /// The two shortcuts, as the Shortcuts app has them. Nil until looked.
    private(set) var hasShortcuts: Bool?
    @ObservationIgnored private var steps = QuietSteps()
    /// A shortcut of ours sets off the automation that tells us about it.
    @ObservationIgnored private var running = 0
    @ObservationIgnored private var lastRun = Date.distantPast
    @ObservationIgnored private let queue = DispatchQueue(label: "domo.quiet", qos: .userInitiated)

    private var isInStep: Bool { UserDefaults.standard.bool(forKey: Self.syncKey) }

    /// Whether a phone's notifications come without a banner.
    static func mutes(_ states: [QuickTile: Bool]?) -> Bool {
        UserDefaults.standard.object(forKey: mutesKey) as? Bool ?? true && states?[.dnd] == true
    }

    func phone(_ id: String, isQuiet: Bool?) {
        guard let isQuiet else { return steps.phoneLeft(id) }
        let wanted = steps.phoneChanged(id, to: isQuiet)
        if isInStep { wanted.forEach(carryOut) }
    }

    /// From the automations in Shortcuts. Links come from anywhere, but only
    /// count for those who turned this on.
    func macChanged(to isQuiet: Bool) {
        guard isInStep, running == 0, Date().timeIntervalSince(lastRun) > 4 else { return }
        steps.macChanged(to: isQuiet).forEach(carryOut)
    }

    private func carryOut(_ step: QuietSteps.Step) {
        switch step {
        case .phone(let id, let isOn):
            Task { _ = await DomoService.shared.quickTilesPlugin.set(.dnd, to: isOn, on: id, within: 14) }
        case .mac(let isOn):
            running += 1
            queue.async {
                let status = Self.shortcuts(["run", isOn ? Self.shortcutOn : Self.shortcutOff]).status
                Background.main {
                    self.running -= 1
                    self.lastRun = Date()
                    guard status != 0 else { return }
                    DomoLog("[QuietSync] The shortcut for Do Not Disturb didn't run (\(status))")
                    self.steps.macRefused()
                    self.look()
                }
            }
        }
    }

    func look() {
        guard !DomoApp.isTesting else { return }
        queue.async {
            let names = Set(Self.shortcuts(["list"]).output.split(separator: "\n").map(String.init))
            let has = names.isSuperset(of: [Self.shortcutOn, Self.shortcutOff])
            Background.main { self.hasShortcuts = has }
        }
    }

    nonisolated private static func shortcuts(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, "") }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}
