//
//  Updates.swift
//  Domo
//
//  New versions of Domo. DomoUpdate looks for them and installs them, and
//  keeps what's chosen here in Domo's own settings.
//

import AppKit

enum Updates {
    /// Sparkle's own names for them.
    nonisolated static let automaticKey = "SUEnableAutomaticChecks"
    nonisolated static let installsKey = "SUAutomaticallyUpdate"
    nonisolated static let lastKey = "SULastCheckTime"
    nonisolated static let pause: TimeInterval = 24 * 3600

    private static var timer: Timer?
    private static let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/DomoUpdate.app")
    /// Not in builds from Xcode, which don't have the helper.
    static let isPossible = FileManager.default.fileExists(atPath: helper.path)

    static func start() {
        guard isPossible, timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { _ in
            MainActor.assumeIsolated { checkIfDue() }
        }
        timer.tolerance = 1800
        self.timer = timer
        Task {
            // Not among everything that happens at the start.
            try? await Task.sleep(for: .seconds(60))
            checkIfDue()
        }
    }

    static func check() { run([]) }

    private static func checkIfDue() {
        let settings = UserDefaults.standard
        guard isDue(isAutomatic: settings.object(forKey: automaticKey) as? Bool, last: settings.object(forKey: lastKey) as? Date, now: Date()) else { return }
        run(["--quiet"])
    }

    /// Once a day, unless that's turned off.
    nonisolated static func isDue(isAutomatic: Bool?, last: Date?, now: Date) -> Bool {
        guard isAutomatic ?? true else { return false }
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= pause
    }

    private static func run(_ arguments: [String]) {
        guard isPossible else { return }
        let how = NSWorkspace.OpenConfiguration()
        how.arguments = arguments
        how.activates = arguments.isEmpty
        how.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: helper, configuration: how) { _, error in
            if let error { DomoLog("[Updates] Couldn't look for one: \(quietly(error))") }
        }
    }
}
