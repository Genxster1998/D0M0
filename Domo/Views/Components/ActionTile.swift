//
//  ActionTile.swift
//  Domo
//
//  What buttons look like that reach somebody: a call is as green as FaceTime,
//  a message as blue as the App Store, and red ends things. They're Liquid
//  Glass, or painted in the same colours where there's none.
//

import AppKit
import SwiftUI

enum ActionTint {
    case call, message, end
    /// Clear glass, for whatever else there is to do.
    case clear

    /// Not for somebody who wants things solid, in here or on the whole Mac.
    static var isGlass: Bool {
        if #available(macOS 26, *) { return Appearance.shared.material != .solid && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
        return false
    }

    /// From the top to the bottom, as Apple's own icons have them.
    fileprivate var colors: [(red: Double, green: Double, blue: Double)] {
        switch self {
        case .call: [(0.28, 0.93, 0.34), (0.14, 0.78, 0.18)]
        case .message: [(0, 0.47, 0.93), (0.08, 0.28, 0.88)]
        case .end: [(1, 0.36, 0.32), (0.88, 0.13, 0.11)]
        case .clear: []
        }
    }
}

extension View {
    /// Puts the glass behind a button's white symbol. Its corners are those of
    /// panels if not given, and `isLit` is for the pointer.
    func actionGround(_ tint: ActionTint, radius: CGFloat? = nil, isLit: Bool = false) -> some View {
        modifier(ActionGround(tint: tint, radius: radius ?? GlassMetrics.panelRadius, isLit: isLit))
    }
}

private struct ActionGround: ViewModifier {
    let tint: ActionTint
    let radius: CGFloat
    let isLit: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let symbol = content.opacity(isEnabled ? 1 : 0.5), isGlass = ActionTint.isGlass
        let paint = ActionPaint(tint: tint, radius: radius, isLit: isLit, isUnderGlass: isGlass).opacity(isEnabled ? 1 : 0.45)
        if #available(macOS 26, *), isGlass {
            // Clear glass over the colour: it bends that at its edges, and stands
            // out on everything. With the colour in the glass itself, blue on
            // blue could hardly be seen.
            symbol
                .glassEffect(.clear.interactive(isEnabled), in: .rect(cornerRadius: radius))
                // White symbols need the darker kind.
                .environment(\.colorScheme, .dark)
                .background { paint }
        } else {
            symbol.background { paint }
        }
    }
}

/// Lit from above like Apple's own icons, with an edge that shines like glass.
struct ActionPaint: View {
    let tint: ActionTint
    let radius: CGFloat
    var isLit = false
    var isUnderGlass = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        if isUnderGlass, tint == .clear {
            shape.fill(.white.opacity(isLit ? 0.14 : 0))
        } else {
            shape
                .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                .overlay(shape.fill(.white.opacity(isLit ? 0.12 : 0)))
                .overlay(shape.strokeBorder(Self.edge, lineWidth: 0.75))
        }
    }

    private var colors: [Color] {
        guard !tint.colors.isEmpty else { return [.white.opacity(0.3), .white.opacity(0.16)] }
        // Glass makes everything a bit brighter, by about this much.
        func level(_ value: Double) -> Double { isUnderGlass ? max((value - 0.07) / 1.06, 0) : value }
        return tint.colors.map { Color(red: level($0.red), green: level($0.green), blue: level($0.blue)) }
    }

    /// Light falls on it from above, and a bit of it comes back from below.
    private static let edge = LinearGradient(stops: [
        .init(color: .white.opacity(0.85), location: 0), .init(color: .white.opacity(0.35), location: 0.25),
        .init(color: .white.opacity(0.25), location: 0.75), .init(color: .white.opacity(0.5), location: 1),
    ], startPoint: .top, endPoint: .bottom)
}

/// White, and a bit clearer towards the bottom.
struct ActionSymbol: View {
    let name: String
    let size: CGFloat
    var weight = Font.Weight.semibold

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(LinearGradient(colors: [.white, .white.opacity(0.85)], startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.22), radius: 0.5, y: 0.5)
    }
}

/// A small button like that, for bars and next to text fields.
struct ActionButton: View {
    let title: String
    let symbol: String
    let tint: ActionTint
    var size: CGFloat = 24
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ActionSymbol(name: symbol, size: size * 0.48)
                .frame(width: size, height: size)
                .actionGround(tint, isLit: isHovered && isEnabled)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel(title)
        .accessibilityLabel(title)
    }
}

/// A button that floats over the end of a list, as the one that clears the
/// Mac's own notifications does.
struct PillButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    static let height: CGFloat = 26

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: Self.height)
                .modifier(PillGlass(isLit: isHovered))
                .contentShape(.capsule)
        }
        .buttonStyle(PillStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }

    private struct PillGlass: ViewModifier {
        let isLit: Bool

        func body(content: Content) -> some View {
            let ground = content.background(.primary.opacity(isLit ? 0.18 : 0.08), in: .capsule).glassInk()
            if #available(macOS 26, *), Appearance.shared.material != .solid {
                ground.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                ground
                    .background(.regularMaterial, in: .capsule)
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.18), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            }
        }
    }

    private struct PillStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }
}
