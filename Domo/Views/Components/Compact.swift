//
//  Compact.swift
//  Domo
//
//  Small controls, dense settings, and small corners for windows.
//

import AppKit
import SwiftUI

extension View {
    /// Small, squared-off controls for everything in a window.
    func compactControls() -> some View {
        controlSize(.small)
            .buttonBorderShape(.roundedRectangle(radius: Appearance.shared.usesGlass ? GlassMetrics.glassRadius : GlassMetrics.panelRadius))
            .usualButtons()
    }

    /// A text field that looks like the panels around it.
    func compactField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .glassCapsule()
    }
}

/// A symbol to click, lit under the pointer and while what it stands for is on.
struct IconButton: View {
    let title: String
    let symbol: String
    var isOn = false
    var size = ButtonSize.small
    /// Of its symbol, if it means something.
    var color: Color?
    /// Where its name shows up.
    var labelEdge = Edge.bottom
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            IconFace(symbol: symbol, isOn: isOn, isLit: isHovered, size: size, color: color)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel(title, at: labelEdge)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What an icon button looks like, in the style from Settings › Appearance.
/// Menus with an icon use it too.
struct IconFace: View {
    let symbol: String
    var isOn = false
    var isLit = false
    var size = ButtonSize.small
    var color: Color?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let look = Appearance.shared.buttons
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        let isLit = isLit && isEnabled
        let icon = Image(systemName: symbol)
            .font(.system(size: size.symbol, weight: .medium))
            .foregroundStyle(color.map { AnyShapeStyle($0) } ?? (isOn || look == .tinted ? .mark : AnyShapeStyle(.primary)))
            .opacity(isEnabled ? 0.85 : 0.3)
            .frame(width: size.side, height: size.side)
        Group {
            switch look {
            case .plain:
                icon.background(.primary.opacity(isLit ? 0.1 : 0), in: shape)
            case .tinted:
                icon.background(AnyShapeStyle.wash(isOn ? 0.36 : isLit ? 0.28 : 0.14), in: shape)
            case .glass:
                icon
                    .background(isOn ? AnyShapeStyle.wash(0.24) : AnyShapeStyle(.clear), in: .rect(cornerRadius: GlassMetrics.glassRadius))
                    .glassGround(isLit: isLit)
            }
        }
        .contentShape(.rect)
    }
}

/// Text to click.
struct TextLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            configuration.label
                // Without a colour, its weight has to tell it from other text.
                .fontWeight(Appearance.shared.isPure ? .semibold : nil)
                .foregroundStyle(Appearance.shared.textColor(in: scheme, isDestructive: configuration.role == .destructive))
                .underline(isHovered && isEnabled)
                .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
                .onHover { isHovered = $0 }
                .pointerStyle(isEnabled ? .link : nil)
        }
    }
}

extension ButtonStyle where Self == TextLinkStyle {
    static var textLink: TextLinkStyle { TextLinkStyle() }
}

/// Something to copy into a terminal.
struct CopyableCommand: View {
    let command: String
    var lines = 2
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 6) {
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(isCopied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                isCopied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    isCopied = false
                }
            }
            .buttonStyle(.textLink)
            .font(.caption)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: GlassMetrics.panelRadius))
    }
}

// MARK: - Settings

/// Settings as dense rows in flat panels, instead of the system's airy form.
struct CompactFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(sections: configuration.content) { section in
                    CompactFormSection(section: section)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(CompactToggleStyle())
        .labeledContentStyle(CompactLabeledContentStyle())
    }
}

extension FormStyle where Self == CompactFormStyle {
    static var compact: CompactFormStyle { CompactFormStyle() }
}

private struct CompactFormSection: View {
    let section: SectionConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !section.header.isEmpty {
                HStack(spacing: 6) { section.header }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }
            if !section.content.isEmpty {
                VStack(spacing: 0) {
                    ForEach(section.content) { row in
                        if row.id != section.content.first?.id { RowDivider() }
                        row.glassRow()
                    }
                }
                .glassPanel()
            }
            if !section.footer.isEmpty {
                VStack(alignment: .leading, spacing: 2) { section.footer }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }
}

/// A row's name, and what it means in smaller print.
private struct RowLabel<Content: View>: View {
    let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Group(subviews: content) { parts in
                ForEach(parts) { part in
                    if part.id == parts.first?.id {
                        part
                    } else {
                        part
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// The name at the left, a small switch at the right.
struct CompactToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            RowLabel(content: configuration.label)
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .contentShape(.rect)
        .onTapGesture { configuration.isOn.toggle() }
    }
}

private struct CompactLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            RowLabel(content: configuration.label)
            Spacer(minLength: 0)
            configuration.content
                .labelsHidden()
                .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 20)
    }
}

// MARK: - Windows

extension NSWindow {
    /// macOS has no public way to ask for small corners, so this looks for the
    /// private one, and leaves the window alone if it isn't there or isn't what
    /// it was.
    func setCorners(to radius: CGFloat) {
        let selector = NSSelectorFromString("_setCornerRadius:")
        guard let method = class_getInstanceMethod(Self.self, selector), let types = method_getTypeEncoding(method),
              // One double and no result.
              String(cString: types) == "v24@0:8d16" else { return }
        typealias Setter = @convention(c) (NSWindow, Selector, Double) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(self, selector, radius)
    }
}
