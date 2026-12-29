//
//  SwipeAway.swift
//  Domo
//
//  Rows that go away when they are swiped aside, with two fingers on a
//  trackpad or by dragging them.
//

import AppKit
import SwiftUI

/// One swipe. It only counts once it goes sideways, as lists scroll the other way.
nonisolated struct Swipe: Equatable {
    enum Course { case undecided, sideways, upright }

    private(set) var course = Course.undecided
    private(set) var distance: CGFloat = 0
    private var height: CGFloat = 0
    private var speed: CGFloat = 0

    mutating func move(x: CGFloat, y: CGFloat) {
        distance += x
        height += y
        speed = x
        if course == .undecided, max(abs(distance), abs(height)) >= 3 { course = abs(distance) > abs(height) ? .sideways : .upright }
    }

    /// Far enough, or a flick.
    func isEnough(for width: CGFloat) -> Bool {
        guard course == .sideways else { return false }
        return abs(distance) > width * 0.35 || (abs(distance) > 30 && abs(speed) > 12 && (speed > 0) == (distance > 0))
    }
}

extension View {
    func swipesAway(_ isEnabled: Bool, perform action: @escaping () -> Void) -> some View {
        modifier(SwipeAway(isEnabled: isEnabled, action: action))
    }
}

private struct SwipeAway: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 300
    @State private var fingers = Fingers()
    @State private var drag = Swipe()
    @Environment(\.accessibilityReduceMotion) private var isCalm

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .opacity(1 - min(abs(offset) / width, 1) * 0.8)
            .contentShape(.rect)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
            .highPriorityGesture(dragging, including: isEnabled ? .all : .subviews)
            .onHover { isInside in
                if isInside, isEnabled { fingers.follow(onMove: show, onEnd: end) } else { fingers.leave() }
            }
            .onDisappear { fingers.stop() }
    }

    private var dragging: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                drag.move(x: value.translation.width - drag.distance, y: drag.course == .undecided ? value.translation.height : 0)
                show(drag)
            }
            .onEnded { _ in
                end(drag)
                drag = Swipe()
            }
    }

    private func show(_ swipe: Swipe) {
        if swipe.course == .sideways { offset = swipe.distance }
    }

    private func end(_ swipe: Swipe) {
        guard swipe.isEnough(for: width) else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
            return
        }
        withAnimation(.easeOut(duration: isCalm ? 0 : 0.18)) { offset = swipe.distance > 0 ? width : -width } completion: {
            action()
            // Still there if the phone keeps it.
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
            }
        }
    }
}

/// Two fingers on the trackpad, over one row. SwiftUI only tells lists of them.
private final class Fingers {
    private var monitor: Any?
    private var swipe: Swipe?
    /// From before it was clear where the fingers go, for the list if it's up or down.
    private var held: [NSEvent] = []
    private var isInside = false
    private var onMove: (Swipe) -> Void = { _ in }
    private var onEnd: (Swipe) -> Void = { _ in }

    func follow(onMove: @escaping (Swipe) -> Void, onEnd: @escaping (Swipe) -> Void) {
        isInside = true
        self.onMove = onMove
        self.onEnd = onEnd
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.take(event) } ? nil : event
        }
    }

    /// A swipe that began here still ends here.
    func leave() {
        isInside = false
        if swipe == nil { stop() }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        swipe = nil
        held = []
    }

    /// True if nobody else should get it.
    private func take(_ event: NSEvent) -> Bool {
        if event.phase == .began { swipe = isInside ? Swipe() : nil }
        guard var swipe, !event.phase.isEmpty else { return false }
        let isOver = event.phase == .ended || event.phase == .cancelled
        if !isOver { swipe.move(x: event.scrollingDeltaX, y: event.scrollingDeltaY) }
        self.swipe = swipe
        switch swipe.course {
        case .undecided where !isOver:
            held.append(event)
            return true
        case .sideways:
            held = []
            if isOver { finish(swipe) } else { onMove(swipe) }
            return true
        case .undecided, .upright:
            let earlier = held
            held = []
            self.swipe = nil
            for event in earlier { event.window?.sendEvent(event) }
            if !isInside { stop() }
            return false
        }
    }

    private func finish(_ last: Swipe) {
        swipe = nil
        onEnd(last)
        if !isInside { stop() }
    }
}
