//
//  PureGlass.swift
//  Domo
//
//  Buttons as the Mac's own apps have them: glass that takes its colour from
//  what's behind it, with plain symbols on it. Colour is only added when
//  somebody chooses one in Settings › Appearance.
//

import Foundation
import SwiftUI

extension AnyShapeStyle {
    /// For symbols that stand out: the chosen colour, or none.
    static var mark: AnyShapeStyle { Appearance.shared.isPure ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint) }

    /// For lines over a photo, which are hard to see without a colour.
    static var outline: AnyShapeStyle { Appearance.shared.isPure ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tint) }

    /// A thin layer of the same behind something that is selected.
    static func wash(_ share: Double) -> AnyShapeStyle {
        Appearance.shared.isPure ? AnyShapeStyle(.primary.opacity(share * 0.8)) : AnyShapeStyle(.tint.opacity(share))
    }
}

nonisolated private struct GroundKey: EnvironmentKey {
    static let defaultValue = false
}

nonisolated extension EnvironmentValues {
    /// Something behind this is glass already. More of it on top would only
    /// look muddy.
    var isOnGlass: Bool {
        get { self[GroundKey.self] }
        set { self[GroundKey.self] = newValue }
    }
}

/// Glass turns the usual text colour black or white by itself, for what it
/// takes to be behind it, and in a dark window that could end up black. This
/// goes by the window instead. Also for `.primary` and `.secondary` inside.
private struct GlassInk: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.foregroundStyle(Color.glassInk(in: scheme)) }
}

extension Color {
    static func glassInk(in scheme: ColorScheme) -> Color { Color(white: scheme == .dark ? 1 : 0, opacity: 0.88) }
}

extension View {
    /// Before the glass: what's on it can be read.
    func glassInk() -> some View { modifier(GlassInk()) }

    /// What's behind a button in the style of glass. One that is on is filled.
    func glassGround(isOn: Bool = false, isLit: Bool = false, radius: CGFloat? = nil) -> some View {
        modifier(GlassGround(isOn: isOn, isLit: isLit, radius: radius ?? GlassMetrics.glassRadius))
    }

    /// Several buttons on a single piece of glass, as in the Mac's toolbars.
    func glassGroup() -> some View { modifier(GlassGroup()) }

    /// Buttons with text on them, if they say nothing else.
    func usualButtons() -> some View { modifier(UsualButtons()) }

    /// What's chosen in a menu is written in the colour of switches, which can
    /// hardly be read when that is grey.
    func menuText() -> some View { tint(Appearance.shared.isPure ? Color.primary : Appearance.shared.tintColor) }

    /// Buttons without anything behind them.
    func bareButtons() -> some View { modifier(BareButtons()) }

    /// The one that goes on with what a page is about.
    func mainButton() -> some View { modifier(MainButton()) }
}

private struct GlassGround: ViewModifier {
    let isOn: Bool
    let isLit: Bool
    let radius: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isOnGlass) private var isOnGlass
    @Environment(\.colorScheme) private var scheme

    /// As in Control Center, what is on stands out as much as can be. That takes
    /// a colour of its own: glass would mix it with what's behind.
    private var onFill: AnyShapeStyle {
        guard Appearance.shared.isPure else { return AnyShapeStyle(.tint) }
        let isLit = isLit && isEnabled
        return AnyShapeStyle(scheme == .dark ? Color(white: 0.96, opacity: isLit ? 1 : 0.9) : Color(white: 0.16, opacity: isLit ? 0.95 : 0.85))
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        let isLit = isLit && isEnabled, hasGlass = Appearance.shared.usesGlass && !isOnGlass && !isOn
        let fill = isOn ? onFill : AnyShapeStyle(.primary.opacity(isLit ? 0.1 : isOnGlass || hasGlass ? 0 : 0.045))
        let filled = content.background(fill, in: shape).glassInk()
        if #available(macOS 26, *), hasGlass {
            filled.glassEffect(.regular.interactive(isEnabled), in: shape)
        } else {
            filled
        }
    }
}

private struct GlassGroup: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *), Appearance.shared.usesGlass {
            content
                .environment(\.isOnGlass, true)
                .glassInk()
                .glassEffect(.regular, in: .rect(cornerRadius: GlassMetrics.glassRadius))
        } else {
            content
        }
    }
}

private struct UsualButtons: ViewModifier {
    func body(content: Content) -> some View {
        if Appearance.shared.isPure {
            content.buttonStyle(PureButtonStyle())
        } else if #available(macOS 26, *), Appearance.shared.usesGlass {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct MainButton: ViewModifier {
    func body(content: Content) -> some View {
        if Appearance.shared.isPure {
            content.buttonStyle(PureButtonStyle(isMain: true))
        } else if #available(macOS 26, *), Appearance.shared.usesGlass {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct BareButtons: ViewModifier {
    func body(content: Content) -> some View {
        if Appearance.shared.isPure {
            content.buttonStyle(BareButtonStyle())
        } else {
            content.buttonStyle(.borderless)
        }
    }
}

/// Clear glass, or a plain ground without it. The Mac's own styles take on the
/// colour that switches and sliders need: a grey slab, or dark grey text.
struct PureButtonStyle: ButtonStyle {
    var isMain = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isMain: isMain) }

    private struct Face: View {
        let configuration: Configuration
        let isMain: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isOnGlass) private var isOnGlass
        @Environment(\.controlSize) private var size
        @Environment(\.colorScheme) private var scheme

        /// No glass of its own.
        private var isFlat: Bool { isOnGlass || !Appearance.shared.usesGlass }

        /// On a panel of glass, the usual colours take on what shows through it
        /// and look as if the button were disabled. These are what they are.
        private var ink: Color {
            guard isFlat else { return .glassInk(in: scheme) }
            return (scheme == .dark) != isMain ? .white : .black
        }
        private var ground: Color {
            guard isFlat else { return .clear }
            return scheme == .dark ? Color(white: 1, opacity: isMain ? 0.92 : 0.2) : Color(white: 0, opacity: isMain ? 0.82 : 0.1)
        }

        private var measures: (text: CGFloat, height: CGFloat, side: CGFloat) {
            switch size {
            case .mini: (10, 18, 7)
            case .small: (12, 22, 9)
            case .regular: (13, 26, 12)
            default: (13, 32, 16)
            }
        }

        var body: some View {
            configuration.label
                .font(.system(size: measures.text, weight: isMain ? .semibold : .medium))
                .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(ink))
                .lineLimit(1)
                .padding(.horizontal, measures.side)
                .frame(minHeight: measures.height)
                // There's nothing else to see it by.
                .background(ground, in: .rect(cornerRadius: GlassMetrics.glassRadius))
                .glassGround(isLit: isHovered || configuration.isPressed)
                .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}

/// Nothing but a symbol or text.
private struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.5 : isHovered ? 1 : 0.8)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}

/// How far something is. The Mac's own bar always has the accent colour.
struct ProgressLine: View {
    /// From 0 to 1.
    let value: Double

    var body: some View {
        let share = min(max(value, 0), 1)
        Capsule()
            .fill(.primary.opacity(0.14))
            .overlay(alignment: .leading) {
                GeometryReader { room in
                    Capsule().fill(AnyShapeStyle.mark).frame(width: room.size.width * CGFloat(share))
                }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(share.formatted(.percent.precision(.fractionLength(0))))
    }
}

/// A symbol with its name under it, as in the panel under the menu bar icon.
struct TileButton: View {
    let title: String
    let symbol: String
    let help: String
    var isOn = false
    var isBusy = false
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.pulse, isActive: isBusy)
                    .frame(height: 16)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .opacity(isOn ? 1 : 0.8)
            }
            .foregroundStyle(ink)
            .opacity(isEnabled ? 1 : 0.4)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .glassGround(isOn: isOn, isLit: isHovered)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var ink: AnyShapeStyle {
        guard isOn else { return .mark }
        return AnyShapeStyle(Appearance.shared.isPure && scheme == .dark ? Color(white: 0.1) : .white)
    }
}
