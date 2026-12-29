//
//  AppearanceTests.swift
//  DomoTests
//
//  The look from Settings › Appearance, and what happens to Domo's windows
//  and its place in the Dock when one of them closes.
//

import AppKit
import SwiftUI
import Testing
@testable import Domo

@MainActor
struct AppearanceTests {
    private func with(_ work: (UserDefaults) throws -> Void) throws {
        let name = "domo-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try work(defaults)
    }

    @Test func choicesAreKept() throws {
        try with { defaults in
            let look = Appearance(defaults: defaults)
            #expect(look.theme == .system && look.material == .glass && look.corners == .small && look.buttons == .glass && look.tint == .pure && look.isPure)
            look.theme = .dark
            look.material = .frosted
            look.translucency = 0.8
            look.tint = .teal
            look.tintsWindows = true
            look.corners = .round
            look.buttons = .tinted
            look.buttonSize = .large
            let again = Appearance(defaults: defaults)
            #expect(again.theme == .dark && again.material == .frosted && again.translucency == 0.8 && again.tint == .teal)
            #expect(again.tintsWindows && again.corners == .round && again.buttons == .tinted && !again.isPure && again.buttonSize == .large)
            #expect(again.backdrop == look.backdrop && again.backdrop.surface.tint == .teal)
            again.reset()
            let fresh = Appearance(defaults: defaults)
            #expect(fresh.theme == .system && fresh.material == .glass && fresh.translucency == 0.5 && fresh.tint == .pure && !fresh.tintsWindows)
            #expect(fresh.corners == .small && fresh.buttons == .glass && fresh.buttonSize == .small)
        }
    }

    /// Black windows stay black until someone wants to see through them.
    @Test func pitchBlackIsBlack() throws {
        try with { defaults in
            let look = Appearance(defaults: defaults)
            look.translucency = 0.7
            look.tint = .red
            look.tintsWindows = true
            look.theme = .black
            #expect(look.translucency == 0 && look.backdrop.cover == 1)
            #expect(look.backdrop.surface.color == .black)
            look.translucency = 0.25
            look.theme = .dark
            #expect(look.translucency == 0.7)
            look.theme = .black
            #expect(look.backdrop.cover == 0.75)
        }
    }

    @Test func solidWindowsLetNothingThrough() throws {
        try with { defaults in
            let look = Appearance(defaults: defaults)
            look.material = .solid
            look.translucency = 1
            #expect(look.backdrop.cover == 1 && !look.backdrop.isGlass)
            #expect(WindowMaterial.choices.contains(look.material.onThisMac))
        }
    }

    /// The Mac's own look is what those get who had never chosen another one.
    @Test func oldChoicesOfColor() throws {
        try with { defaults in
            defaults.set("system", forKey: "look_tint")
            let look = Appearance(defaults: defaults)
            #expect(look.isPure && look.buttons == .glass)
            look.tint = .system
            look.buttons = .plain
            let again = Appearance(defaults: defaults)
            #expect(again.tint == .system && again.buttons == .plain && again.tintColor == nil)
        }
        try with { defaults in
            defaults.set("teal", forKey: "look_tint")
            defaults.set("tinted", forKey: "look_buttons")
            let look = Appearance(defaults: defaults)
            #expect(look.tint == .teal && look.buttons == .tinted)
        }
    }

    @Test func nonsenseIsIgnored() throws {
        try with { defaults in
            defaults.set("plaid", forKey: "look_theme")
            defaults.set(7.0, forKey: "look_translucency")
            let look = Appearance(defaults: defaults)
            #expect(look.theme == .system && look.translucency == 1)
        }
    }

    @Test func timesAreShort() {
        let now = Date()
        #expect(PanelTime.since(now.addingTimeInterval(-20), now: now) == "now")
        #expect(PanelTime.since(now.addingTimeInterval(30), now: now) == "now")
        #expect(PanelTime.since(now.addingTimeInterval(-300), now: now).hasPrefix("5"))
        #expect(PanelTime.since(now.addingTimeInterval(-7300), now: now).hasPrefix("2"))
        #expect(PanelTime.since(now.addingTimeInterval(-86400 * 3), now: now).hasPrefix("3"))
    }
}

/// With real windows, one after the other.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PresenceTests {
    private func mainWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 400, height: 300), styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Main"
        return window
    }

    private func phoneWindow(_ content: MirrorSession.Content, change: (MirrorSettings) -> Void = { _ in }) throws -> MirrorWindowController {
        let settings = MirrorSettings(defaults: try #require(UserDefaults(suiteName: "domo-window-tests")))
        settings.resetWindows()
        change(settings)
        let session = MirrorSession(link: MirrorDemo.show(), content: content, settings: settings)
        return MirrorWindowController(session: session, frame: CGRect(x: 480, y: 60, width: 320, height: 560), settings: settings)
    }

    @Test func mainWindowStaysWhenPhoneWindowsClose() async throws {
        let presence = AppPresence()
        presence.start()
        defer { presence.stop() }

        let main = mainWindow()
        main.makeKeyAndOrderFront(nil)
        defer { main.close() }
        try #require(await eventually { NSApp.activationPolicy() == .regular })
        NSApp.activate(ignoringOtherApps: true)
        let isInFront = await eventually(within: 4) { NSApp.isActive }

        for content in [MirrorSession.Content.screen, .app(MirrorDemo.app("Notes"))] {
            presence.windowOpens()
            let phone = try phoneWindow(content)
            phone.showDemo()
            phone.window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(300))
            #expect(phone.window.isVisible && main.isVisible)
            phone.window.performClose(nil)
            try await Task.sleep(for: .milliseconds(500))
            #expect(!phone.window.isVisible)
            #expect(main.isVisible && !NSApp.isHidden, "the main window went away with a phone's")
            #expect(NSApp.activationPolicy() == .regular)
            if isInFront {
                #expect(NSApp.isActive, "other apps came to the front")
                #expect(await eventually(within: 2) { main.isKeyWindow })
            }
        }

        main.miniaturize(nil)
        try await Task.sleep(for: .seconds(1))
        #expect(NSApp.activationPolicy() == .regular)
        main.deminiaturize(nil)
        try await Task.sleep(for: .milliseconds(600))
        main.close()
        #expect(await eventually(within: 3) { NSApp.activationPolicy() == .accessory })
    }

    @Test func aHeldShortcutClosesOneWindow() throws {
        func press(_ key: String, _ modifiers: NSEvent.ModifierFlags, isARepeat: Bool) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                          characters: key, charactersIgnoringModifiers: key, isARepeat: isARepeat, keyCode: 13))
        }
        #expect(AppPresence.isHeldClose(try press("w", .command, isARepeat: true)))
        #expect(AppPresence.isHeldClose(try press("W", [.command, .capsLock], isARepeat: true)))
        #expect(!AppPresence.isHeldClose(try press("w", .command, isARepeat: false)))
        #expect(!AppPresence.isHeldClose(try press("w", [], isARepeat: true)))
        #expect(!AppPresence.isHeldClose(try press("v", .command, isARepeat: true)))
    }

    /// How 2.0 lost the main window behind those of other apps, and why Domo
    /// stays in the Dock while it has one.
    @Test func leavingTheDockPutsTheAppBehindOthers() async throws {
        let main = mainWindow()
        NSApp.setActivationPolicy(.regular)
        main.makeKeyAndOrderFront(nil)
        defer {
            main.close()
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Not everywhere may a test come to the front.
        guard await eventually(within: 4, { NSApp.isActive }) else { return }
        NSApp.setActivationPolicy(.accessory)
        #expect(await eventually(within: 3) { !NSApp.isActive })
        #expect(main.isVisible)
    }

    /// What a click at the top of the window goes to.
    private func hit(_ window: NSWindow, x: CGFloat) -> NSView? {
        window.contentView?.superview?.hitTest(CGPoint(x: x, y: window.frame.height - 8))
    }

    private func closeButton(_ window: NSWindow) throws -> NSButton { try #require(window.standardWindowButton(.closeButton)) }

    @Test func titleBarHasTheMacsButtons() async throws {
        let phone = try phoneWindow(.screen)
        phone.showDemo()
        defer { phone.window.close() }
        try await Task.sleep(for: .milliseconds(300))
        let button = try closeButton(phone.window)
        #expect(!button.isHiddenOrHasHiddenAncestor)
        let middle = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        // In the middle of the bar, which the picture starts below.
        #expect(abs(phone.window.frame.height - middle.y - MirrorMetrics.barHeight / 2) <= 3)
        #expect(phone.stage.plan.picture.height == phone.window.frame.height - MirrorMetrics.barHeight)
        #expect(phone.window.contentView?.superview?.hitTest(middle) is NSButton)
    }

    @Test func aHiddenTitleBarIsOutOfTheWay() async throws {
        let phone = try phoneWindow(.app(MirrorDemo.app("Notes"))) { $0.barMode = .autoHide }
        phone.showDemo()
        // Without a picture, a message covers all of the window.
        phone.session.showDemo(nil, phase: .live)
        defer { phone.window.close() }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try closeButton(phone.window).isHiddenOrHasHiddenAncestor)
        #expect(phone.stage.plan.picture.height == phone.window.frame.height)
        for x in [20.0, 160, 300] {
            let view = hit(phone.window, x: x)
            #expect(view is PictureView, "\(String(describing: view)) at \(x)")
        }

        phone.showDemo(barOut: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try !closeButton(phone.window).isHiddenOrHasHiddenAncestor)
        #expect(!(hit(phone.window, x: 160) is PictureView))
        // Over the picture, which stays as large as it was.
        #expect(phone.stage.plan.picture.height == phone.window.frame.height)
    }

    /// The window grows for side buttons that stay, and the picture stays as it is.
    @Test func pinnedButtonsGetRoomOfTheirOwn() async throws {
        let phone = try phoneWindow(.app(MirrorDemo.app("Notes")))
        phone.showDemo()
        defer { phone.window.close() }
        try await Task.sleep(for: .milliseconds(200))
        let picture = phone.stage.plan.picture.size, width = phone.window.frame.width
        phone.model.settings.railMode = .pinned
        try #require(await eventually { phone.window.frame.width > width })
        #expect(phone.stage.plan.picture.size == picture)
        phone.model.settings.railMode = .hidden
        try #require(await eventually { phone.window.frame.width == width })
        #expect(phone.stage.plan.picture.size == picture)
    }
}
