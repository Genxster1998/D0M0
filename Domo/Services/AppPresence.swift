//
//  AppPresence.swift
//  Domo
//
//  Domo lives in the menu bar. While one of its windows is open it's in the
//  Dock too, with menus and ⌘Tab, as people switch to its windows like to those
//  of any other app.
//

import AppKit

final class AppPresence: NSObject {
    static let shared = AppPresence()
    private var isAboutToLook = false
    private var keys: Any?

    func start() {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification, NSApplication.didUnhideNotification] {
            center.addObserver(self, selector: #selector(windowsChanged), name: name, object: nil)
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { Self.isHeldClose($0) ? nil : $0 }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }

    /// ⌘W held a bit too long. It would close the next window too, such as the
    /// main window behind a phone's.
    static func isHeldClose(_ event: NSEvent) -> Bool {
        event.isARepeat && event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "w"
    }

    /// To be called before a window opens, which then has the menus right away.
    func windowOpens() { show(inDock: true) }

    @objc private func windowsChanged() {
        guard !isAboutToLook else { return }
        isAboutToLook = true
        // A window that says it closes is still there.
        Background.main { [self] in
            isAboutToLook = false
            look()
        }
    }

    /// An app that leaves the Dock isn't in front any more: other apps' windows
    /// cover the ones it still has, and there's no icon to get them back with.
    /// So that's only for when the last window is gone.
    private func look() {
        // Hidden windows don't count as visible, but come back.
        guard !NSApp.isHidden else { return }
        show(inDock: NSApp.windows.contains { Self.counts($0) })
    }

    private func show(inDock isShown: Bool) {
        let policy: NSApplication.ActivationPolicy = isShown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // An app that is in front already only gets its menus this way.
        if isShown, NSApp.isActive { NSApp.activate() }
    }

    /// The main window, Settings and phone windows. Not the panel under the
    /// menu bar icon, the call card and the like.
    static func counts(_ window: NSWindow) -> Bool {
        (window.isVisible || window.isMiniaturized) && window.styleMask.contains(.titled) && !(window is NSPanel)
            && window.level.rawValue < NSWindow.Level.mainMenu.rawValue
    }
}

/// Opens Domo's own windows from where SwiftUI has no way to, such as a phone
/// window: through the app's menus.
enum DomoWindows {
    static func openMain(at section: DeviceSection) {
        DomoAppModel.shared.section = section
        // One of the View menu's sections.
        choose { $0.title == section.title }
        NSApp.activate()
    }

    static func openSettings(at tab: SettingsTab) {
        SettingsViewModel.shared.tab = tab
        choose { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command }
        NSApp.activate()
    }

    private static func choose(_ isWanted: (NSMenuItem) -> Bool) {
        for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            guard let index = menu.items.firstIndex(where: isWanted) else { continue }
            menu.performActionForItem(at: index)
            return
        }
    }
}
