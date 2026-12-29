//
//  main.swift
//  DomoDock
//
//  Stands in the Dock for one of a phone's windows. macOS has one icon per app,
//  so Domo makes a small app around this for each window. It knows nothing of
//  phones: it tells Domo when somebody wants the window, and goes with it.
//

import AppKit

final class Stand: NSObject, NSApplicationDelegate {
    /// What Domo wrote into this app: the link that leads to the window, and
    /// where Domo was.
    private let window = Bundle.main.object(forInfoDictionaryKey: "DomoWindow") as? String ?? ""
    private let home = Bundle.main.object(forInfoDictionaryKey: "DomoHome") as? String ?? ""

    private var domo: NSRunningApplication?
    private var watch: DispatchSourceProcess?
    private var asked = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The windows of the last session don't come back by themselves.
        NSApp.disableRelaunchOnLogin()
        NSApp.mainMenu = menu()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(leave), name: Notification.Name("com.genx.domo.Dock.leave"),
                                                            object: "\(getpid())", suspensionBehavior: .deliverImmediately)
        let pid = pid_t(UserDefaults.standard.integer(forKey: "DomoPid"))
        guard pid > 0 else { return openDomo() }
        guard let app = NSRunningApplication(processIdentifier: pid) else { exit(0) }
        follow(app)
    }

    private func menu() -> NSMenu {
        let menu = NSMenu(), item = NSMenuItem(), own = NSMenu()
        own.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.submenu = own
        menu.addItem(item)
        return menu
    }

    // MARK: - Domo

    /// Without Domo there's no window either.
    private func follow(_ app: NSRunningApplication) {
        domo = app
        let source = DispatchSource.makeProcessSource(identifier: app.processIdentifier, eventMask: .exit, queue: .main)
        source.setEventHandler { exit(0) }
        source.resume()
        watch = source
        if app.isTerminated { exit(0) }
    }

    /// Somebody kept the icon in the Dock and clicked it there: Domo starts
    /// if it has to, and opens the window.
    private func openDomo() {
        let place = FileManager.default.fileExists(atPath: home) ? URL(fileURLWithPath: home)
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.genx.domo")
        guard let place, let link = URL(string: window) else { exit(1) }
        NSWorkspace.shared.open([link], withApplicationAt: place, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
            DispatchQueue.main.async {
                guard let app else { exit(1) }
                if self.domo == nil { self.follow(app) }
            }
        }
    }

    private func tell(_ wish: String, isSwitch: Bool = false) {
        guard let domo else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.genx.domo.Dock"), object: "\(domo.processIdentifier)",
            userInfo: ["window": window, "pid": "\(getpid())", "wish": wish, "switch": isSwitch ? "yes" : "no"], deliverImmediately: true)
    }

    // MARK: - Wanted

    func applicationDidBecomeActive(_ notification: Notification) { callWindow() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        callWindow()
        return false
    }

    private func callWindow() {
        // A click both brings this app to the front and asks it to open.
        guard let domo, Date().timeIntervalSince(asked) > 0.25 else { return }
        asked = Date()
        // Only the app in front can let another one come there.
        NSApp.yieldActivation(to: domo)
        tell("front", isSwitch: wasSwitchedTo)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            // Domo didn't make it. A link to the window brings it along.
            if NSApp.isActive { self.openDomo() }
        }
    }

    /// With ⌘Tab, the last thing that happens is that ⌘ is let go.
    private var wasSwitchedTo: Bool {
        func age(_ type: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
        return age(.flagsChanged) < min(age(.leftMouseDown), age(.leftMouseUp), age(.keyDown))
    }

    /// Its window was in front already, so somebody switches to what was there
    /// before.
    @objc private func leave(_ notification: Notification) {
        guard let pid = (notification.userInfo?["pid"] as? String).flatMap({ pid_t($0) }),
              let app = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: app)
        app.activate(from: .current, options: [])
    }

    // MARK: - The end

    /// Quit in the icon's menu closes the window, and Domo then ends this app.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard domo != nil else { return .terminateNow }
        tell("close")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

let stand = Stand()
NSApplication.shared.delegate = stand
NSApplication.shared.run()
