//
//  Glass.swift
//  Domo
//
//  Domo's surfaces: flat panels with a hairline edge, small corners, and
//  little space between things. What floats over other content (the call card,
//  the side buttons of a phone window) is made of the same as the windows.
//

import SwiftUI

enum GlassMetrics {
    /// Of anything with corners inside a window: Settings › Appearance.
    static var panelRadius: CGFloat { Appearance.shared.corners.panel }
    /// Of what's inside of that, such as a picture.
    static var innerRadius: CGFloat { max(panelRadius - 1, 0) }
    /// Glass looks like little more than a smudge with corners as small as those.
    static var glassRadius: CGFloat {
        switch Appearance.shared.corners {
        case .square: 0
        case .small: 7
        case .round: 14
        }
    }
    static let borderWidth: CGFloat = 1
    /// Around and between the panels of a page.
    static let pagePadding: CGFloat = 12
    static let spacing: CGFloat = 12
    /// In front of a row's text, and before the lines between rows.
    static let rowInset: CGFloat = 10
    /// Of the bar at the top of a section.
    static let barHeight: CGFloat = 38
}

extension View {
    /// A panel on a window's background.
    func glassPanel() -> some View { modifier(Panel()) }

    /// A panel that floats over other things, which show through it as they do
    /// through windows. Its corners are those of other panels if not given.
    func floatingPanel(radius: CGFloat? = nil) -> some View { modifier(FloatingPanel(radius: radius ?? GlassMetrics.panelRadius)) }

    /// A text field's container.
    func glassCapsule() -> some View {
        background(.primary.opacity(0.05), in: .rect(cornerRadius: GlassMetrics.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: GlassMetrics.panelRadius).strokeBorder(.separator, lineWidth: GlassMetrics.borderWidth))
    }

    /// A small text button.
    func glassButton() -> some View { usualButtons() }
}

private struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        let style = Appearance.shared.backdrop
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        content
            .background(.primary.opacity(0.035), in: shape)
            // A window that lets most things through doesn't do so behind what
            // there is to read.
            .background(style.surface.fill.opacity(max(0.5 - style.cover, 0)), in: shape)
            .overlay(shape.strokeBorder(.separator, lineWidth: GlassMetrics.borderWidth))
    }
}

private struct FloatingPanel: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        let style = Appearance.shared.backdrop
        let shape = RoundedRectangle(cornerRadius: radius)
        // What's right under a panel is busier than what's behind a window, but
        // the panel is smaller too.
        let covered = content
            .environment(\.isOnGlass, true)
            .glassInk()
            .background(style.surface.fill.opacity(style.material == .solid ? 1 : style.cover * 0.8), in: shape)
        if #available(macOS 26, *), style.isGlass {
            covered.glassEffect(style.material == .clear ? .clear : .regular, in: shape)
        } else {
            covered
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: GlassMetrics.borderWidth))
        }
    }
}

/// A large square button with a caption under it, for the call card.
struct GlassSquareButton: View {
    let title: String
    let systemImage: String
    var size: CGFloat = 34
    /// Glass of that colour, if given.
    var tint: ActionTint?
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 3) {
            Button(action: action) {
                face
                    .contentShape(.rect)
                    .accessibilityLabel(title)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .help(title)
    }

    @ViewBuilder
    private var face: some View {
        // Small corners would look sharp on something this large.
        let isLit = isHovered && isEnabled, radius = GlassMetrics.panelRadius == 0 ? 0 : max(GlassMetrics.panelRadius, size * 0.14)
        if let tint {
            ActionSymbol(name: systemImage, size: size * 0.42, weight: .medium)
                .frame(width: size, height: size)
                .actionGround(tint, radius: radius, isLit: isLit)
        } else {
            let shape = RoundedRectangle(cornerRadius: radius)
            Image(systemName: systemImage)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: size * 0.38, weight: .medium))
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: size, height: size)
                .background(.primary.opacity(isLit ? 0.14 : 0.07), in: shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: GlassMetrics.borderWidth))
        }
    }
}

/// A small heading over a panel.
struct PanelHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            trailing
                .font(.caption)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Pages

/// The row at the top of a section: what it is, and what to do there.
struct PaneBar<Trailing: View>: View {
    let title: String
    var subtitle = ""
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout.weight(.semibold))
                .fixedSize()
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(subtitle)
            Spacer(minLength: 4)
            trailing
                .fixedSize()
        }
        .padding(.horizontal, GlassMetrics.pagePadding)
        .frame(height: GlassMetrics.barHeight)
    }
}

/// A device section: its bar, and panels that scroll under it.
struct GlassPage<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, subtitle: String,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneBar(title: title, subtitle: subtitle) { trailing }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.spacing) { content }
                    .padding(GlassMetrics.pagePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A titled panel, with an optional note under it.
struct GlassSection<Trailing: View, Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, footer: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PanelHeader(title) { trailing }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel()
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

extension View {
    /// Padding for a row inside a panel.
    func glassRow() -> some View {
        padding(.horizontal, GlassMetrics.rowInset)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The line between two rows of a panel.
struct RowDivider: View {
    var body: some View { Divider().padding(.leading, GlassMetrics.rowInset) }
}

enum DeviceSymbols {
    /// A battery symbol for a level, with a bolt while charging.
    static func battery(_ percent: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
