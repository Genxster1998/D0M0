//
//  RestingContent.swift
//  Domo
//
//  SwiftUI keeps all of a closed window, and keeps it up to date with every
//  message and notification. This lets go of it a while after the window
//  closes, and makes it again as soon as the window is back.
//

import AppKit
import SwiftUI

struct RestingContent<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isResting = false
    @State private var hasUnsentText = false
    @State private var size = CGSize.zero

    var body: some View {
        ZStack {
            if isResting {
                // The window keeps its size.
                Color.clear.frame(idealWidth: size.width, maxWidth: .infinity, idealHeight: size.height, maxHeight: .infinity)
            } else {
                content
                    .onPreferenceChange(UnsentText.self) { hasUnsentText = $0 }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            }
        }
        .background(WindowFollower(mayRest: !hasUnsentText, isResting: $isResting))
    }
}

/// How long a closed window keeps what's in it, as many are opened again soon.
nonisolated enum WindowRest {
    static let delay: TimeInterval = 120
}

private struct UnsentText: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// A window isn't let go of while somebody has text in it that wasn't sent.
    func keepsWindow(for text: String) -> some View { preference(key: UnsentText.self, value: !text.isEmpty) }
}

private struct WindowFollower: NSViewRepresentable {
    let mayRest: Bool
    @Binding var isResting: Bool

    func makeNSView(context: Context) -> FollowingView { FollowingView() }

    func updateNSView(_ view: FollowingView, context: Context) {
        view.mayRest = mayRest
        view.rest = { isResting = $0 }
    }

    final class FollowingView: NSView {
        var mayRest = true
        var rest: ((Bool) -> Void)?
        private var waiting: Task<Void, Never>?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            waiting?.cancel()
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
                center.addObserver(self, selector: #selector(mayBeBack), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(closes), name: NSWindow.willCloseNotification, object: window)
        }

        @objc private func mayBeBack() {
            guard window?.isVisible == true else { return }
            waiting?.cancel()
            waiting = nil
            rest?(false)
        }

        @objc private func closes() {
            waiting?.cancel()
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(WindowRest.delay), tolerance: .seconds(20))
                guard !Task.isCancelled, let self, self.mayRest, let window = self.window, !window.isVisible, !window.isMiniaturized else { return }
                self.rest?(true)
            }
        }
    }
}
