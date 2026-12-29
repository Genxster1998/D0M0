//
//  SectionRail.swift
//  Domo
//
//  The sections of a device, as buttons down the main window's side. It can
//  stay, slide in from the edge when it's wanted, or be gone for good.
//

import SwiftUI

/// Whether the rail's buttons have names.
enum TabBarStyle: String, CaseIterable, Identifiable {
    case icons, labels

    var id: Self { self }

    var title: String {
        switch self {
        case .icons: "Icons only"
        case .labels: "Icons and names"
        }
    }

    /// Settings › General › Main window.
    static let settingKey = "domo_tab_bar_style"
}

extension RailMode {
    /// The main window's rail. The ones of phone windows have a setting of their own.
    static let sectionsKey = "domo_rail_mode"
}

struct SectionRail: View {
    let choice: SectionChoice
    @AppStorage(TabBarStyle.settingKey) private var style: TabBarStyle = .icons
    @AppStorage(RailMode.sectionsKey) private var mode: RailMode = .pinned

    var body: some View {
        VStack(spacing: 2) {
            ForEach(choice.sections) { section in
                Button {
                    choice.appModel.section = section
                } label: {
                    RailLabel(title: section.title, symbol: section.systemImage, badge: choice.badge(for: section), hasTitle: style == .labels)
                }
                .buttonStyle(RailButtonStyle(isOn: choice.current == section))
                .disabled(!choice.isAvailable(section))
                .hoverLabel(style == .icons, section.title)
                .accessibilityLabel(section.title)
            }
            WindowHandle()
            SettingsLink {
                RailLabel(title: "Settings", symbol: "gearshape", hasTitle: style == .labels)
            }
            .buttonStyle(RailButtonStyle())
            .hoverLabel(style == .icons, "Settings (⌘,)")
        }
        .padding(6)
        .frame(width: style == .labels ? 142 : 42)
        .frame(maxHeight: .infinity)
        .contextMenu { RailMenu(mode: $mode, style: $style) }
    }
}

private extension View {
    /// Next to a button without a name.
    @ViewBuilder
    func hoverLabel(_ isNeeded: Bool, _ title: String) -> some View {
        if isNeeded { hoverLabel(title, at: .trailing) } else { self }
    }
}

/// How the rail looks, where it's looked for: on the rail itself.
struct RailMenu: View {
    @Binding var mode: RailMode
    @Binding var style: TabBarStyle

    var body: some View {
        Picker("Show", selection: $mode) {
            ForEach(RailMode.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
        Picker("As", selection: $style) {
            ForEach(TabBarStyle.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

/// The rail while it hides: nothing but a strip at the window's edge, until the
/// pointer gets there.
struct SlidingRail: View {
    let choice: SectionChoice
    @State private var isOut = false
    @State private var hiding: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
                .frame(width: 6)
                .contentShape(.rect)
            if isOut {
                SectionRail(choice: choice)
                    .floatingPanel(radius: Appearance.shared.corners.bar)
                    .padding(6)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(maxHeight: .infinity)
        .onHover { isOver in
            hiding?.cancel()
            if isOver {
                withAnimation(.easeOut(duration: 0.13)) { isOut = true }
            } else {
                // A pointer that only just missed a button comes right back.
                hiding = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeIn(duration: 0.13)) { isOut = false }
                }
            }
        }
    }
}

// MARK: - Buttons

struct RailLabel: View {
    let title: String
    let symbol: String
    var badge = 0
    let hasTitle: Bool

    private var count: String { badge > 99 ? "99+" : "\(badge)" }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 22)
            if hasTitle {
                Text(title)
                    .font(.callout)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if badge > 0 {
                    Text(count)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: 28)
        .overlay(alignment: .topTrailing) {
            if badge > 0, !hasTitle {
                Text(count)
                    .font(.system(size: 8, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 12, minHeight: 11)
                    .background(.tint, in: .rect(cornerRadius: GlassMetrics.innerRadius))
                    .padding(1)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Lit while its section shows, and under the pointer.
struct RailButtonStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isOn: isOn)
    }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let isOn: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        private var fill: AnyShapeStyle {
            if isOn { return AnyShapeStyle.wash(0.16) }
            return AnyShapeStyle(.primary.opacity(configuration.isPressed ? 0.12 : isHovered && isEnabled ? 0.07 : 0))
        }

        var body: some View {
            configuration.label
                .foregroundStyle(isOn ? AnyShapeStyle.mark : AnyShapeStyle(.primary))
                .opacity(isEnabled ? 0.9 : 0.3)
                .background(fill, in: .rect(cornerRadius: GlassMetrics.panelRadius))
                .contentShape(.rect)
                .onHover { isHovered = $0 }
        }
    }
}
