//
//  LinkKeeper.swift
//  Domo
//
//  Views that need the phone say so here. It's connected once they come into
//  sight, and left alone when they are closed or covered.
//

import AppKit
import SwiftUI

extension View {
    /// Keeps a phone connected while somebody can see this.
    func keepsConnected(_ link: PhoneLink?) -> some View {
        background { LinkKeeper(link: link) }
    }
}

private struct LinkKeeper: NSViewRepresentable {
    let link: PhoneLink?

    func makeNSView(context: Context) -> KeeperView { KeeperView() }
    func updateNSView(_ view: KeeperView, context: Context) { view.link = link }
    static func dismantleNSView(_ view: KeeperView, coordinator: ()) { view.link = nil }

    final class KeeperView: NSView {
        var link: PhoneLink? {
            didSet { if link !== oldValue { look() } }
        }
        private var held: PhoneLink?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// SwiftUI keeps the views of some windows after they were closed, so
        /// having one isn't enough.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
                    center.addObserver(self, selector: #selector(windowChanged), name: name, object: window)
                }
            }
            look()
        }

        @objc private func windowChanged() { look() }

        /// Views may still be in the making, and a window that says it closes is
        /// still there. Letting go can't wait: this may be gone by then.
        private func look() {
            guard link != nil, window != nil else { return tend() }
            Background.main { [weak self] in self?.tend() }
        }

        private func tend() {
            let isSeen = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
            let wanted = isSeen ? link : nil, before = held
            guard wanted !== before else { return }
            held = wanted
            wanted?.hold()
            before?.release()
        }
    }
}
