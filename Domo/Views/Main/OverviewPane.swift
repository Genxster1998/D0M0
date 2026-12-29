//
//  OverviewPane.swift
//  Domo
//
//  A connected device at a glance: its switches, its screen and apps, what it's playing, the
//  files that went back and forth, and what it has told you lately.
//

import SwiftUI

struct OverviewPane: View {
    @Bindable var device: DeviceViewModel
    let onSelectSection: (DeviceSection) -> Void

    var body: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= 620
            ScrollView {
                Group {
                    if isWide {
                        HStack(alignment: .top, spacing: GlassMetrics.spacing) {
                            VStack(spacing: GlassMetrics.spacing) {
                                tiles
                                screen
                                nowPlaying
                                files(limit: 5)
                                RemoteInputRow()
                            }
                            .frame(maxWidth: .infinity)
                            notifications(limit: 8)
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: GlassMetrics.spacing) {
                            tiles
                            screen
                            nowPlaying
                            notifications(limit: 4)
                            files(limit: 3)
                            RemoteInputRow()
                        }
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
        }
    }

    @ViewBuilder
    private var tiles: some View {
        if device.canBeMirrored, MirrorSettings.shared.isEnabled, let link = PhoneLinkCenter.shared.link(for: device.id) {
            QuickTilesPanel(link: link).id(link.id)
        }
    }

    @ViewBuilder
    private var screen: some View {
        if device.canBeMirrored, MirrorSettings.shared.isEnabled {
            ScreenPanel(device: device) { onSelectSection(.screen) }
        }
    }

    @ViewBuilder
    private var nowPlaying: some View {
        if device.hasNowPlaying { NowPlayingPanel(device: device) }
    }

    private func notifications(limit: Int) -> some View {
        GlassSection("Notifications") {
            if device.notifications.count > limit {
                Button("All \(device.notifications.count)") { onSelectSection(.notifications) }
                    .buttonStyle(.textLink)
            }
        } content: {
            if device.notifications.isEmpty {
                Text("Nothing new on \(device.name).")
                    .foregroundStyle(.secondary)
                    .glassRow()
            }
            ForEach(Array(device.notifications.prefix(limit).enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowDivider() }
                NotificationPreviewRow(item: item, device: device)
            }
        }
    }

    private func files(limit: Int) -> some View {
        GlassSection("Files") {
            if device.transfers.count > limit {
                Button("All \(device.transfers.count)") { onSelectSection(.files) }
                    .buttonStyle(.textLink)
            }
        } content: {
            if device.transfers.isEmpty {
                Text("Drop files anywhere in this window to send them. Files from \(device.name) land in Downloads.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .glassRow()
            }
            ForEach(Array(device.transfers.prefix(limit).enumerated()), id: \.element.id) { index, item in
                if index > 0 { RowDivider() }
                TransferRow(item: item)
                    .glassRow()
            }
        }
    }
}

// MARK: - Screen

/// Opens the phone's screen, and the apps that were opened last.
private struct ScreenPanel: View {
    let device: DeviceViewModel
    let showAll: () -> Void

    var body: some View {
        GlassSection("Screen & Apps") {
            Button("All Apps", action: showAll)
                .buttonStyle(.textLink)
        } content: {
            HStack(spacing: 8) {
                if let link = PhoneLinkCenter.shared.link(for: device.id) {
                    ScreenButton { MirrorCenter.shared.open(.screen, on: link) }
                    // So that it doesn't look like one of the apps.
                    Divider().frame(height: 18)
                    RecentApps(link: link, limit: 8)
                    Spacer(minLength: 0)
                } else {
                    Text("See \(device.name)'s screen on this Mac, with its apps in windows of their own.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Set Up…", action: showAll)
                }
            }
            .frame(minHeight: 26)
            .glassRow()
        }
    }
}

/// The whole screen, as large as an app's icon.
private struct ScreenButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 28)
                .glassGround(isLit: isHovered)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel("Open Screen")
        .accessibilityLabel("Open Screen")
    }
}

/// The apps opened last, as icons only.
struct RecentApps: View {
    let link: PhoneLink
    let limit: Int
    var size: CGFloat = 22

    var body: some View {
        let catalog = MirrorCenter.shared.catalog(for: link)
        HStack(spacing: 2) {
            ForEach(catalog.recentApps.prefix(limit)) { app in
                AppIconButton(app: app, catalog: catalog, size: size, isOpen: MirrorCenter.shared.window(showing: .app(app), on: link) != nil) {
                    MirrorCenter.shared.open(.app(app), on: link)
                }
            }
        }
    }
}

private struct AppIconButton: View {
    let app: PhoneApp
    let catalog: AppCatalog
    let size: CGFloat
    let isOpen: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            AppIcon(app: app, catalog: catalog, size: size)
                .padding(3)
                .overlay(alignment: .bottom) {
                    if isOpen { Circle().fill(.tint).frame(width: 4, height: 4).offset(y: 1) }
                }
                .background(.primary.opacity(isHovered ? 0.1 : 0), in: .rect(cornerRadius: GlassMetrics.panelRadius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isOpen ? "Go to \(app.name)'s window" : "Open \(app.name) in a window")
        .accessibilityLabel("Open \(app.name)")
    }
}

// MARK: - Now playing

private extension View {
    /// Bright with a dot below while it's on.
    func modeLight(isOn: Bool) -> some View {
        opacity(isOn ? 1 : 0.45)
            .overlay(alignment: .bottom) {
                Circle().frame(width: 3, height: 3).offset(y: 5).opacity(isOn ? 1 : 0)
            }
    }
}

private struct NowPlayingPanel: View {
    @Bindable var device: DeviceViewModel
    @State private var draftVolume: Float = 0.5
    @State private var isEditingVolume = false

    var body: some View {
        GlassSection("Now Playing") {
            playerName
        } content: {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    artwork
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.nowPlayingTitle ?? "")
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 10) {
                        if let shuffles = device.shuffles {
                            Button(shuffles ? "Shuffle Is On" : "Shuffle", systemImage: "shuffle") { device.toggleShuffle() }
                                .font(.callout)
                                .modeLight(isOn: shuffles)
                                .help(shuffles ? "Stop shuffling" : "Shuffle")
                        }
                        Button("Previous", systemImage: "backward.fill") { device.previousMedia() }
                        Button(device.nowPlayingIsPlaying ? "Pause" : "Play",
                               systemImage: device.nowPlayingIsPlaying ? "pause.fill" : "play.fill") {
                            device.playPauseMedia()
                        }
                        .font(.title3)
                        .contentTransition(.symbolEffect(.replace))
                        Button("Next", systemImage: "forward.fill") { device.nextMedia() }
                        if let mode = device.repeats {
                            Button(mode == .off ? "Repeat" : mode == .all ? "Repeating All" : "Repeating One", systemImage: mode == .one ? "repeat.1" : "repeat") { device.changeRepeat() }
                                .font(.callout)
                                .modeLight(isOn: mode != .off)
                                .help(mode == .off ? "Repeat all" : mode == .all ? "Repeat one" : "Stop repeating")
                        }
                    }
                    .labelStyle(.iconOnly)
                    .bareButtons()
                }

                HStack(spacing: 6) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $draftVolume, in: 0...1) { Text("Volume") } onEditingChanged: { editing in
                        isEditingVolume = editing
                        // Send once when the drag ends rather than on every tick.
                        if !editing { device.setVolume(draftVolume) }
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .font(.caption)
                .disabled(!device.canSetVolume)
                .help(device.canSetVolume ? "Media volume on \(device.name)" : "Start playing something on \(device.name) to change its volume")
            }
            .glassRow()
        }
        .onAppear { draftVolume = device.volume }
        .onChange(of: device.volume) {
            if !isEditingVolume { draftVolume = device.volume }
        }
    }

    /// Which app it is, and the others to choose from.
    @ViewBuilder private var playerName: some View {
        if let player = device.player, !player.isEmpty {
            if device.players.count > 1 {
                Menu(player) {
                    ForEach(device.players, id: \.self) { name in
                        Toggle(name, isOn: Binding(get: { name == player }, set: { _ in device.pick(player: name) }))
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.textLink)
                .fixedSize()
                .help("Choose the app to control")
            } else {
                Text(player).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String? {
        let parts = [device.nowPlayingArtist, device.nowPlayingAlbum].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var artwork: some View {
        if let image = device.albumArt {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 34, height: 34)
                .clipShape(.rect(cornerRadius: GlassMetrics.innerRadius))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "music.note")
                .foregroundStyle(.secondary)
                .frame(width: 34, height: 34)
                .background(.quaternary, in: .rect(cornerRadius: GlassMetrics.innerRadius))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Notifications

private struct NotificationPreviewRow: View {
    let item: PhoneNotification
    let device: DeviceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.appName)
                Spacer()
                Text(item.date.formatted(.relative(presentation: .named)))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(item.title)
                .fontWeight(.semibold)
                .lineLimit(1)
            if !item.text.isEmpty {
                // The message is the content, so it's not greyed out.
                Text(item.text)
                    .lineLimit(2)
            }
            NotificationLinks {
                if let code = item.code { CopyCodeButton(code: code) }
                PhoneButtons(notification: item, device: device)
                OpenAppButton(notification: item, deviceId: device.id)
            }
        }
        .glassRow()
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Remote input

/// Shown only while Accessibility access is missing; once granted there's nothing to say.
private struct RemoteInputRow: View {
    @State private var isTrusted = InputSynthesizer.shared.isAccessibilityTrusted
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        Group {
            if !isTrusted {
                HStack(spacing: 8) {
                    Image(systemName: "cursorarrow.motionlines")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AnyShapeStyle.mark)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Use your phone as a trackpad")
                            .fontWeight(.semibold)
                        Text("Domo needs Accessibility access to move the pointer and type for your phone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Allow…") { InputSynthesizer.shared.openAccessibilitySettings() }
                }
                .glassRow()
                .glassPanel()
            }
        }
        // Re-check when the window regains focus, e.g. after visiting System Settings.
        .onChange(of: controlActiveState) {
            isTrusted = InputSynthesizer.shared.isAccessibilityTrusted
        }
    }
}

#if DEBUG
#Preview {
    OverviewPane(device: .mockConnectedPhone()) { _ in }
        .frame(width: 900, height: 760)
}
#endif
