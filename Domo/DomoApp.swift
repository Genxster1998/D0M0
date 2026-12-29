//
//  DomoApp.swift
//  Domo
//

import Darwin
import Dispatch
import SwiftUI

/// Programs that Domo starts would inherit an ignored signal, but not this.
nonisolated private func noted(_ signal: Int32) {}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hasReplied = false
    /// The script that installs a new version asks Domo to quit this way.
    private var askedToQuit: DispatchSourceSignal?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // SwiftUI would open the main window for a link.
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(openLink), forEventClass: AEEventClass(kInternetEventClass),
                                                     andEventID: AEEventID(kAEGetURL))
    }

    @objc private func openLink(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue, let link = URL(string: text).flatMap(DomoLink.init) else { return }
        // Domo may have been started for it, and isn't quite there yet.
        Background.main { link.follow() }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.make() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.shared.wearTheme()
        // Tests open windows of their own, and see to this themselves.
        guard !DomoApp.isTesting else { return }
        AppPresence.shared.start()
        Updates.start()
        signal(SIGTERM, noted)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { AppDelegate.quit() } }
        source.activate()
        askedToQuit = source
    }

    /// From the run loop itself. Started by anything on the main queue, it
    /// would wait there for work that this queue can't get to.
    static func quit() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    /// Asks about scans that would be gone, and gives the phone windows and
    /// drives a moment to close what they opened.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var scans = ScanCenter.shared.unsaved
        if !scans.isEmpty {
            NSApp.activate()
            switch ScanModel.question(about: scans.reduce(0) { $0 + $1.count }).runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: return .terminateCancel
            default: scans = []
            }
        }
        guard !scans.isEmpty else { return quit(sender) }
        Task { [scans] in
            for scan in scans {
                // It says why.
                guard await scan.save() else { return sender.reply(toApplicationShouldTerminate: false) }
            }
            if quit(sender) == .terminateNow { reply(to: sender) }
        }
        return .terminateLater
    }

    private func quit(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let files = PhoneFilesController.shared
        guard !MirrorCenter.shared.windows.isEmpty || MirrorSession.unsavedFilms > 0 || files.hasDrives else { return .terminateNow }
        Task {
            async let drives: Void = files.closeForQuitting()
            await MirrorCenter.shared.closeForQuitting()
            await drives
            await waitForFilms()
            reply(to: sender)
        }
        // The phone may not answer any more.
        Task {
            try? await Task.sleep(for: .seconds(3))
            await waitForFilms()
            reply(to: sender)
        }
        return .terminateLater
    }

    /// Without its end, a recording can't be opened. Long ones take a while.
    private func waitForFilms() async {
        for _ in 0..<150 where MirrorSession.unsavedFilms > 0 { try? await Task.sleep(for: .milliseconds(100)) }
    }

    private func reply(to app: NSApplication) {
        guard !hasReplied else { return }
        hasReplied = true
        app.reply(toApplicationShouldTerminate: true)
    }
}

@main
struct DomoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var appModel: DomoAppModel

    /// Unit tests run inside a copy of the app.
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Nobody has paired anything or seen how that's done.
    static let isFirstStart = !isTesting && demoSection == nil && TrustStore.shared.pairedDevices.isEmpty
        && !UserDefaults.standard.bool(forKey: DomoAppModel.setupSeenKey)

    init() {
        #if DEBUG
        PhoneCheck.runIfAsked()
        // `-DomoDemoData` fills the UI with sample devices for screenshots and
        // design work, without touching the network.
        // `-DomoDemoRinging` also shows the Ring panel, without sound.
        // `-DomoDemoCall` also shows the incoming-call card.
        if ProcessInfo.processInfo.arguments.contains("-DomoDemoData") {
            _appModel = State(initialValue: .mock())
            PhoneFilesController.shared.showDemoDrive(for: "mock_phone")
            MirrorDemo.show(for: "mock_phone")
            if ProcessInfo.processInfo.arguments.contains("-DomoDemoRinging") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MacRinger.shared.showDemoPanel(deviceName: "Pixel 9 Pro")
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-DomoDemoCall") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    CallCard.shared.showDemo()
                }
            }
            return
        }
        #endif

        _appModel = State(initialValue: .shared)

        // Starting the services in a test would connect to the phone next to
        // the real Domo and unmount its phone drive as a "leftover".
        if Self.isTesting { return }

        // Eagerly initialize identity on main thread
        _ = DeviceIdentity.shared
        // Start background discovery and network services
        DomoService.shared.start()
        // Receive what's shared from the Share menu
        ShareInbox.shared.start()
        // Serve the phone's storage to Finder
        PhoneFilesController.shared.start()
        // Follow the phones adb is connected to, for the Screen section
        MirrorCenter.shared.start()
    }

    /// Demo data opens the main window at `-DomoDemoSection <section>`
    /// (overview when not given).
    private static var demoSection: DeviceSection? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-DomoDemoData") else { return nil }
        return UserDefaults.standard.string(forKey: "DomoDemoSection").flatMap(DeviceSection.init) ?? .overview
        #else
        return nil
        #endif
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(appModel: appModel)
                .modifier(MenuPanelFinder())
                .domoMotionPreference()
        } label: {
            Image(nsImage: appModel.connectedDevices.isEmpty ? Mascot.outlinedIcon : Mascot.filledIcon)
                .accessibilityLabel("Domo")
        }
        .menuBarExtraStyle(.window)

        Window("Domo", id: "main") {
            RestingContent {
                MainWindowView(appModel: appModel, initialSection: Self.demoSection)
                    .domoMotionPreference()
            }
        }
        .defaultSize(width: 900, height: 620)
        .defaultLaunchBehavior(Self.demoSection != nil || Self.isFirstStart ? .presented : .automatic)
        // Its header is the title bar.
        .windowStyle(.hiddenTitleBar)
        .commands {
            DomoCommands(appModel: appModel)
        }

        Settings {
            RestingContent {
                SettingsView(viewModel: .shared)
                    .domoMotionPreference()
            }
        }
    }
}
