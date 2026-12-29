//
//  AppearanceSettings.swift
//  Domo
//
//  Settings › Appearance: how Domo's windows look, and what's around the
//  picture of a phone window. Everything shows right away, in open windows too.
//

import SwiftUI

struct AppearanceSettings: View {
    @Bindable private var look = Appearance.shared
    @Bindable private var windows = MirrorSettings.shared
    /// Which kind of window the side buttons are being chosen for.
    @State private var kind = MirrorSession.Kind.screen

    var body: some View {
        Form {
            Section("Theme") {
                HStack(spacing: 10) {
                    ForEach(Theme.allCases) { theme in
                        ThemeTile(theme: theme, isChosen: look.theme == theme) { look.theme = theme }
                    }
                }
                .padding(.vertical, 3)
            }

            Section {
                ChoiceRow(title: "Background", selection: $look.material, choices: WindowMaterial.choices, name: \.title)
                LabeledContent("Translucency") {
                    HStack(spacing: 8) {
                        Slider(value: $look.translucency, in: 0...1)
                            .frame(width: 150)
                        Text(look.translucency, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
                .disabled(look.material == .solid)
                LabeledContent("Color") {
                    HStack(spacing: 3) {
                        ForEach(TintChoice.allCases) { tint in
                            Swatch(tint: tint, isChosen: look.tint == tint) { look.tint = tint }
                        }
                    }
                }
                Toggle("Color windows too", isOn: $look.tintsWindows)
                    .disabled(look.isBlack || look.isPure)
                ChoiceRow(title: "Corners", selection: $look.corners, choices: CornerStyle.allCases, name: \.title, isSegmented: true)
            } header: {
                Text("Windows")
            } footer: {
                if look.isBlack { Text("Pitch black has a translucency of its own. At 0%, windows are as black as the screen gets.") }
            }

            Section("Phone windows") {
                ChoiceRow(title: "Title bar",
                          detail: windows.barMode == .hidden
                              ? "To move a window, drag it with ⌘ held down."
                              : "A hidden one slides in when the pointer gets to the top.",
                          selection: $windows.barMode, choices: RailMode.allCases, name: \.title)
                ChoiceRow(title: "Side buttons",
                          detail: windows.railMode == .hidden
                              ? "⇧⌘S brings them back."
                              : "Hidden ones slide in over the picture when the pointer gets to that side.",
                          selection: $windows.railMode, choices: RailMode.allCases, name: \.title)
                ChoiceRow(title: "Side", selection: $windows.railSide, choices: RailSide.allCases, name: \.title, isSegmented: true)
                    .disabled(windows.railMode == .hidden)
            }

            Section {
                ChoiceRow(title: "Style", selection: $look.buttons, choices: ButtonLook.allCases, name: \.title, isSegmented: true)
                ChoiceRow(title: "Size", detail: "At the side of phone windows.", selection: $look.buttonSize, choices: ButtonSize.allCases, name: \.title, isSegmented: true)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("At the side of")
                        Spacer()
                        Picker("At the side of", selection: $kind) {
                            Text("The phone's screen").tag(MirrorSession.Kind.screen)
                            Text("App windows").tag(MirrorSession.Kind.app)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                        ForEach(Array(MirrorAction.choices(for: kind).joined())) { action in
                            ChoiceTile(name: action.shortTitle, symbol: action.symbol, isShown: windows.shows(action, in: kind)) {
                                windows.setShows(!windows.shows(action, in: kind), action, in: kind)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("Buttons")
            } footer: {
                Text("The “…” button at the side has everything, whatever is chosen here.")
            }

            Section {
                LabeledContent("Everything on this page") {
                    Button("Reset") {
                        look.reset()
                        windows.resetWindows()
                    }
                }
            }
        }
        .formStyle(.compact)
    }
}

// MARK: - Theme

/// A small window in the colours of a theme.
private struct ThemeTile: View {
    let theme: Theme
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 5) {
                picture
                    .frame(height: 52)
                    .clipShape(.rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.18), lineWidth: 1))
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AnyShapeStyle.mark, lineWidth: 2).opacity(isChosen ? 1 : 0))
                Text(theme.title)
                    .font(.caption.weight(isChosen ? .semibold : .regular))
                    .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder
    private var picture: some View {
        let light = ThemePicture(ground: Color(white: 0.95), ink: .black), dark = ThemePicture(ground: Color(white: 0.17), ink: .white)
        switch theme {
        case .light: light
        case .dark: dark
        case .black: ThemePicture(ground: .black, ink: .white)
        case .system:
            light.overlay {
                dark.mask {
                    HStack(spacing: 0) {
                        Color.clear
                        Color.black
                    }
                }
            }
        }
    }
}

private struct ThemePicture: View {
    let ground: Color
    let ink: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 5, height: 5) }
            }
            .padding(.bottom, 1)
            line(0.45, .tint)
            line(0.8, ink.opacity(0.35))
            line(0.62, ink.opacity(0.2))
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ground)
    }

    private func line(_ share: CGFloat, _ style: some ShapeStyle) -> some View {
        GeometryReader { geometry in
            Capsule().fill(style).frame(width: geometry.size.width * share)
        }
        .frame(height: 4)
    }
}

// MARK: - Colour

private struct Swatch: View {
    let tint: TintChoice
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            fill
                .clipShape(.circle)
                .frame(width: 13, height: 13)
                .padding(3)
                .overlay { if isChosen { Circle().strokeBorder(.primary.opacity(0.75), lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .hoverLabel(tint.title)
        .accessibilityLabel(tint.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder
    private var fill: some View {
        if tint == .pure {
            Image(systemName: "circle.slash").resizable().foregroundStyle(.secondary)
        } else if let color = tint.color {
            Color(nsColor: color)
        } else {
            AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center)
        }
    }
}

// MARK: - Buttons at the side

private extension MirrorAction {
    /// The menu's titles say what happens; here there's less room for it.
    var shortTitle: String {
        switch self {
        case .screenOff: "Phone Screen Off"
        case .sendFiles: "Send Files"
        default: title
        }
    }
}

/// One of the buttons to choose from: coloured if it's there, dimmed if not.
struct ChoiceTile: View {
    let name: String
    let symbol: String
    let isShown: Bool
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        Button(action: toggle) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: ButtonSize.small.symbol, weight: .medium))
                    .foregroundStyle(isShown ? AnyShapeStyle.mark : AnyShapeStyle(.primary))
                    .frame(width: ButtonSize.small.side)
                Text(name)
                    .font(.callout)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
            }
            .opacity(isShown ? 1 : 0.5)
            .padding(.horizontal, 4)
            .frame(height: 28)
            .background(isShown ? AnyShapeStyle.wash(isHovered ? 0.24 : 0.16) : AnyShapeStyle(.primary.opacity(isHovered ? 0.08 : 0.03)), in: shape)
            .overlay(shape.strokeBorder(AnyShapeStyle.wash(isShown ? 0.4 : 0), lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isShown ? "Leave out \(name)" : "Show \(name)")
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    AppearanceSettings()
        .frame(width: 480, height: 900)
}
#endif
