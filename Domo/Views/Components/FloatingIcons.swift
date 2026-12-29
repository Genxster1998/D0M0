//
//  FloatingIcons.swift
//  Domo
//
//  Small tiles that pop up over the end of a row, one after the other: what
//  can be done with whoever or whatever is in it.
//

import SwiftUI

struct FloatingIcon: Identifiable {
    enum Face {
        case symbol(String, ActionTint)
        /// Its own icon.
        case app(PhoneApp, AppCatalog)
    }

    let id: String
    /// What it does, with the keys for that.
    let title: String
    let face: Face
    /// Said next to the symbol while it waits for a second click.
    var question: String?
    /// To choose from first.
    var choices: [String] = []
    /// Gets what was chosen.
    let action: (String?) -> Void
}

struct FloatingIcons: View {
    let icons: [FloatingIcon]

    static let size: CGFloat = 26
    private static let spacing: CGFloat = 5
    static func width(for icons: [FloatingIcon]) -> CGFloat {
        guard !icons.isEmpty else { return 0 }
        let row = CGFloat(icons.count) * (size + spacing) - spacing
        return icons.contains { $0.question != nil } ? max(row, 60) : row
    }

    var body: some View {
        // One that asks back takes the place of all of them, and so stays under
        // the pointer.
        let asking = icons.first { $0.question != nil }?.id, width = Self.width(for: icons)
        HStack(spacing: Self.spacing) {
            ForEach(Array(icons.enumerated()), id: \.element.id) { index, icon in
                if asking == nil || asking == icon.id {
                    FloatingTile(icon: icon, order: index, width: asking == nil ? Self.size : width)
                        .transition(.asymmetric(insertion: .identity, removal: .scale(scale: 0.3).combined(with: .opacity)))
                }
            }
        }
        .frame(width: width, alignment: .trailing)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: asking)
    }
}

private struct FloatingTile: View {
    let icon: FloatingIcon
    let order: Int
    let width: CGFloat
    @State private var isIn = false
    @State private var isHovered = false
    /// How often the pointer came. The symbol moves every time.
    @State private var visits = 0
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        tile
            .scaleEffect(scale)
            // Glass that turns would be drawn many times as large. There, only
            // the symbol does.
            .rotationEffect(isGlass ? .zero : turn)
            .offset(shift)
            .opacity(isIn || (isGlass && !isCalm) ? 1 : 0)
            .animation(entrance, value: isIn)
            .animation(.spring(response: 0.24, dampingFraction: 0.55), value: isHovered)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: icon.question)
            .onAppear { isIn = true }
    }

    /// Glass brings its own shadow, and can't be seen through half.
    @ViewBuilder
    private var tile: some View {
        if isGlass {
            button
        } else {
            button.shadow(color: .black.opacity(isHovered ? 0.4 : 0.25), radius: isHovered ? 4 : 1.5, y: isHovered ? 2.5 : 1)
        }
    }

    private var isGlass: Bool {
        if case .symbol = icon.face { ActionTint.isGlass } else { false }
    }

    private var button: some View {
        Group {
            if icon.choices.isEmpty {
                Button { icon.action(nil) } label: { face }
                    .buttonStyle(TileStyle())
            } else {
                Menu {
                    ForEach(icon.choices, id: \.self) { choice in
                        Button(choice) { icon.action(choice) }
                    }
                } label: { face }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
        }
        .onHover { isOver in
            isHovered = isOver
            if isOver, !isCalm { visits += 1 }
        }
        .hoverLabel(icon.title)
        .accessibilityLabel(icon.title)
    }

    /// They fly in from the row's end, turning and a bit too far.
    private var isAway: Bool { !isIn && !isCalm }
    private var isLifted: Bool { isHovered && !isCalm }
    private var scale: CGFloat { isAway ? (isGlass ? 0.01 : 0.2) : isLifted ? 1.14 : 1 }
    private var turn: Angle { .degrees(isAway ? 40 : 0) }
    private var shift: CGSize { CGSize(width: isAway ? 22 : 0, height: isLifted ? -1 : 0) }
    private var entrance: Animation { .spring(response: 0.38, dampingFraction: 0.58).delay(Double(order) * 0.055) }

    @ViewBuilder
    private var face: some View {
        switch icon.face {
        case .symbol(let name, let tint):
            HStack(spacing: 4) {
                ActionSymbol(name: name, size: 13)
                    .symbolEffect(.wiggle, value: visits)
                    .rotationEffect(isGlass ? turn : .zero)
                if let question = icon.question {
                    Text(question)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .frame(width: width, height: FloatingIcons.size)
            .actionGround(tint, radius: GlassMetrics.panelRadius == 0 ? 0 : GlassMetrics.panelRadius + 2, isLit: isHovered)
            .contentShape(.rect)
        case .app(let app, let catalog):
            // Icons have a margin, and the other tiles don't.
            AppIcon(app: app, catalog: catalog, size: FloatingIcons.size / AppIcon.share)
                .frame(width: width, height: FloatingIcons.size)
                .contentShape(.rect)
        }
    }

    private struct TileStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.86 : 1)
                .animation(.spring(response: 0.18, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }
}
