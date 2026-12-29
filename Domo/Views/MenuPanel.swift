//
//  MenuPanel.swift
//  Domo
//
//  Closes the menu bar panel once it has done what it was opened for, with
//  SwiftUI's own way to do so. Should that not be enough on some version of
//  macOS, there are two others.
//

import AppKit
import SwiftUI

enum MenuPanel {
    static let settingKey = "domo_panel_closes"
    private static var closes: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    fileprivate static weak var window: NSWindow?
    fileprivate static var dismiss: (() -> Void)?
    /// Goes up whenever it opens, so that nothing late closes the next one.
    fileprivate static var openings = 0

    /// Long enough to see a check mark.
    static let glance = 0.6

    static func close(after delay: Double = 0) {
        guard closes, let window, window.isVisible else { return }
        let opening = openings
        func isStillOpen() -> Bool { openings == opening && window.isVisible }
        guard delay > 0 else {
            dismiss?()
            // It may fade out, which takes a moment.
            Task {
                try? await Task.sleep(for: .seconds(0.45))
                guard isStillOpen() else { return }
                DomoLog("[Panel] Still open, so another window gets the keyboard")
                handOver(window)
                try? await Task.sleep(for: .seconds(0.45))
                guard isStillOpen() else { return }
                DomoLog("[Panel] Still open, so its window is closed")
                window.close()
            }
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(delay))
            if isStillOpen() { close() }
        }
    }

    /// The panel also closes by itself when another window gets the keyboard.
    /// So one does, for a moment.
    private static func handOver(_ panel: NSWindow) {
        guard panel.isKeyWindow else { return }
        let other = Taker(contentRect: NSRect(x: panel.frame.midX, y: panel.frame.maxY, width: 1, height: 1),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.isOpaque = false
        other.backgroundColor = .clear
        other.hasShadow = false
        other.level = panel.level
        other.makeKeyAndOrderFront(nil)
        Task {
            try? await Task.sleep(for: .seconds(0.1))
            other.orderOut(nil)
        }
    }

    private final class Taker: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}

/// Finds out which window the panel is in.
struct MenuPanelFinder: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .background(Finder())
            .onAppear {
                MenuPanel.openings += 1
                MenuPanel.dismiss = { dismiss() }
            }
    }

    private struct Finder: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { Spot() }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private final class Spot: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { MenuPanel.window = window }
        }
    }
}
