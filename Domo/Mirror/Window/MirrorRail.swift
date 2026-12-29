//
//  MirrorRail.swift
//  Domo
//
//  The buttons at the side of a phone window: a strip next to the picture, or
//  a translucent panel that slides in over it.
//

import AppKit
import SwiftUI

struct MirrorRail: View {
    let model: MirrorWindowModel

    private var session: MirrorSession { model.session }
    private var side: RailSide { model.settings.railSide }

    var body: some View {
        @Bindable var model = model
        let look = Appearance.shared
        let isBeside = model.rail == .beside
        GeometryReader { geometry in
            let layout = model.railLayout(room: geometry.size.height)
            VStack(spacing: 0) {
                ForEach(Array(layout.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { line }
                    VStack(spacing: layout.spacing) {
                        ForEach(group) { button(for: $0, size: look.buttonSize) }
                    }
                }
                if isBeside { WindowHandle() }
                if !isBeside, !layout.groups.isEmpty { line }
                moreMenu(size: look.buttonSize)
            }
            .padding(RailLayout.padding)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .modifier(RailSurface(isBeside: isBeside, side: side))
        .tint(look.tintColor)
        .popover(isPresented: $model.isShowingApps, arrowEdge: side == .left ? .leading : .trailing) {
            AppPicker(link: session.link) { model.open($0) }
        }
    }

    /// Names are written over the picture, next to their button.
    private var labelEdge: Edge { side == .left ? .trailing : .leading }

    private var line: some View {
        Rectangle().fill(.separator)
            .frame(width: 16, height: 1)
            .frame(height: RailLayout.gap)
    }

    private func button(for action: MirrorAction, size: ButtonSize) -> some View {
        let endsFilm = action == .record && session.recordingSince != nil
        return IconButton(title: help(for: action), symbol: symbol(for: action), isOn: isOn(action), size: size, color: endsFilm ? .red : nil,
                          labelEdge: labelEdge) { model.perform(action) }
            .disabled(!session.isLive && !endsFilm)
    }

    private func isOn(_ action: MirrorAction) -> Bool {
        switch action {
        case .onTop: model.isOnTop
        case .screenOff: session.isPhoneScreenOff
        case .apps: model.isShowingApps
        case .record: session.recordingSince != nil
        default: false
        }
    }

    private func symbol(for action: MirrorAction) -> String {
        switch action {
        case .onTop where model.isOnTop: "pin.fill"
        case .screenOff where session.isPhoneScreenOff: "moon.fill"
        case .record where session.recordingSince != nil: "stop.circle.fill"
        default: action.symbol
        }
    }

    private func help(for action: MirrorAction) -> String {
        switch action {
        case .screenOff where session.isPhoneScreenOff: "Turn On Phone Screen"
        case .record where session.recordingSince != nil: action.withKeys("Stop Recording")
        case .power where session.content.app != nil: "Phone's Screen On or Off"
        default: action.help
        }
    }

    private func moreMenu(size: ButtonSize) -> some View {
        Menu {
            MirrorMenu(model: model)
        } label: {
            IconFace(symbol: "ellipsis", size: size)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverLabel("More", at: labelEdge)
        .accessibilityLabel("More")
    }
}

/// The strip is part of the window, the panel floats. Buttons of glass float
/// by themselves.
private struct RailSurface: ViewModifier {
    let isBeside: Bool
    let side: RailSide

    func body(content: Content) -> some View {
        let look = Appearance.shared
        if isBeside {
            content.overlay(alignment: side == .left ? .trailing : .leading) {
                Rectangle().fill(.separator).frame(width: 1).opacity(0.6)
            }
        } else if look.buttons == .glass {
            content
        } else {
            content.floatingPanel(radius: look.corners.bar)
        }
    }
}

/// Everything the window can do, in its "…" menu.
struct MirrorMenu: View {
    let model: MirrorWindowModel

    var body: some View {
        @Bindable var settings = model.settings
        ForEach([[MirrorAction.back, .home, .recents], [.notifications, .quickSettings, .rotate], [.zoomIn, .zoomOut, .actualSize],
                 [.copyScreenshot, .saveScreenshot, .record], [.sendFiles, .scan, .apps], [.screenOff, .power, .toPhone]], id: \.self) { group in
            let actions = group.filter { $0.applies(to: model.session.content.kind) }
            if !actions.isEmpty {
                Section {
                    ForEach(actions) { action in
                        let endsFilm = action == .record && model.session.recordingSince != nil
                        Button(endsFilm ? "Stop Recording" : action.title, systemImage: endsFilm ? "stop.circle" : action.symbol) { model.perform(action) }
                    }
                }
            }
        }
        Section {
            Button(model.isOnTop ? "Don't Keep on Top" : "Keep on Top", systemImage: "pin") { model.perform(.onTop) }
            Picker("Title Bar", systemImage: "macwindow", selection: $settings.barMode) {
                ForEach(RailMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Side Buttons", systemImage: "sidebar.right", selection: $settings.railMode) {
                ForEach(RailMode.allCases) { Text($0.title).tag($0) }
            }
            Picker("Side", systemImage: "arrow.left.arrow.right", selection: $settings.railSide) {
                ForEach(RailSide.allCases) { Text($0.title).tag($0) }
            }
            Picker("Quality", systemImage: "sparkles.tv", selection: $settings.quality) {
                ForEach(MirrorQuality.allCases) { Text($0.title).tag($0) }
            }
            Picker("Sound", systemImage: "speaker.wave.2", selection: $settings.sound) {
                ForEach(MirrorSoundPlace.allCases) { Text($0.title).tag($0) }
            }
            Button("Choose Buttons and Looks…", systemImage: "paintbrush") { DomoWindows.openSettings(at: .appearance) }
        }
        Section {
            Button("Reconnect", systemImage: "arrow.clockwise") { model.perform(.startOver) }
        }
    }
}
