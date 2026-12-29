//
//  Backdrop.swift
//  Domo
//
//  What's behind the content of a window: glass or frost, which let through
//  what is behind the window, with some of the window's own colour over them.
//

import AppKit
import SwiftUI

struct BackdropStyle: Equatable {
    var material: WindowMaterial
    var surface: Surface
    /// How much of the surface's colour covers what shows through, from 0 to 1.
    var cover: Double
    /// Of the window's corners.
    var radius: CGFloat

    var isGlass: Bool { material == .glass || material == .clear }
}

class BackdropView: NSView {
    private let cover = SurfaceView()
    private var effect: NSView?
    private(set) var style: BackdropStyle?

    override init(frame: NSRect) {
        super.init(frame: frame)
        cover.frame = bounds
        cover.autoresizingMask = [.width, .height]
        addSubview(cover)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Only there to be looked at.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func wear(_ new: BackdropStyle) {
        if new.material != style?.material {
            effect?.removeFromSuperview()
            effect = Self.effect(for: new.material)
            if let effect {
                effect.frame = bounds
                effect.autoresizingMask = [.width, .height]
                addSubview(effect, positioned: .below, relativeTo: cover)
            }
        }
        style = new
        if #available(macOS 26, *), let glass = effect as? NSGlassEffectView {
            glass.cornerRadius = new.radius
            glass.tintColor = new.surface.isBlack ? nil : new.surface.tint.map { ($0.color ?? .controlAccentColor).withAlphaComponent(0.25) }
        }
        cover.surface = new.surface
        cover.alphaValue = new.cover
    }

    private static func effect(for material: WindowMaterial) -> NSView? {
        if material == .solid { return nil }
        if #available(macOS 26, *), material != .frosted {
            let glass = NSGlassEffectView()
            glass.style = material == .clear ? .clear : .regular
            return glass
        }
        let frost = NSVisualEffectView()
        frost.material = .hudWindow
        frost.blendingMode = .behindWindow
        // Windows in the background stay as they are.
        frost.state = .active
        return frost
    }
}

/// Nothing but a colour, which follows light and dark.
private final class SurfaceView: NSView {
    var surface = Surface() {
        didSet { if surface != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = surface.color.cgColor }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

extension NSWindow {
    /// Lets through what's behind the window, if its backdrop does.
    func wear(_ style: BackdropStyle) {
        // Without a title bar, an opaque window would have square corners.
        let isSolid = style.material == .solid && styleMask.contains(.titled)
        isOpaque = isSolid
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backgroundColor = isSolid ? style.surface.color : .clear
        }
        titlebarAppearsTransparent = true
        setCorners(to: style.radius)
    }
}

// MARK: - SwiftUI

extension View {
    /// The look from Settings › Appearance, for everything in a window.
    func windowLook() -> some View { modifier(WindowLook()) }
}

private struct WindowLook: ViewModifier {
    func body(content: Content) -> some View {
        let look = Appearance.shared
        content
            .compactControls()
            .tint(look.tintColor)
            .background { WindowBackdrop(style: look.backdrop).ignoresSafeArea() }
    }
}

/// The backdrop as a view, which also sets up the window that it's in.
struct WindowBackdrop: NSViewRepresentable {
    let style: BackdropStyle

    func makeNSView(context: Context) -> DressingView { DressingView() }
    func updateNSView(_ view: DressingView, context: Context) { view.wear(style) }

    final class DressingView: BackdropView {
        private var watch: NSKeyValueObservation?
        private var isDressing = false

        override func wear(_ new: BackdropStyle) {
            super.wear(new)
            dress()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            dress()
            // SwiftUI gives its windows a background too, whenever it likes.
            watch = window?.observe(\.backgroundColor) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.dress() }
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            dress()
        }

        private func dress() {
            guard let window, let style, !isDressing else { return }
            isDressing = true
            window.wear(style)
            isDressing = false
        }
    }
}
