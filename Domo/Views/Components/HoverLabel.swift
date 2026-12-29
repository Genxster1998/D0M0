//
//  HoverLabel.swift
//  Domo
//
//  The name of a button that only has a symbol, next to it as soon as the
//  pointer rests there. The Mac's own tooltips take their time, and cover the
//  buttons below.
//

import AppKit
import SwiftUI

extension View {
    /// Keys at the end of the title, as in "Back (⌘[)", are set apart.
    func hoverLabel(_ title: String, at edge: Edge = .bottom) -> some View {
        modifier(HoverLabel(title: title, edge: edge))
    }
}

private struct HoverLabel: ViewModifier {
    let title: String
    let edge: Edge
    @State private var anchor = LabelAnchor()

    func body(content: Content) -> some View {
        content
            .background(AnchorView(anchor: anchor, title: title, edge: edge))
            .onHover { isOver in
                if isOver { HoverLabelPanel.shared.pointerCame(to: anchor) } else { HoverLabelPanel.shared.pointerLeft(anchor) }
            }
            .onDisappear { HoverLabelPanel.shared.pointerLeft(anchor) }
    }
}

/// What a label belongs to, and what it says.
final class LabelAnchor {
    fileprivate(set) weak var view: NSView?
    fileprivate(set) var title = ""
    fileprivate(set) var edge = Edge.bottom

    /// Where it is on the screen.
    fileprivate var frame: CGRect? {
        guard let view, let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }
}

private struct AnchorView: NSViewRepresentable {
    let anchor: LabelAnchor
    let title: String
    let edge: Edge

    func makeNSView(context: Context) -> NSView {
        let view = Marker()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        anchor.view = view
        anchor.edge = edge
        guard anchor.title != title else { return }
        anchor.title = title
        HoverLabelPanel.shared.titleChanged(of: anchor)
        #if DEBUG
        HoverLabelPanel.anchors.add(anchor)
        #endif
    }

    /// Only marks the place.
    private final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// One small window for all labels, as there's only one pointer.
final class HoverLabelPanel {
    static let shared = HoverLabelPanel()

    #if DEBUG
    /// For screenshots, where no pointer moves.
    static let anchors = NSHashTable<LabelAnchor>.weakObjects()
    #endif

    private var panel: NSPanel?
    private var anchor: LabelAnchor?
    private var waiting: Task<Void, Never>?
    private var clicks: Any?
    private var hidden = Date.distantPast
    var isShown: Bool { panel?.isVisible ?? false }
    var frame: CGRect { panel?.frame ?? .zero }

    /// Seconds before the first label, and for how long the next ones come
    /// right away.
    private static let delay = 0.3, grace = 0.5

    func pointerCame(to anchor: LabelAnchor) {
        self.anchor = anchor
        waiting?.cancel()
        if isShown || Date().timeIntervalSince(hidden) < Self.grace { return show() }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.delay))
            if !Task.isCancelled { self?.show() }
        }
    }

    func pointerLeft(_ anchor: LabelAnchor) {
        // The pointer may have come to the next button before it left this one.
        guard self.anchor === anchor else { return }
        self.anchor = nil
        waiting?.cancel()
        waiting = Task { [weak self] in
            // Between two buttons there may be a gap.
            try? await Task.sleep(for: .milliseconds(60))
            if !Task.isCancelled { self?.hide() }
        }
    }

    fileprivate func titleChanged(of anchor: LabelAnchor) {
        if self.anchor === anchor, isShown { show() }
    }

    func hide() {
        waiting?.cancel()
        waiting = nil
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        hidden = Date()
    }

    func show(_ new: LabelAnchor? = nil) {
        if let new { anchor = new }
        guard let anchor, let button = anchor.frame, let window = anchor.view?.window, let screen = window.screen else { return hide() }
        let host = NSHostingView(rootView: HoverLabelFace(title: anchor.title))
        host.safeAreaRegions = []
        let panel = panel ?? Self.makePanel()
        self.panel = panel
        panel.contentView = host
        panel.appearance = window.effectiveAppearance
        panel.setFrame(Self.place(for: host.fittingSize, at: anchor.edge, of: button, in: screen.visibleFrame), display: true)
        // Right above its window, also when that floats itself.
        panel.level = window.level
        panel.order(.above, relativeTo: window.windowNumber)
        // Whoever clicks or types knows what the button is.
        if clicks == nil {
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
                self?.anchor = nil
                self?.hide()
                self?.hidden = .distantPast
                return event
            }
        }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.setAccessibilityElement(false)
        return panel
    }

    /// Next to the button, or at its other side when there's no room.
    nonisolated static func place(for size: CGSize, at edge: Edge, of button: CGRect, in room: CGRect, gap: CGFloat = 5) -> CGRect {
        func spot(at edge: Edge) -> CGRect {
            switch edge {
            case .top: CGRect(x: button.midX - size.width / 2, y: button.maxY + gap, width: size.width, height: size.height)
            case .bottom: CGRect(x: button.midX - size.width / 2, y: button.minY - gap - size.height, width: size.width, height: size.height)
            case .leading: CGRect(x: button.minX - gap - size.width, y: button.midY - size.height / 2, width: size.width, height: size.height)
            case .trailing: CGRect(x: button.maxX + gap, y: button.midY - size.height / 2, width: size.width, height: size.height)
            }
        }
        let isBeside = edge == .leading || edge == .trailing
        func fits(_ frame: CGRect) -> Bool {
            isBeside ? frame.minX >= room.minX && frame.maxX <= room.maxX : frame.minY >= room.minY && frame.maxY <= room.maxY
        }
        let opposite: Edge = switch edge {
        case .top: .bottom
        case .bottom: .top
        case .leading: .trailing
        case .trailing: .leading
        }
        var frame = spot(at: edge)
        if !fits(frame) {
            let other = spot(at: opposite)
            if fits(other) { frame = other }
        }
        frame.origin.x = min(max(frame.minX, room.minX + 2), max(room.maxX - size.width - 2, room.minX)).rounded()
        frame.origin.y = min(max(frame.minY, room.minY + 2), max(room.maxY - size.height - 2, room.minY)).rounded()
        return frame
    }

    /// "Back (⌘[)" as a name and the keys for it.
    nonisolated static func parts(of title: String) -> (name: String, keys: String?) {
        guard title.hasSuffix(")"), let start = title.range(of: " (", options: .backwards) else { return (title, nil) }
        let keys = title[start.upperBound...].dropLast()
        guard let first = keys.first, "⌃⌥⇧⌘⏎⌫⎋".contains(first) else { return (title, nil) }
        return (String(title[..<start.lowerBound]), String(keys))
    }
}

struct HoverLabelFace: View {
    let title: String

    var body: some View {
        let parts = HoverLabelPanel.parts(of: title)
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        HStack(spacing: 6) {
            Text(parts.name)
            if let keys = parts.keys { Text(keys).foregroundStyle(.secondary) }
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 7)
        .frame(height: 20)
        // Readable on whatever is under it.
        .background(Appearance.shared.backdrop.surface.fill.opacity(0.97), in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.18)))
        .fixedSize()
    }
}
