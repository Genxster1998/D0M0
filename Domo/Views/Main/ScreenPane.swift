//
//  ScreenPane.swift
//  Domo
//
//  A phone's screen and apps, each to be opened in a window of its own. As long
//  as adb doesn't reach the phone, this says what's missing and helps with it.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ScreenPane: View {
    /// Nil for a phone that KDE Connect doesn't know.
    private let device: DeviceViewModel?
    private let phone: PhoneLink?

    init(device: DeviceViewModel) {
        self.device = device
        phone = nil
    }

    init(phone: PhoneLink) {
        device = nil
        self.phone = phone
    }

    var body: some View {
        let center = PhoneLinkCenter.shared
        let link = phone ?? center.link(for: device?.id)
        if !MirrorSettings.shared.isEnabled {
            ContentUnavailableView {
                Label("Mirroring Is Off", systemImage: "iphone.gen3")
            } description: {
                Text("Domo can show the phone's screen, and open its apps in windows of their own.")
            } actions: {
                Button("Turn On") { MirrorSettings.shared.isEnabled = true }
                    .mainButton()
            }
        } else if center.adb == .noTool || center.adb == .noServer, link?.isOnline != true {
            MissingADB(isInstalled: center.adb == .noServer, deviceId: device?.id)
        } else if let link {
            PhoneScreens(link: link)
                .id(link.id)
        } else if let device, center.adb == .ready {
            FirstContact(device: device)
                .id(device.id)
        } else {
            ProgressView()
                // It would have come in through Shizuku by now.
                .task {
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { center.needADB("the Screen section is open") }
                }
        }
    }
}

// MARK: - Screen and apps

private struct PhoneScreens: View {
    let link: PhoneLink
    @State private var search = ""
    @State private var note: Note?
    @State private var isConfirmingWireless = false
    @State private var isConfirmingForget = false
    /// The app that may be uninstalled, once that's confirmed.
    @State private var unwanted: PhoneApp?
    @FocusState private var isSearching: Bool

    private struct Note: Equatable {
        var text: String
        var isProblem = false
        var isBusy = false
    }

    var body: some View {
        let mirrors = MirrorCenter.shared
        let catalog = mirrors.catalog(for: link)
        let windows = mirrors.windows.filter { $0.session.link === link }
        let found = catalog.matching(search)
        let request = DomoService.shared.shizukuPlugin.request(for: link)
        VStack(spacing: 0) {
            bar(found: found)
            Divider()
            if let note { noteRow(note) }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let deviceId = link.known.deviceId, request != nil { ShizukuOffer(deviceId: deviceId) }
                    if search.isEmpty {
                        if !windows.isEmpty {
                            PanelHeader("Open") {
                                HStack(spacing: 10) {
                                    if windows.count > 1 { Button("Arrange") { mirrors.arrange() } }
                                    Button("Close All") { windows.forEach { $0.window.performClose(nil) } }
                                }
                                .buttonStyle(.textLink)
                            }
                            FlowRow(spacing: 4) {
                                ForEach(windows, id: \.session.id) { OpenWindowChip(controller: $0) }
                            }
                        }
                        if !catalog.recentApps.isEmpty {
                            PanelHeader("Recent")
                            AppGrid(apps: Array(catalog.recentApps.prefix(8)), catalog: catalog, actions: actions, onPick: open)
                        }
                        PanelHeader("Apps") {
                            if catalog.isLoading { ProgressView().controlSize(.mini) } else {
                                Text(catalog.apps.count, format: .number).foregroundStyle(.secondary)
                            }
                        }
                    }
                    AppGrid(apps: found, catalog: catalog, actions: actions, onPick: open)
                    if !link.isOnline, request == nil, search.isEmpty, let deviceId = link.known.deviceId, DomoService.shared.shizukuPlugin.states[deviceId] != nil {
                        ShizukuOffer(deviceId: deviceId)
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
            .overlay {
                if found.isEmpty { empty(catalog) }
            }
        }
        .keepsConnected(link)
        .onAppear {
            catalog.refresh()
            isSearching = true
        }
        .onChange(of: link.isOnline) { if link.isOnline { catalog.refresh() } }
        .confirmationDialog("Keep adb on over Wi-Fi?", isPresented: $isConfirmingWireless) {
            Button("Keep It On", action: turnOnWireless)
        } message: {
            Text("Mirroring then works without a cable, over the local network and Tailscale. With root, it stays on when \(link.name) restarts. Computers this phone hasn't allowed still have to ask.")
        }
        .confirmationDialog("Uninstall \(unwanted?.name ?? "")?", isPresented: Binding { unwanted != nil } set: { if !$0 { unwanted = nil } }, presenting: unwanted) { app in
            Button("Uninstall", role: .destructive) { uninstall(app) }
        } message: { app in
            Text("Removes \(app.name) and its data from \(link.name)." + (app.package == Self.ownPackage ? " This Mac then loses its connection to the phone." : ""))
        }
        .confirmationDialog("Forget \(link.name)?", isPresented: $isConfirmingForget) {
            Button("Forget", role: .destructive) { PhoneLinkCenter.shared.forget(link) }
        } message: {
            Text("Domo stops looking for it at the addresses it had. It's back as soon as adb is connected to it.")
        }
    }

    private func bar(found: [PhoneApp]) -> some View {
        HStack(spacing: 8) {
            LinkStatus(link: link)
                .layoutPriority(-1)
            Spacer(minLength: 0)
            SearchField(text: $search, prompt: "Open an app")
                .focused($isSearching)
                .onSubmit { if !search.isEmpty, let first = found.first { open(first) } }
                .frame(minWidth: 120, maxWidth: 220)
            Button {
                MirrorCenter.shared.open(.screen, on: link)
            } label: {
                Label("Open Screen", systemImage: "iphone.gen3")
            }
            .mainButton()
            .fixedSize()
            more
        }
        .padding(.leading, GlassMetrics.pagePadding)
        .padding(.trailing, 7)
        .frame(height: GlassMetrics.barHeight)
    }

    private var more: some View {
        Menu {
            Button("Scan Document…", systemImage: "doc.viewfinder") { ScanCenter.shared.open(.document, on: link) }
            Button("Take Photo…", systemImage: "camera") { ScanCenter.shared.open(.photo, on: link) }
            Divider()
            Button("Refresh Apps", systemImage: "arrow.clockwise") { MirrorCenter.shared.catalog(for: link).refresh(force: true) }
                .disabled(!link.isOnline)
            if let deviceId = link.known.deviceId, DomoService.shared.shizukuPlugin.states[deviceId]?.isWorthAsking == true {
                Button("Also Connect Through Shizuku…", systemImage: RouteKind.shizuku.symbol) {
                    DomoService.shared.shizukuPlugin.ask(deviceId)
                    note = Note(text: "Look at \(link.name), and allow it there. It's used whenever adb isn't there.")
                }
            }
            if let facts = link.facts, !facts.keepsWirelessOn, link.route?.kind != .shizuku {
                Button("Keep adb On over Wi-Fi…", systemImage: "wifi") { isConfirmingWireless = true }
                    .disabled(!link.isOnline)
            }
            Divider()
            SettingsButton(title: "Screen Settings…", tab: .screen)
            Button("Forget This Phone…", systemImage: "minus.circle", role: .destructive) { isConfirmingForget = true }
                .disabled(link.isOnline)
        } label: {
            IconFace(symbol: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverLabel("More")
        .accessibilityLabel("More")
    }

    private func noteRow(_ note: Note) -> some View {
        HStack(spacing: 6) {
            if note.isBusy { ProgressView().controlSize(.mini) } else {
                Image(systemName: note.isProblem ? "exclamationmark.triangle" : "checkmark")
                    .foregroundStyle(note.isProblem ? Color.orange : Color.green)
            }
            Text(note.text)
            Spacer(minLength: 0)
            if !note.isBusy { IconButton(title: "Dismiss", symbol: "xmark") { self.note = nil } }
        }
        .font(.caption)
        .padding(.leading, GlassMetrics.pagePadding)
        .padding(.trailing, 7)
        .frame(minHeight: 30)
        .background(.primary.opacity(0.04))
    }

    @ViewBuilder
    private func empty(_ catalog: AppCatalog) -> some View {
        if !search.isEmpty {
            Text("No app is called “\(search)”.").foregroundStyle(.secondary)
        } else if catalog.isLoading {
            ProgressView()
        } else {
            Text(catalog.problem ?? "The apps show up here once \(link.name) is found.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(20)
        }
    }

    private func open(_ app: PhoneApp) {
        MirrorCenter.shared.open(.app(app), on: link)
        search = ""
    }

    private static let ownPackage = "com.genx.domo"

    private var actions: AppActions {
        AppActions(isEnabled: link.isOnline, open: open, showSettings: { MirrorCenter.shared.openSettings(of: $0, on: link) }, uninstall: { unwanted = $0 })
    }

    private func uninstall(_ app: PhoneApp) {
        let mirrors = MirrorCenter.shared
        note = Note(text: "Uninstalling \(app.name)…", isBusy: true)
        Task {
            do {
                try await mirrors.catalog(for: link).uninstall(app)
                mirrors.windows.filter { $0.session.link === link && $0.session.content.app?.package == app.package }.forEach { $0.window.close() }
                note = Note(text: "\(app.name) was uninstalled.")
            } catch {
                note = Note(text: error.localizedDescription, isProblem: true)
            }
        }
    }

    private func turnOnWireless() {
        note = Note(text: "Turning on adb over Wi-Fi. The phone may ask you to allow root.", isBusy: true)
        Task {
            do {
                switch try await link.turnOnWireless() {
                case .forGood: note = Note(text: "adb stays on over Wi-Fi from now on.")
                case .untilRestart: note = Note(text: "adb is on over Wi-Fi until \(link.name) restarts. To keep it on, Domo needs root.")
                }
            } catch {
                note = Note(text: error.localizedDescription, isProblem: true)
            }
        }
    }
}

/// How a phone is connected right now, or what's being done about it.
struct LinkStatus: View {
    let link: PhoneLink

    var body: some View {
        HStack(spacing: 5) {
            if let route = link.route {
                Image(systemName: route.kind.symbol)
                    .foregroundStyle(.green)
                Text(route.kind.title)
                if let latency = link.latency {
                    Text("\(Int((latency * 1000).rounded())) ms")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            } else if let request = DomoService.shared.shizukuPlugin.request(for: link) {
                Image(systemName: "hand.raised")
                    .foregroundStyle(.orange)
                Text(request)
                    .help(request)
            } else if let obstacle = PhoneLinkCenter.shared.obstacle {
                Image(systemName: "hand.raised")
                    .foregroundStyle(.orange)
                Text(obstacle)
            } else if let problem = link.problem {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                Text(problem)
                    .help(problem)
            } else if link.isSearching {
                ProgressView().controlSize(.mini)
                Text("Looking for \(link.name)…")
            } else {
                Image(systemName: "iphone.slash")
                    .foregroundStyle(.secondary)
                Text("Not connected")
            }
        }
        .font(.caption)
        .lineLimit(1)
    }
}

/// An open window: click to go there.
private struct OpenWindowChip: View {
    let controller: MirrorWindowController
    @State private var isHovered = false

    var body: some View {
        let session = controller.session
        HStack(spacing: 5) {
            Button {
                MirrorCenter.shared.open(session.content, on: session.link)
            } label: {
                HStack(spacing: 5) {
                    if let app = session.content.app {
                        AppIcon(app: app, catalog: MirrorCenter.shared.catalog(for: session.link), size: 16)
                    } else {
                        Image(systemName: "iphone.gen3")
                            .frame(width: 16)
                    }
                    Text(session.content == .screen ? "Screen" : session.title)
                        .font(.callout)
                        .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button {
                controller.window.performClose(nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Close")
            .accessibilityLabel("Close \(session.title)")
        }
        .padding(.leading, 7)
        .padding(.trailing, 5)
        .frame(height: 26)
        .background(.primary.opacity(isHovered ? 0.1 : 0.045), in: .rect(cornerRadius: GlassMetrics.panelRadius))
        .overlay(RoundedRectangle(cornerRadius: GlassMetrics.panelRadius).strokeBorder(.separator))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Getting there

private struct MissingADB: View {
    let isInstalled: Bool
    let deviceId: String?

    var body: some View {
        ContentUnavailableView {
            Label(isInstalled ? "adb Doesn't Start" : "adb Is Missing", systemImage: "cable.connector.slash")
        } description: {
            Text(isInstalled
                 ? "Domo shows the phone's screen through adb, Android's own tool. It's on this Mac, but doesn't run."
                 : "Domo shows the phone's screen through adb, Android's own tool. It isn't on this Mac yet.")
        } actions: {
            VStack(spacing: 8) {
                if !isInstalled {
                    CopyableCommand(command: "brew install android-platform-tools")
                        .frame(width: 300)
                }
                HStack(spacing: 6) {
                    Button("Choose adb…") { if ADBTool.choose() { PhoneLinkCenter.shared.retry() } }
                    Button("Check Again") { PhoneLinkCenter.shared.retry() }
                        .mainButton()
                }
                .fixedSize()
                if let deviceId {
                    ShizukuOffer(deviceId: deviceId)
                        .frame(width: 380)
                        .padding(.top, 10)
                }
            }
        }
    }
}

extension ADBTool {
    /// Asks where adb is. False when nothing was chosen.
    @MainActor
    static func choose() -> Bool {
        let panel = NSOpenPanel()
        panel.message = "Choose the adb tool, from the Android platform tools"
        panel.prompt = "Choose"
        panel.showsHiddenFiles = true
        panel.allowedContentTypes = [.unixExecutable]
        guard panel.runModal() == .OK, let file = panel.url else { return false }
        UserDefaults.standard.set(file.path, forKey: pathKey)
        return true
    }
}

/// KDE Connect knows this phone, and adb doesn't yet.
private struct FirstContact: View {
    let device: DeviceViewModel
    @State private var address = ""
    @State private var isTrying = false
    @State private var problem: String?

    private var typed: PhoneHost? { PhoneHost(typed: address) }

    var body: some View {
        let center = PhoneLinkCenter.shared
        VStack(spacing: 0) {
            PaneBar(title: "Screen & Apps", subtitle: "Show \(device.name)'s screen here, and open its apps in windows of their own.") {
                if isTrying { ProgressView() }
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: GlassMetrics.spacing) {
                    if let obstacle = center.obstacle {
                        Label("\(obstacle).", systemImage: "hand.raised.fill")
                            .foregroundStyle(.orange)
                            .glassRow()
                            .glassPanel()
                    }

                    if !center.unmatched.isEmpty {
                        GlassSection("Is one of these \(device.name)?") {
                            ForEach(center.unmatched) { link in
                                HStack(spacing: 8) {
                                    Image(systemName: link.route?.kind.symbol ?? "iphone")
                                        .foregroundStyle(.secondary)
                                    Text(link.name)
                                    Text(link.known.model == link.name ? "" : link.known.model)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 8)
                                    Button("Use This Phone") { center.assign(link, to: device.id) }
                                }
                                .glassRow()
                            }
                        }
                    }

                    ShizukuOffer(deviceId: device.id)

                    GlassSection("With a cable") {
                        step(1, "On the phone, open Settings › About phone and tap Build number seven times.")
                        RowDivider()
                        step(2, "In Developer options, turn on USB debugging.")
                        RowDivider()
                        step(3, "Connect the cable, and allow this Mac on the phone. Domo does the rest.")
                    }

                    GlassSection("Without a cable, on a rooted phone", footer: "Domo finds the phone by itself once this ran, at the address KDE Connect uses. Allow this Mac when the phone asks.") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Run this in a terminal on the phone:")
                            CopyableCommand(command: Self.command)
                        }
                        .glassRow()
                    }

                    GlassSection("At another address") {
                        HStack(spacing: 6) {
                            TextField("Address", text: $address, prompt: Text("192.168.1.20:5555"))
                                .compactField()
                                .font(.system(.callout, design: .monospaced))
                                .onSubmit(connect)
                            Button("Connect", action: connect)
                                .disabled(typed == nil || isTrying)
                        }
                        .glassRow()
                        if let problem {
                            Text(problem)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .padding(.horizontal, GlassMetrics.rowInset)
                                .padding(.bottom, 8)
                        }
                    }
                }
                .padding(GlassMetrics.pagePadding)
            }
        }
        .task {
            // Where KDE Connect found the phone, adb may be listening too.
            while !Task.isCancelled {
                _ = await center.reach(device.id)
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private static let command = "su -c 'setprop persist.adb.tcp.port 5555; setprop ctl.restart adbd'"

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text("\(number)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(AnyShapeStyle.mark)
                .accessibilityLabel("Step \(number)")
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassRow()
    }

    private func connect() {
        guard let host = typed, !isTrying else { return }
        isTrying = true
        problem = nil
        Task {
            defer { isTrying = false }
            switch await PhoneLinkCenter.shared.connect(toBestOf: [host]) {
            case .connected: break
            case .silent: problem = "Nothing answers at \(host.address). Check that adb over Wi-Fi is on."
            case .refused(let reason): problem = reason
            }
        }
    }
}
