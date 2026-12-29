//
//  DomoUpdate
//
//  Looks for a new version of Domo with Sparkle, and installs it. It's a
//  program of its own, so that Domo loads no code but its own and macOS can
//  hold it to that. It runs only while there's something to do.
//
//    DomoUpdate            asked for: says so if there's nothing new
//    DomoUpdate --quiet    from time to time: shows only what's new
//

import AppKit
import Sparkle

final class Update: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    private var updater: SPUUpdater?
    private let isQuiet = CommandLine.arguments.contains("--quiet")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Domo.app/Contents/Helpers/DomoUpdate.app
        let place = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let domo = Bundle(url: place), domo.bundleIdentifier?.hasPrefix("com.genx.domo") == true else { return NSApp.terminate(nil) }
        let updater = SPUUpdater(hostBundle: domo, applicationBundle: domo, userDriver: SPUStandardUserDriver(hostBundle: domo, delegate: nil), delegate: self)
        self.updater = updater
        do {
            try updater.start()
        } catch {
            if !isQuiet { NSAlert(error: error).runModal() }
            return NSApp.terminate(nil)
        }
        if isQuiet {
            updater.checkForUpdatesInBackground()
        } else {
            NSApp.activate()
            updater.checkForUpdates()
        }
    }

    /// Asked for again, while it's still at it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        NSApp.activate()
        updater?.checkForUpdates()
        return false
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}

let update = Update()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = update
NSApplication.shared.run()
