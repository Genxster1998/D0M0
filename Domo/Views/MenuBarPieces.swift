//
//  MenuBarPieces.swift
//  Domo
//
//  What the panel under the menu bar icon is made of.
//

import AppKit
import SwiftUI

enum PanelMetrics {
    static let width: CGFloat = 268
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 44
    /// What's longer than this scrolls.
    static let listHeight: CGFloat = 396
    static let inset: CGFloat = 10
    /// Of the picture at the start of a row.
    static let icon: CGFloat = 30
}

/// As tall as what's in it, up to a limit. It's for something that scrolls.
nonisolated struct FittingHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let wanted = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? wanted.width, height: min(wanted.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Header

/// The Mac's own green and red get much darker on glass in light mode, where
/// the header stays dark.
private enum HeaderColor {
    static let green = Color(red: 0.2, green: 0.83, blue: 0.36)
    static let red = Color(red: 1, green: 0.27, blue: 0.25)
}

/// The accent colour, or smoked glass without one, dark enough for white on it.
struct HeaderGround: View {
    var body: some View {
        let look = Appearance.shared
        if look.isBlack {
            Color.black.overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }
        } else {
            (look.isPure ? Color(white: 0.14) : (look.tintColor ?? .accentColor).mix(with: .black, by: 0.6))
                .opacity(1 - look.translucency * (look.isPure ? 0.5 : 0.25))
        }
    }
}

struct HeaderFace: View {
    let symbol: String
    var isOn = false
    var isLit = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 25, height: 25)
            .background(isOn ? (Appearance.shared.isPure ? AnyShapeStyle(.white.opacity(0.26)) : AnyShapeStyle(.tint)) : AnyShapeStyle(.white.opacity(isLit ? 0.16 : 0)),
                        in: .rect(cornerRadius: GlassMetrics.panelRadius))
            .contentShape(.rect)
    }
}

struct HeaderButton: View {
    let title: String
    let symbol: String
    let isOn: Bool
    var badge = 0
    /// Typed with ⌘.
    let number: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HeaderFace(symbol: symbol, isOn: isOn, isLit: isHovered)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 8, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .frame(minWidth: 12, minHeight: 11)
                            .background(HeaderColor.red, in: .capsule)
                            .offset(x: 2, y: -2)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
        .onHover { isHovered = $0 }
        .hoverLabel("\(title) (⌘\(number))")
        .accessibilityLabel(badge > 0 ? "\(title), \(badge)" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// For the menus at the end of the header.
    func headerMenu(_ title: String) -> some View {
        menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .hoverLabel(title)
            .accessibilityLabel(title)
    }
}

/// The phone's charge, as a line along the header's lower edge.
struct ChargeLine: View {
    let device: DeviceViewModel?

    var body: some View {
        if let charge = device?.batteryPercent {
            let isLow = charge < 20 && device?.isCharging == false
            GeometryReader { geometry in
                Rectangle().fill(isLow ? HeaderColor.red : HeaderColor.green)
                    .frame(width: geometry.size.width * CGFloat(min(max(charge, 0), 100)) / 100)
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Rows

/// A picture, two lines, and at the end what matters most, in large type. The
/// line over it is there to tell it from the row before.
struct PanelRow<Icon: View, Trailing: View>: View {
    let title: String
    let subtitle: String
    /// In place of the subtitle, when parts of it stand out.
    var detail: Text?
    /// How many of the subtitle may show. The row grows with them.
    var lines = 1
    /// In the accent colour, like something that is selected.
    var isFilled = false
    var hasLine = true
    /// Nil for a row with buttons of its own.
    var action: (() -> Void)?
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing
    @State private var isHovered = false

    var body: some View {
        if let action {
            Button(action: action) { face }
                .buttonStyle(.plain)
        } else {
            face
        }
    }

    private var ground: AnyShapeStyle {
        if isFilled { return AnyShapeStyle(.tint) }
        return AnyShapeStyle(.primary.opacity(isHovered && action != nil ? 0.08 : 0))
    }

    private var face: some View {
        HStack(spacing: 9) {
            icon
                .frame(width: PanelMetrics.icon, height: PanelMetrics.icon)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                if detail != nil || !subtitle.isEmpty {
                    (detail ?? Text(subtitle))
                        .font(.system(size: 11, weight: .medium))
                        .opacity(isFilled ? 0.85 : 0.6)
                        .lineLimit(lines)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: lines > 1)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            trailing
                .fixedSize()
        }
        .foregroundStyle(isFilled ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, PanelMetrics.inset)
        .padding(.vertical, lines > 1 ? 7 : 0)
        .frame(minHeight: PanelMetrics.rowHeight, maxHeight: lines > 1 ? nil : PanelMetrics.rowHeight)
        .background(ground)
        .overlay(alignment: .topTrailing) {
            if hasLine, !isFilled {
                Rectangle().fill(.separator)
                    .frame(width: 108, height: 1)
                    .padding(.trailing, PanelMetrics.inset)
            }
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
    }
}

/// A symbol on a square, like the icon of an app.
struct PanelTile: View {
    /// Nil for the mascot.
    let symbol: String?
    var isColored = true

    var body: some View {
        Group {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
            } else {
                Mascot.small.frame(width: 20, height: 13)
            }
        }
            .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            .frame(width: PanelMetrics.icon, height: PanelMetrics.icon)
            .background(isColored ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)), in: .rect(cornerRadius: GlassMetrics.panelRadius))
    }
}

/// A battery level, a code, how far a file is.
struct PanelValue: View {
    let text: String
    var symbol: String?
    var isFilled = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
            Text(text)
                .font(.system(size: 22, weight: .semibold).width(.condensed))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(isFilled ? .white : Appearance.shared.textColor(in: scheme))
    }
}

/// A notification: click to copy the code in it, or to go to its app.
struct NotificationLine: View {
    let notification: PhoneNotification
    let device: DeviceViewModel
    /// Chosen among the results of a search, and copied from there.
    var isLit = false
    var wasCopied = false
    var hasLine = true
    /// The text as it is when it's opened up on the phone.
    var showsAll = false
    let open: (PhoneNotification) -> Void
    @State private var wasClicked = false
    @State private var isHovered = false
    private var isCopied: Bool { wasClicked || wasCopied }

    var body: some View {
        PanelRow(title: notification.title.isEmpty ? notification.appName : notification.title,
                 subtitle: notification.code == nil && !notification.text.isEmpty ? notification.text : notification.appName,
                 lines: showsAll ? 6 : 1, isFilled: isCopied || isLit, hasLine: hasLine, action: act) {
            NotificationIcon(notification: notification, size: PanelMetrics.icon)
        } trailing: {
            if let code = notification.code {
                HStack(spacing: 6) {
                    if isCopied { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                    PanelValue(text: code, isFilled: isCopied || isLit)
                }
            } else if !isHovered || !notification.isDismissable {
                Text(PanelTime.since(notification.date))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .opacity(0.55)
            }
        }
        .overlay(alignment: .trailing) {
            if isHovered, notification.isDismissable, notification.code == nil {
                IconButton(title: "Dismiss on the phone", symbol: "xmark") { device.dismiss(notification) }
                    .padding(.trailing, PanelMetrics.inset - 5)
            }
        }
        .swipesAway(notification.isDismissable) { device.dismiss(notification) }
        .onHover { isHovered = $0 }
        .help(notification.code.map { "Copy \($0)" } ?? notification.text)
        .contextMenu {
            if let code = notification.code { Button("Copy Code \(code)", action: copy) }
            PhoneMenuItems(notification: notification, device: device)
            Button("Copy Text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(notification.text, forType: .string)
                MenuPanel.close()
            }
            Button("Show") { open(notification) }
            if notification.isDismissable { Button("Dismiss on Phone") { device.dismiss(notification) } }
        }
    }

    private func act() {
        if notification.code == nil { open(notification) } else { copy() }
    }

    private func copy() {
        guard let code = notification.code else { return }
        NotificationPlugin.copyToPasteboard(code)
        wasClicked = true
        MenuPanel.close(after: MenuPanel.glance)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            wasClicked = false
        }
    }
}

/// Something to do with the phone: a symbol with its name under it.
struct PanelAction: View {
    let title: String
    let symbol: String
    let help: String
    /// Shows a check mark for a moment, as nothing else on the Mac tells that
    /// it was done.
    var confirms = false
    let action: () -> Void
    @State private var isDone = false

    var body: some View {
        TileButton(title: title, symbol: isDone ? "checkmark" : symbol, help: help) {
            action()
            guard confirms else { return }
            isDone = true
            MenuPanel.close(after: MenuPanel.glance)
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                isDone = false
            }
        }
    }
}

/// All as wide as each other, except that one with a longer name takes what it
/// needs from the others.
nonisolated struct FairRow: Layout {
    let spacing: CGFloat

    static func widths(of ideal: [CGFloat], in width: CGFloat) -> [CGFloat] {
        var widths = [CGFloat?](repeating: nil, count: ideal.count), left = width
        while true {
            let open = widths.indices.filter { widths[$0] == nil }
            guard !open.isEmpty else { return widths.map { $0 ?? 0 } }
            let share = max(0, left / CGFloat(open.count)), wide = open.filter { ideal[$0] > share }
            // They all get the same, or there's too little for any of them.
            guard !wide.isEmpty, wide.count < open.count else { return widths.map { $0 ?? share } }
            for index in wide {
                widths[index] = ideal[index]
                left -= ideal[index]
            }
        }
    }

    private func widths(_ subviews: Subviews, in width: CGFloat) -> [CGFloat] {
        Self.widths(of: subviews.map { $0.sizeThatFits(.unspecified).width.rounded(.up) }, in: width - spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? ideal.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, ideal.count - 1)), height: ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

extension View {
    /// Around a row of actions.
    func panelActions() -> some View {
        padding(.horizontal, PanelMetrics.inset)
            .padding(.vertical, 6)
    }
}

/// Said in place of rows.
struct PanelNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
    }
}

/// Below the devices while more are looked for, as tall as one of them. New
/// ones push it down.
struct ScanRow: View {
    static let id = "scan"
    let scan: DeviceScan
    /// Nearby and not paired.
    let found: Int

    private var title: String {
        if scan.isRunning { return "Looking for Devices…" }
        return found == 0 ? "Nothing New Found" : found == 1 ? "1 New Device Nearby" : "\(found) New Devices Nearby"
    }

    private var subtitle: String {
        if !scan.isRunning { return found == 0 ? "Is the app open on the phone?" : "Pair to use it here." }
        return found == 0 ? "On Wi-Fi and Tailscale" : "\(found) found so far"
    }

    var body: some View {
        PanelRow(title: title, subtitle: subtitle) {
            if scan.isRunning {
                ScanSpokes(scan: scan, size: PanelMetrics.icon)
            } else {
                PanelTile(symbol: found == 0 ? "magnifyingglass" : "checkmark", isColored: false)
            }
        } trailing: {
            HStack(spacing: 2) {
                if !scan.isRunning { IconButton(title: "Look again", symbol: "arrow.clockwise", labelEdge: .leading) { scan.start() } }
                IconButton(title: scan.isRunning ? "Stop looking" : "Hide", symbol: "xmark", labelEdge: .leading) { scan.stop() }
            }
        }
    }
}

struct DropHint: View {
    let name: String

    var body: some View {
        RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
            .strokeBorder(.tint, lineWidth: 2)
            .background(AnyShapeStyle.wash(0.1))
            .overlay {
                Label("Send to \(name)", systemImage: "paperplane")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .floatingPanel()
            }
            .padding(3)
            .allowsHitTesting(false)
    }
}

// MARK: - Words

enum PanelTime {
    /// "now", "5m", "2h", "3d".
    static func since(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(now.timeIntervalSince(date), 0)
        if seconds < 60 { return "now" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }

    /// The same within a week, and after that the day.
    static func short(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 7 * 86400 { return since(date, now: now) }
        let isThisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        let style: Date.FormatStyle = isThisYear ? .dateTime.day().month(.abbreviated) : .dateTime.month(.abbreviated).year()
        return date.formatted(style)
    }
}

extension PhoneNotification {
    /// A code that's probably about to be typed somewhere.
    var isFreshCode: Bool { code != nil && date > Date(timeIntervalSinceNow: -900) }
}

extension DeviceViewModel {
    /// How it's connected, and its mobile network.
    var connectionLine: String {
        let route = isViaCable ? "USB" : isViaBluetooth ? "Bluetooth" : isViaTailscale ? "Tailscale" : "Wi-Fi"
        guard let networkType, !networkType.isEmpty, networkType != route else { return route }
        return "\(route) · \(networkType)"
    }
}

extension PhoneLink {
    /// How adb reaches it, and how quick that is.
    var connectionLine: String {
        guard let route else { return "Not connected" }
        return route.kind.title + (latency.map { " · \(Int(($0 * 1000).rounded())) ms" } ?? "")
    }
}
