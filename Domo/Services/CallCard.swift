//
//  CallCard.swift
//  Domo
//
//  Incoming calls in a floating card at the top right instead of a banner,
//  the way an iPhone's calls show up on a Mac. It stays while the phone
//  rings, shrinks to an "on call" pill with a timer once the call is
//  answered, and goes away when the call ends. A missed call is left to the
//  usual notification, so it stays in Notification Center.
//
//  KDE Connect can only ask the phone to silence its ringer. When adb reaches
//  the phone as well, the card also answers, declines and hangs up.
//

import AppKit
import SwiftUI

@MainActor
final class CallCard {
    static let shared = CallCard()

    /// Settings › General › "Show calls in a floating card". On by default.
    nonisolated static let settingKey = "domo_call_card"

    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    struct Caller {
        /// The contact's name, else the number, else "Unknown number".
        var name: String
        var isContact: Bool
        /// Shown under a contact's name.
        var number: String?
        var photo: NSImage?
        var deviceName: String
    }

    enum Phase {
        /// The phone's key for declining would end the call that's going on,
        /// so a second one can't be declined from here.
        case ringing(silenced: Bool, isSecond: Bool)
        case onCall(since: Date)
    }

    private var deviceId: String?
    private var caller: Caller?
    private var phase: Phase?
    /// Dismissed by hand: stays hidden until this call is over.
    private var isDismissed = false
    private var closeTask: Task<Void, Never>?
    /// What the phone was asked for and hasn't done yet.
    private var waiting: CallControl.Order?
    /// Why it wasn't done, for a moment.
    private var problem: String?
    private var orderTask: Task<Void, Never>?

    private var panel: CallCardPanel?
    private var hosting: NSHostingView<CallCardView>?

    // MARK: - Events from the phone

    func ringing(deviceId: String, caller: Caller) {
        // It may tell twice of the same call, but not once that's over.
        let isKnown = deviceId == self.deviceId && closeTask == nil
        stopClosing()
        if !isKnown { isDismissed = false }
        self.deviceId = deviceId
        self.caller = caller
        switch phase {
        case .ringing where isKnown: break
        case .onCall where isKnown:
            settle()
            phase = .ringing(silenced: false, isSecond: true)
        default:
            settle()
            phase = .ringing(silenced: false, isSecond: false)
        }
        update()
    }

    /// Answered, or an outgoing call under way.
    func talking(deviceId: String, caller: Caller) {
        stopClosing()
        if self.deviceId != deviceId { isDismissed = false }
        self.deviceId = deviceId
        self.caller = caller
        if case .onCall = phase {} else {
            settle()
            phase = .onCall(since: .now)
        }
        update()
    }

    /// The phone stopped ringing or hung up.
    func ended(deviceId: String) {
        guard deviceId == self.deviceId else { return }
        if waiting == .decline || waiting == .hangUp { return close() }
        // An answered call stops ringing just before "talking" arrives, and a
        // missed one just before "missedCall"; waiting a moment keeps the card
        // from closing and reopening in between.
        closeTask?.cancel()
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.close() }
        }
    }

    func missed(deviceId: String) {
        guard deviceId == self.deviceId else { return }
        close()
    }

    // MARK: - Buttons

    private func silence() {
        guard let deviceId, case .ringing(silenced: false, let isSecond) = phase else { return }
        TelephonyPlugin.muteRinger(deviceId: deviceId)
        phase = .ringing(silenced: true, isSecond: isSecond)
        update()
    }

    private func give(_ order: CallControl.Order) {
        guard let deviceId, waiting == nil else { return }
        settle()
        waiting = order
        update()
        orderTask = Task { [weak self] in
            let outcome = await CallControl.send(order, to: deviceId)
            // What comes of it is told by KDE Connect, like any other change.
            if outcome == .done { try? await Task.sleep(for: .seconds(4)) }
            guard !Task.isCancelled, let self else { return }
            waiting = nil
            problem = Self.problem(with: order, outcome)
            update()
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            problem = nil
            update()
        }
    }

    private static func problem(with order: CallControl.Order, _ outcome: CallControl.Outcome) -> String {
        switch outcome {
        case .late: order == .hangUp ? "It's over already" : "It doesn't ring any more"
        case .busy: "Decline it on the phone: you're on a call"
        // Android goes back to a call that was on hold.
        case .done where order == .hangUp: "Another call is still on"
        case .done, .unreachable: "The phone didn't react"
        }
    }

    /// Nothing is asked of the phone any more.
    private func settle() {
        orderTask?.cancel()
        orderTask = nil
        waiting = nil
        problem = nil
    }

    private func stopClosing() {
        closeTask?.cancel()
        closeTask = nil
    }

    private func dismiss() {
        isDismissed = true
        hidePanel()
    }

    // MARK: - Panel

    private func close() {
        stopClosing()
        settle()
        deviceId = nil
        caller = nil
        phase = nil
        isDismissed = false
        hidePanel()
    }

    private func update() {
        guard let caller, let phase, !isDismissed else {
            DomoLog("[CallCard] Not shown: \(isDismissed ? "dismissed for this call" : "no call")")
            return
        }
        let deviceId = self.deviceId
        let view = CallCardView(
            caller: caller, phase: phase, waiting: waiting, problem: problem,
            isControlled: { CallControl.isPossible(for: deviceId) },
            give: { [weak self] in self?.give($0) },
            silence: { [weak self] in self?.silence() },
            dismiss: { [weak self] in self?.dismiss() }
        )
        if let hosting, let panel {
            hosting.rootView = view
            place(panel, size: hosting.fittingSize, animated: true)
        } else {
            showPanel(view)
        }
    }

    private func showPanel(_ view: CallCardView) {
        DomoLog("[CallCard] Showing")
        let hosting = FirstClickHostingView(rootView: view)
        let panel = CallCardPanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Over the menu bar panel as well.
        panel.level = NSWindow.Level(NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.contentView = hosting
        self.panel = panel
        self.hosting = hosting

        // Slides in from the right edge, like a notification.
        place(panel, size: hosting.fittingSize, animated: false)
        let target = panel.frame
        if Self.reduceMotion {
            panel.orderFrontRegardless()
            return
        }
        panel.alphaValue = 0
        panel.setFrame(target.offsetBy(dx: 40, dy: 0), display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(target, display: true)
        }
    }

    private func hidePanel() {
        guard let panel else { return }
        DomoLog("[CallCard] Hiding")
        self.panel = nil
        hosting = nil
        if Self.reduceMotion {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        } completionHandler: {
            panel.orderOut(nil)
        }
    }

    /// Top right of the screen in use, under the menu bar, where banners appear.
    private func place(_ panel: NSPanel, size: NSSize, animated: Bool) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let margin: CGFloat = 14
        let frame = NSRect(
            x: visible.maxX - size.width - margin,
            y: visible.maxY - size.height - margin,
            width: size.width, height: size.height
        )
        panel.setFrame(frame, display: true, animate: animated && !Self.reduceMotion)
    }

    private static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            || UserDefaults.standard.bool(forKey: MotionPreference.key)
    }

    #if DEBUG
    /// Demo data: a ringing card that answers itself after a few seconds.
    func showDemo() {
        let caller = Caller(name: "Maya Fernandes", isContact: true, number: "+1 415 555 0134", photo: nil, deviceName: "Pixel 9 Pro")
        ringing(deviceId: "mock_phone", caller: caller)
        Task {
            try? await Task.sleep(for: .seconds(6))
            talking(deviceId: "mock_phone", caller: caller)
        }
    }
    #endif
}

/// Borderless, so it needs telling that it may take clicks.
private final class CallCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Buttons work on the first click, without focusing the panel first.
private final class FirstClickHostingView: NSHostingView<CallCardView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Views

struct CallCardView: View {
    let caller: CallCard.Caller
    let phase: CallCard.Phase
    var waiting: CallControl.Order?
    var problem: String?
    /// Whether it can answer and hang up. Asked while drawing, so the buttons
    /// follow the connection.
    let isControlled: () -> Bool
    let give: (CallControl.Order) -> Void
    let silence: () -> Void
    let dismiss: () -> Void
    /// The buttons have just changed places. A click may still be meant for the
    /// one that was there before.
    @State private var isShuffled = false

    var body: some View {
        Group {
            switch phase {
            case .ringing(let silenced, let isSecond):
                ringing(silenced: silenced, isSecond: isSecond)
            case .onCall(let since):
                onCall(since: since)
            }
        }
        // The card never takes focus, and its buttons shouldn't look disabled for it.
        .environment(\.controlActiveState, .key)
    }

    private func ringing(silenced: Bool, isSecond: Bool) -> some View {
        let canGive = isControlled()
        return VStack(spacing: 10) {
            CallerAvatar(caller: caller, size: 60, pulses: !silenced)
                .padding(.top, 4)
            VStack(spacing: 3) {
                Text(caller.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                if let number = caller.number {
                    Text(number)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Label(news ?? "Incoming call on \(caller.deviceName)",
                      systemImage: problem == nil ? "phone.arrow.down.left.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
            HStack(spacing: 24) {
                if canGive, !isSecond {
                    GlassSquareButton(title: "Decline", systemImage: "phone.down.fill", size: 50, tint: .end) { give(.decline) }
                }
                GlassSquareButton(
                    title: silenced ? "Silenced" : "Silence",
                    systemImage: silenced ? "bell.slash.fill" : "bell.slash",
                    size: 50, action: silence
                )
                .disabled(silenced)
                if canGive {
                    GlassSquareButton(title: "Answer", systemImage: "phone.fill", size: 50, tint: .call) { give(.answer) }
                } else {
                    GlassSquareButton(title: "Dismiss", systemImage: "xmark", size: 50, action: dismiss)
                }
            }
            .disabled(waiting != nil || isShuffled)
        }
        .onChange(of: canGive) { isShuffled = true }
        .task(id: isShuffled) {
            guard isShuffled else { return }
            try? await Task.sleep(for: .milliseconds(700))
            isShuffled = false
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 280)
        .overlay(alignment: .topTrailing) {
            if canGive { dismissButton.padding(6) }
        }
        .floatingPanel()
        .padding(1)
    }

    private func onCall(since: Date) -> some View {
        HStack(spacing: 10) {
            CallerAvatar(caller: caller, size: 32, pulses: false)
            VStack(alignment: .leading, spacing: 0) {
                Text(caller.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Group {
                    if let news {
                        Text(news).foregroundStyle(.secondary)
                    } else {
                        Text(since, style: .timer).foregroundStyle(.green)
                    }
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if isControlled() {
                    Button { give(.hangUp) } label: {
                        ActionSymbol(name: "phone.down.fill", size: 12.5)
                            .frame(width: 34, height: 24)
                            .actionGround(.end, radius: GlassMetrics.innerRadius)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(waiting != nil)
                    .help("Hang up")
                    .accessibilityLabel("Hang up")
                }
                dismissButton
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(width: 250)
        .floatingPanel()
        .padding(1)
    }

    /// In place of what else there is to say about the call.
    private var news: String? {
        if let problem { return problem }
        return switch waiting {
        case .answer: "Answering…"
        case .decline: "Declining…"
        case .hangUp: "Hanging up…"
        case nil: nil
        }
    }

    /// Hides the card; the call goes on.
    private var dismissButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Hide this card")
        .accessibilityLabel("Dismiss")
    }
}

/// The caller's photo, or their initials, with soft rings while it rings.
private struct CallerAvatar: View {
    let caller: CallCard.Caller
    let size: CGFloat
    let pulses: Bool
    @State private var isPulsing = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage(MotionPreference.key) private var domoReduceMotion = false

    private static func radius(_ size: CGFloat) -> CGFloat { max(GlassMetrics.panelRadius, size * 0.12) }

    var body: some View {
        face
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: Self.radius(size)))
            .background {
                if pulses && !systemReduceMotion && !domoReduceMotion {
                    RoundedRectangle(cornerRadius: Self.radius(size))
                        .stroke(.green.opacity(0.5), lineWidth: 2)
                        .scaleEffect(isPulsing ? 1.35 : 1)
                        .opacity(isPulsing ? 0 : 1)
                        .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: isPulsing)
                        .onAppear { isPulsing = true }
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var face: some View {
        if let photo = caller.photo {
            Image(nsImage: photo)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [Color(white: 0.62), Color(white: 0.45)], startPoint: .top, endPoint: .bottom)
                if let initials {
                    Text(initials)
                        .font(.system(size: size * 0.38, weight: .medium, design: .rounded))
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.45))
                }
            }
            .foregroundStyle(.white)
        }
    }

    /// Up to two initials from a contact's name.
    private var initials: String? {
        guard caller.isContact else { return nil }
        let letters = caller.name
            .split(separator: " ")
            .compactMap { $0.first(where: \.isLetter) }
            .prefix(2)
        return letters.isEmpty ? nil : String(letters).uppercased()
    }
}
