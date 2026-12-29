//
//  MirrorTitleBar.swift
//  Domo
//
//  A phone window's title bar. The Mac draws its three buttons; the rest is
//  here: what the window shows, how the phone is connected, and a button that
//  keeps the buttons at the side.
//

import SwiftUI

struct MirrorTitleBar: View {
    let model: MirrorWindowModel
    @Environment(\.controlActiveState) private var activity

    /// Room for the Mac's own buttons, and for the ones at the other end.
    private static let start: CGFloat = 76, end: CGFloat = 56

    private var session: MirrorSession { model.session }
    private var end: CGFloat { Self.end + (session.recordingSince == nil ? 0 : RecordingMark.width) }

    var body: some View {
        let settings = model.settings
        ZStack {
            WindowHandle()
            // In the middle of the window, or of what's left in a narrow one.
            ViewThatFits(in: .horizontal) {
                title.fixedSize()
                    .padding(.horizontal, max(Self.start, end))
                title
                    .padding(.leading, Self.start)
                    .padding(.trailing, end)
            }
            .allowsHitTesting(false)
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if let since = session.recordingSince { RecordingMark(since: since) { model.perform(.record) } }
                RouteMark(route: session.route, latency: session.link.latency, isLive: session.isLive)
                IconButton(title: settings.railMode == .pinned ? "Hide the Side Buttons When Not Needed" : "Keep the Side Buttons",
                           symbol: settings.railSide == .left ? "sidebar.left" : "sidebar.right", isOn: settings.railMode == .pinned) {
                    model.keepRail(settings.railMode != .pinned)
                }
            }
            .padding(.trailing, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(BarSurface(isOver: model.bar == .over))
        .tint(Appearance.shared.tintColor)
    }

    private var title: some View {
        HStack(spacing: 5) {
            if let app = session.content.app {
                AppIcon(app: app, catalog: MirrorCenter.shared.catalog(for: session.link), size: 15)
            } else {
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 11, weight: .medium))
            }
            Text(session.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
        }
        .opacity(activity == .inactive ? 0.5 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Tells that the window is being filmed, and for how long. A click ends that.
struct RecordingMark: View {
    /// With a time of up to ten minutes, and some space.
    static let width: CGFloat = 50

    let since: Date
    let stop: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: stop) {
            HStack(spacing: 4) {
                Image(systemName: isHovered ? "stop.fill" : "circle.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.red)
                    .frame(width: 9)
                TimelineView(.periodic(from: since, by: 1)) { context in
                    Text(Self.time(context.date.timeIntervalSince(since)))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .frame(height: 20)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel(MirrorAction.record.withKeys("Stop Recording"))
        .accessibilityLabel("Stop recording")
    }

    /// "0:07", "12:30", "1:02:03".
    static func time(_ seconds: TimeInterval) -> String {
        let seconds = max(Int(seconds.rounded()), 0)
        let (hours, minutes) = (seconds / 3600, seconds / 60 % 60)
        let rest = String(format: "%02d", seconds % 60)
        return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(rest)" : "\(minutes):\(rest)"
    }
}

/// Next to the picture the bar is part of the window. Over it, it needs
/// something behind it.
private struct BarSurface: ViewModifier {
    let isOver: Bool

    func body(content: Content) -> some View {
        if isOver {
            content.floatingPanel(radius: 0)
        } else {
            content.overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1).opacity(0.6) }
        }
    }
}

/// Where the window can be dragged by.
struct WindowHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
}

/// How the phone is connected, and how quick that is.
struct RouteMark: View {
    let route: PhoneRoute?
    let latency: TimeInterval?
    let isLive: Bool

    var body: some View {
        if let route {
            let delay = latency.map { Int(($0 * 1000).rounded()) }
            Image(systemName: route.kind.symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint(delay))
                .frame(width: 20, height: 20)
                .contentShape(.rect)
                .hoverLabel(route.kind.title + (delay.map { " · \($0) ms" } ?? ""))
                .accessibilityLabel("Connected over \(route.kind.title)")
        }
    }

    private func tint(_ delay: Int?) -> AnyShapeStyle {
        guard isLive else { return AnyShapeStyle(.orange) }
        return switch delay ?? 0 {
        case ..<90: AnyShapeStyle(.secondary)
        case ..<250: AnyShapeStyle(.yellow)
        default: AnyShapeStyle(.orange)
        }
    }
}
