//
//  UnlockWindow.swift
//  Domo
//
//  Asks for a phone's PIN, checks it right there, and says when the phone is
//  open. That goes away by itself.
//

import AppKit
import SwiftUI

final class UnlockWindow: NSPanel, NSWindowDelegate {
    private static var windows: Set<UnlockWindow> = []
    private let attempt: UnlockAttempt

    static func open(_ attempt: UnlockAttempt) {
        attempt.isShown = true
        let window = UnlockWindow(attempt)
        windows.insert(window)
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    init(_ attempt: UnlockAttempt) {
        self.attempt = attempt
        super.init(contentRect: NSRect(x: 0, y: 0, width: UnlockView.width, height: 200),
                   styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Unlock \(attempt.name)"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self
        let host = NSHostingView(rootView: UnlockView(attempt: attempt, resize: { [weak self] in self?.fit($0) }, close: { [weak self] in self?.close() }).windowLook())
        host.sizingOptions = []
        // There's no title bar to stay clear of.
        host.safeAreaRegions = []
        contentView = host
        setContentSize(host.fittingSize)
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
    }

    override var canBecomeKey: Bool { true }

    /// Its middle stays where it is.
    private func fit(_ size: CGSize) {
        guard size.height > 0, abs(size.height - frame.height) + abs(size.width - frame.width) > 0.5 else { return }
        let new = NSRect(x: (frame.midX - size.width / 2).rounded(), y: (frame.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !UserDefaults.standard.bool(forKey: MotionPreference.key) else {
            return setFrame(new, display: true)
        }
        // The lock goes on moving meanwhile.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            animator().setFrame(new, display: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        attempt.close()
        Self.windows.remove(self)
    }
}

struct UnlockView: View {
    let attempt: UnlockAttempt
    var resize: (CGSize) -> Void = { _ in }
    var close: () -> Void = {}
    static let width: CGFloat = 240
    /// With nothing to type, it's a square.
    private static let side: CGFloat = 148
    private static let edge: CGFloat = 14
    /// Long enough to see it happen.
    private static let farewell = Duration.seconds(1.8)

    @State private var code = ""
    @FocusState private var isWriting: Bool
    @Environment(\.accessibilityReduceMotion) private var isCalmOnMac
    @AppStorage(MotionPreference.key) private var isCalmInDomo = false
    private var isCalm: Bool { isCalmOnMac || isCalmInDomo }
    private var isOpen: Bool { attempt.phase == .open }

    var body: some View {
        Group {
            if isSmall { small } else { large }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resize($0) }
        .onExitCommand(perform: close)
        .onAppear { isWriting = true }
        .onChange(of: attempt.phase) { _, phase in
            if phase == .asking { isWriting = true }
            if phase == .closed { close() }
            if phase == .open { AccessibilityNotification.Announcement(title).post() }
        }
        .onChange(of: attempt.refusals) {
            code = ""
            if let problem = attempt.problem { AccessibilityNotification.Announcement(problem).post() }
        }
        .task(id: isOpen && attempt.note == nil) {
            // Something to read stays.
            guard isOpen, attempt.note == nil else { return }
            try? await Task.sleep(for: Self.farewell)
            if !Task.isCancelled { close() }
        }
    }

    private var isSmall: Bool { isOpen && attempt.note == nil || attempt.phase == .checking && attempt.usesSaved }

    private var small: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            lock(size: 36)
            Spacer(minLength: 8)
            Text(isOpen ? "Unlocked" : "Unlocking…")
                .font(.headline)
            Text(attempt.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Group {
                if isOpen {
                    Button(action: close) { Text("OK").frame(maxWidth: .infinity) }
                        .mainButton()
                        .controlSize(.regular)
                        .keyboardShortcut(.defaultAction)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 26)
        }
        .lineLimit(1)
        .padding(Self.edge)
        .frame(width: Self.side, height: Self.side)
    }

    private var large: some View {
        VStack(spacing: 10) {
            lock(size: 28)
            VStack(spacing: 2) {
                Text(title)
                    .font(.headline)
                if let text {
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.center)
            if attempt.phase == .asking || attempt.phase == .checking { question }
            buttons
        }
        .padding(Self.edge)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func lock(size: CGFloat) -> some View {
        UnlockSymbol(isOpen: isOpen, hasFailed: attempt.phase == .failed, isCalm: isCalm, size: size)
    }

    private var title: String {
        switch attempt.phase {
        case .open: "\(attempt.name) is unlocked"
        case .failed: "\(attempt.name) couldn't be unlocked"
        default: "Unlock \(attempt.name)"
        }
    }

    private var text: String? {
        switch attempt.phase {
        case .open, .closed: attempt.note
        case .checking: "Checking…"
        case .asking, .failed: attempt.problem ?? "Enter its PIN or password, not a pattern."
        }
    }

    private var question: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("PIN or password", text: $code)
                .focused($isWriting)
                .onSubmit { attempt.submit(code) }
                .onChange(of: code) { if !code.isEmpty { attempt.type() } }
                .padding(.trailing, 20)
                .compactField()
                .overlay(alignment: .trailing) {
                    if attempt.phase == .checking {
                        ProgressView()
                            .controlSize(.mini)
                            .padding(.trailing, 7)
                    }
                }
                .disabled(attempt.phase == .checking)
                .shakes(isCalm ? 0 : attempt.refusals)
            if attempt.canSave {
                Toggle("Save it and use Touch ID from now on", isOn: Bindable(attempt).saves)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .disabled(attempt.phase == .checking)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if attempt.phase == .asking || attempt.phase == .checking {
            HStack(spacing: 8) {
                Button(action: close) { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { attempt.submit(code) } label: { Text("Unlock").frame(maxWidth: .infinity) }
                    .mainButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(code.isEmpty || attempt.phase == .checking)
            }
            .controlSize(.regular)
        } else {
            Button(action: close) { Text("OK").frame(maxWidth: .infinity) }
                .mainButton()
                .controlSize(.regular)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// Springs open. The window may have changed around it just then, so it starts
/// closed each time.
private struct UnlockSymbol: View {
    let isOpen: Bool
    let hasFailed: Bool
    let isCalm: Bool
    let size: CGFloat
    @State private var showsOpen = false

    var body: some View {
        Image(systemName: showsOpen ? "lock.open.fill" : hasFailed ? "exclamationmark.lock.fill" : "lock.fill")
            .font(.system(size: size))
            .foregroundStyle(showsOpen ? AnyShapeStyle(.green) : AnyShapeStyle.mark)
            .contentTransition(isCalm ? .identity : .symbolEffect(.replace))
            .symbolEffect(.bounce, value: !isCalm && showsOpen)
            .frame(height: size * 1.2)
            .accessibilityHidden(true)
            .task(id: isOpen) {
                guard isOpen else { return showsOpen = false }
                if isCalm { return showsOpen = true }
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.smooth(duration: 0.3)) { showsOpen = true }
            }
    }
}

private extension View {
    /// Like the Mac's own login window, each time the number goes up.
    func shakes(_ count: Int) -> some View {
        keyframeAnimator(initialValue: 0.0, trigger: count) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(-9, duration: 0.06)
                CubicKeyframe(9, duration: 0.09)
                CubicKeyframe(-7, duration: 0.09)
                CubicKeyframe(6, duration: 0.09)
                CubicKeyframe(-3, duration: 0.08)
                CubicKeyframe(0, duration: 0.07)
            }
        }
    }
}
