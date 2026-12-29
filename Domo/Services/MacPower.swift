//
//  MacPower.swift
//  Domo
//
//  This Mac's energy: phone windows rest while it sleeps, it doesn't doze off
//  in the middle of a recording or a file, its display stays on while the
//  phone plays a film, and pictures get lighter while it has to save.
//

import AppKit
import Observation

@Observable
final class MacPower {
    static let shared = MacPower()

    /// What keeps the Mac from sleeping, or its display from going dark.
    enum Need: CaseIterable {
        case recording, files, display, scanning

        var options: ProcessInfo.ActivityOptions {
            switch self {
            case .recording, .files: .idleSystemSleepDisabled
            case .display, .scanning: .idleDisplaySleepDisabled
            }
        }

        /// As the system's own tools show it.
        var reason: String {
            switch self {
            case .recording: "Recording the phone"
            case .files: "Exchanging files with the phone"
            case .display: "The phone plays something in a window"
            case .scanning: "Scanning with the phone's camera"
            }
        }
    }

    /// How many steps automatic pictures are lighter than usual.
    private(set) var strain = 0

    @ObservationIgnored private var holds: [Need: NSObjectProtocol] = [:]
    @ObservationIgnored private var isWatching = false

    func start() {
        guard !isWatching else { return }
        isWatching = true
        // Some come from other threads.
        func follow(_ name: Notification.Name, from center: NotificationCenter = .default, _ work: @escaping @MainActor @Sendable () -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated(work) }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        follow(NSWorkspace.willSleepNotification, from: workspace) {
            MirrorCenter.shared.macSleeps()
            ScanCenter.shared.macSleeps()
        }
        follow(NSWorkspace.didWakeNotification, from: workspace) {
            MirrorCenter.shared.macWoke()
            ScanCenter.shared.macWoke()
        }
        follow(.NSProcessInfoPowerStateDidChange) { [weak self] in self?.measure() }
        follow(ProcessInfo.thermalStateDidChangeNotification) { [weak self] in self?.measure() }
        measure()
    }

    // MARK: - Saving

    private func measure() {
        let info = ProcessInfo.processInfo
        let new = Self.steps(from: strain, savesEnergy: info.isLowPowerModeEnabled, heat: info.thermalState)
        guard new != strain else { return }
        DomoLog("[Mirror] Automatic pictures are \(new == 0 ? "as usual" : "lighter to save energy")")
        strain = new
    }

    /// A Mac that got hot has to cool down properly first.
    nonisolated static func steps(from before: Int, savesEnergy: Bool, heat: ProcessInfo.ThermalState) -> Int {
        if savesEnergy { return 1 }
        switch heat {
        case .nominal: return 0
        case .fair: return before
        case .serious, .critical: return 1
        @unknown default: return before
        }
    }

    // MARK: - Staying awake

    func set(_ need: Need, _ isNeeded: Bool) {
        guard isNeeded != (holds[need] != nil) else { return }
        if isNeeded {
            holds[need] = ProcessInfo.processInfo.beginActivity(options: need.options, reason: need.reason)
        } else if let hold = holds.removeValue(forKey: need) {
            ProcessInfo.processInfo.endActivity(hold)
        }
    }

    func isSet(_ need: Need) -> Bool { holds[need] != nil }

    /// Does something that the Mac shouldn't fall asleep over.
    static func awake<Value>(for need: Need, _ work: () async throws -> Value) async rethrows -> Value {
        let hold = ProcessInfo.processInfo.beginActivity(options: need.options, reason: need.reason)
        defer { ProcessInfo.processInfo.endActivity(hold) }
        return try await work()
    }
}
