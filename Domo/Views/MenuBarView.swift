//
//  MenuBarView.swift
//  Domo
//
//  The panel under the menu bar icon: narrow, with tabs and a search field in
//  a coloured header, the phone's charge as a line under that, and rows that
//  show what matters most in large type.
//

import AppKit
import SwiftUI

enum PanelTab: String, CaseIterable, Identifiable {
    case phone, apps, notifications

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .phone: "iphone.gen3"
        case .apps: "square.grid.2x2"
        case .notifications: "bell"
        }
    }
}

private struct ScanStep: Equatable {
    let isShown: Bool
    let found: Int
}

public struct MenuBarView: View {
    @Bindable var appModel: DomoAppModel
    @State private var tab: PanelTab
    @State private var search: PanelSearch
    @State private var isDropTargeted = false
    @AppStorage(PanelButton.key) private var storedButtons = PanelButton.usual
    @FocusState private var isSearching: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    public init(appModel: DomoAppModel) {
        self.init(appModel: appModel, tab: .phone)
    }

    init(appModel: DomoAppModel, tab: PanelTab, search: PanelSearch = PanelSearch()) {
        self.appModel = appModel
        _tab = State(initialValue: tab)
        _search = State(initialValue: search)
    }

    // MARK: - What it's about

    private var device: DeviceViewModel? { appModel.primaryDevice }

    /// The phone's screen and apps, when adb knows it. It may reach a phone
    /// that KDE Connect doesn't.
    private var link: PhoneLink? {
        guard MirrorSettings.shared.isEnabled else { return nil }
        if let device { return PhoneLinkCenter.shared.link(for: device.id) }
        return appModel.currentPhone
    }

    private var tabs: [PanelTab] { MirrorSettings.shared.isEnabled ? PanelTab.allCases : [.phone, .notifications] }
    /// The search looks at every phone, also when the chosen one has no windows.
    private var scope: SearchScope {
        let others = appModel.connectedDevices.filter { $0 != device }
        guard MirrorSettings.shared.isEnabled else { return SearchScope(device: device, others: others, link: nil) }
        let another = others.lazy.compactMap { PhoneLinkCenter.shared.link(for: $0.id) }.first
        return SearchScope(device: device, others: others, link: link ?? another ?? appModel.currentPhone)
    }
    private var isSearched: Bool { !search.words.isEmpty }

    // MARK: - Body

    public var body: some View {
        let look = Appearance.shared
        VStack(spacing: 0) {
            header
            ScrollViewReader { reader in
                FittingHeight(limit: PanelMetrics.listHeight) {
                    ScrollView {
                        VStack(spacing: 0) {
                            if let request = appModel.incomingPairRequest { pairRequest(request) }
                            if isSearched {
                                results
                            } else {
                                switch tab {
                                case .phone: phone
                                case .apps: apps
                                case .notifications: notifications
                                }
                            }
                        }
                        .animation(.snappy(duration: 0.32), value: appModel.availableDevices.map(\.id))
                        .animation(.snappy(duration: 0.32), value: appModel.scan.isRunning || appModel.scan.hasEnded)
                        // Rows start with a line, which the first one doesn't need.
                        .padding(.top, -1)
                        .padding(.bottom, 3)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    // The panel is too narrow for a scroll bar.
                    .scrollIndicators(.never)
                    .overlay(alignment: .bottom) { clearAll }
                }
                // With a lot going on, the search is further down than one can see.
                .task(id: ScanStep(isShown: appModel.scan.isRunning || appModel.scan.hasEnded, found: appModel.availableDevices.count)) {
                    guard appModel.scan.isRunning || appModel.scan.hasEnded, tab == .phone, !isSearched else { return }
                    try? await Task.sleep(for: .milliseconds(80))
                    withAnimation(.snappy(duration: 0.32)) { reader.scrollTo(ScanRow.id, anchor: .bottom) }
                }
                .task(id: search.steps) {
                    guard let row = search.lit, search.steps > 0 else { return }
                    // A row gets taller when somebody writes in it.
                    if search.writing != nil { try? await Task.sleep(for: .milliseconds(60)) }
                    withAnimation(.easeOut(duration: 0.12)) { reader.scrollTo(row) }
                }
            }
        }
        .frame(width: PanelMetrics.width)
        // The system's own background has corners that can't be changed. This
        // covers it.
        .background { WindowBackdrop(style: look.backdrop) }
        .compactControls()
        .tint(look.tintColor)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard let device, !files.isEmpty else { return false }
            device.sendFiles(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted, let device { DropHint(name: device.name) }
        }
        .onAppear {
            isSearching = true
            // Just the routine announcement: a thorough one makes a connected phone reconnect.
            appModel.refreshDiscovery(thorough: false)
        }
        .onDisappear {
            search.text = ""
            // What came of it is old news next time.
            if appModel.scan.hasEnded { appModel.scan.stop() }
        }
        // Whoever opens it is about to need the phone.
        .keepsConnected(scope.link)
        .task(id: search.question(in: scope)) { await search.lookThroughMessages(in: scope) }
        // Whoever wrote a message may want to look for somebody else.
        .onChange(of: search.writing) { if search.writing == nil { isSearching = true } }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 2) {
            ForEach(Array(tabs.enumerated()), id: \.element) { index, item in
                HeaderButton(title: item.title, symbol: item.symbol, isOn: tab == item && !isSearched,
                             badge: item == .notifications ? device?.notifications.count ?? 0 : 0, number: index + 1) {
                    tab = item
                    search.text = ""
                }
            }
            searchField
                .padding(.horizontal, 5)
            Menu { mainMenu } label: { HeaderFace(symbol: "line.3.horizontal.circle") }
                .headerMenu("Menu")
            Menu { sendMenu } label: { HeaderFace(symbol: "plus") }
                .headerMenu("Scan or connect")
        }
        .padding(.horizontal, 8)
        .frame(height: PanelMetrics.headerHeight)
        .background(HeaderGround())
        .overlay(alignment: .bottomLeading) { ChargeLine(device: device) }
        .environment(\.colorScheme, .dark)
    }

    private var searchEdge: AnyShapeStyle { Appearance.shared.isPure ? AnyShapeStyle(.white.opacity(0.45)) : AnyShapeStyle(.tint) }

    private var searchField: some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .symbolEffect(.pulse, isActive: search.isAsking)
            searchInput
            if !search.text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { search.text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(.black.opacity(0.25), in: shape)
        .overlay(shape.strokeBorder(isSearching ? searchEdge : AnyShapeStyle(.white.opacity(0.2)), lineWidth: isSearching && !Appearance.shared.isPure ? 1.5 : 1))
    }

    private var searchInput: some View {
        // Escape ends the search, and without one it's for the panel.
        let leave: (() -> Void)? = isSearched ? { search.stepBack() } : nil
        return TextField("Search", text: $search.text, prompt: Text("Search").foregroundStyle(.white.opacity(0.45)))
            .textFieldStyle(.plain)
            .foregroundStyle(.white)
            .focused($isSearching)
            .onSubmit { if let hit = chosen { act(on: hit) } }
            .onKeyPress(.downArrow) { step(1) }
            .onKeyPress(.upArrow) { step(-1) }
            .onExitCommand(perform: leave)
    }

    @ViewBuilder
    private var mainMenu: some View {
        Button("Open Domo", systemImage: "macwindow", action: showMain)
        Button("Look for Devices", systemImage: "arrow.clockwise") {
            // The list of devices is there, and the search's end shows below it.
            search.text = ""
            tab = .phone
            appModel.scan.start()
        }
        Divider()
        Button("Settings…", systemImage: "gearshape") { showSettings(at: SettingsViewModel.shared.tab) }
        Button("Appearance…", systemImage: "paintbrush") { showSettings(at: .appearance) }
        if Updates.isPossible {
            Button("Check for Updates…", systemImage: "arrow.down.circle") { Updates.check() }
        }
        Divider()
        Button("Quit Domo", systemImage: "power") { AppDelegate.quit() }
    }

    @ViewBuilder
    private var sendMenu: some View {
        if let link {
            Button("Scan Document…", systemImage: "doc.viewfinder") { ScanCenter.shared.open(.document, on: link) }
            Button("Take Photo…", systemImage: "camera") { ScanCenter.shared.open(.photo, on: link) }
            Divider()
        }
        // Also of phones that are away, while another one is connected.
        let hotspots = appModel.pairedDevices.filter { InstantHotspot.shared.isOffered($0.id) }
        ForEach(hotspots) { other in
            Button("Use \(other.name)'s Hotspot", systemImage: "personalhotspot") { InstantHotspot.shared.start(other.id) }
        }
        if !hotspots.isEmpty { Divider() }
        ForEach(appModel.availableDevices) { other in
            Button("Pair with \(other.name)", systemImage: other.deviceType.systemImageName) { other.pair() }
        }
        Button("Add a Device…", systemImage: "iphone.gen3.badge.plus") { addDevice() }
        Button("Connect by Address…", systemImage: "network") {
            showMain()
            appModel.isShowingConnectByIP = true
        }
    }

    // MARK: - Phone

    @ViewBuilder
    private var phone: some View {
        if let device {
            rows(about: device)
        } else if let link, link.isOnline {
            rows(about: link)
        } else {
            nobody
        }
        if let link, !MirrorCenter.shared.catalog(for: link).recentApps.isEmpty {
            RecentApps(link: link, limit: 8, size: 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PanelMetrics.inset - 3)
                .padding(.vertical, 5)
        }
        others
        if appModel.scan.isRunning || appModel.scan.hasEnded {
            ScanRow(scan: appModel.scan, found: appModel.availableDevices.count)
                .id(ScanRow.id)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func addDevice() {
        showMain()
        appModel.startSetup(at: appModel.pairedDevices.isEmpty ? .welcome : .find)
    }

    @ViewBuilder
    private func rows(about device: DeviceViewModel) -> some View {
        PanelRow(title: device.name, subtitle: InstantHotspot.shared.phases[device.id]?.text ?? device.connectionLine) { show(.overview) } icon: {
            PanelTile(symbol: device.deviceType.systemImageName)
        } trailing: {
            if let battery = device.batteryPercent { PanelValue(text: "\(battery)%", symbol: device.isCharging ? "bolt.fill" : nil) }
        }
        .help("Open Domo")
        actions(for: device)
        ForEach(device.notifications.filter(\.isFreshCode).prefix(2)) { item in
            NotificationLine(notification: item, device: device, open: open)
        }
        if device.hasNowPlaying { nowPlaying(on: device) }
        ForEach(device.transfers.filter { $0.status == .transferring }.prefix(3)) { item in
            transfer(item)
        }
    }

    /// A phone that only adb reaches right now.
    @ViewBuilder
    private func rows(about link: PhoneLink) -> some View {
        PanelRow(title: link.name, subtitle: link.connectionLine) { show(.screen, of: link) } icon: {
            PanelTile(symbol: "iphone.gen3")
        } trailing: {
            EmptyView()
        }
        .help("Open Domo")
        HStack(spacing: 6) {
            screenAction(link)
            PanelAction(title: "Apps", symbol: "square.grid.2x2", help: "Open an app") { tab = .apps }
            PanelAction(title: "Scan", symbol: "doc.viewfinder", help: "Scan a document with \(link.name)'s camera") { ScanCenter.shared.open(.document, on: link) }
        }
        .panelActions()
    }

    @ViewBuilder
    private func actions(for device: DeviceViewModel) -> some View {
        let buttons = PanelButton.chosen(in: storedButtons).filter { button in
            switch button {
            case .screen, .scan, .photo: link != nil
            case .lock: device.canLock
            case .ring, .clipboard, .files: true
            }
        }
        if !buttons.isEmpty {
            FairRow(spacing: 6) {
                ForEach(buttons) { action($0, for: device) }
            }
            .panelActions()
        }
    }

    @ViewBuilder
    private func action(_ button: PanelButton, for device: DeviceViewModel) -> some View {
        let title = button.title, symbol = button.symbol
        switch button {
        case .screen:
            if let link { screenAction(link) }
        case .ring:
            PanelAction(title: title, symbol: symbol, help: "Ring \(device.name) at full volume", confirms: true) { device.findMyPhone() }
        case .clipboard:
            PanelAction(title: title, symbol: symbol, help: "Send this Mac's clipboard to \(device.name)", confirms: true) { device.sendClipboard() }
        case .files:
            PanelAction(title: title, symbol: symbol, help: "Send files to \(device.name)") { chooseFiles(for: device) }
        case .lock:
            let toggle = device.lockToggle
            PanelAction(title: toggle.title, symbol: toggle.symbol, help: "\(toggle.title) \(device.name)", confirms: true) { device.toggleLock() }
                .contextMenu { LockMenu(device: device) }
        case .scan:
            if let link { PanelAction(title: title, symbol: symbol, help: "Scan a document with \(link.name)'s camera") { ScanCenter.shared.open(.document, on: link) } }
        case .photo:
            if let link { PanelAction(title: title, symbol: symbol, help: "Take a photo with \(link.name)'s camera") { ScanCenter.shared.open(.photo, on: link) } }
        }
    }

    private func screenAction(_ link: PhoneLink) -> some View {
        PanelAction(title: "Screen", symbol: "iphone.gen3", help: "Show \(link.name)'s screen in a window") { MirrorCenter.shared.open(.screen, on: link) }
    }

    private func nowPlaying(on device: DeviceViewModel) -> some View {
        PanelRow(title: device.nowPlayingTitle ?? "", subtitle: device.nowPlayingArtist ?? "") {
            if let image = device.albumArt {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: PanelMetrics.icon, height: PanelMetrics.icon)
                    .clipShape(.rect(cornerRadius: GlassMetrics.panelRadius))
            } else {
                PanelTile(symbol: "music.note", isColored: false)
            }
        } trailing: {
            HStack(spacing: 0) {
                IconButton(title: device.nowPlayingIsPlaying ? "Pause" : "Play", symbol: device.nowPlayingIsPlaying ? "pause.fill" : "play.fill") {
                    device.playPauseMedia()
                }
                IconButton(title: "Next", symbol: "forward.fill") { device.nextMedia() }
            }
        }
    }

    private func transfer(_ item: TransferItem) -> some View {
        PanelRow(title: item.filename, subtitle: item.direction == .incoming ? "Receiving" : "Sending") { show(.files) } icon: {
            Image(nsImage: FileIcon.image(for: item.filename))
                .resizable()
                .frame(width: PanelMetrics.icon, height: PanelMetrics.icon)
        } trailing: {
            PanelValue(text: item.progress.formatted(.percent.precision(.fractionLength(0))))
        }
    }

    /// Nothing is connected: what's being waited for.
    @ViewBuilder
    private var nobody: some View {
        if appModel.offlineDevices.isEmpty {
            PanelRow(title: "No Devices Yet", subtitle: "See how to add one.") {
                PanelTile(symbol: nil, isColored: false)
            } trailing: {
                Button("Add…") { addDevice() }
                    .mainButton()
            }
        }
        ForEach(appModel.offlineDevices) { other in
            let phase = InstantHotspot.shared.phases[other.id]
            PanelRow(title: other.name, subtitle: phase?.text ?? other.statusLine) {
                appModel.select(other)
                show(.overview)
            } icon: {
                PanelTile(symbol: other.deviceType.systemImageName, isColored: false)
            } trailing: {
                if InstantHotspot.shared.canStart(other.id), phase?.isBusy != true {
                    IconButton(title: "Go online with its hotspot", symbol: "personalhotspot", labelEdge: .leading) { InstantHotspot.shared.start(other.id) }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .help(phase?.text ?? "Looking for \(other.name)")
        }
    }

    /// Other connected devices, ones to pair with, and phones only adb knows.
    @ViewBuilder
    private var others: some View {
        ForEach(appModel.connectedDevices.filter { $0 != device }) { other in
            PanelRow(title: other.name, subtitle: InstantHotspot.shared.phases[other.id]?.text ?? other.connectionLine) { appModel.select(other) } icon: {
                PanelTile(symbol: other.deviceType.systemImageName, isColored: false)
            } trailing: {
                if let battery = other.batteryPercent { PanelValue(text: "\(battery)%") }
            }
            .help("Switch to \(other.name)")
        }
        // One that's away shows up while its hotspot is being turned on.
        if device != nil || link?.isOnline == true {
            ForEach(appModel.offlineDevices.filter { $0 != device && InstantHotspot.shared.phases[$0.id] != nil }) { other in
                let phase = InstantHotspot.shared.phases[other.id]
                PanelRow(title: other.name, subtitle: phase?.text ?? "") { appModel.select(other) } icon: {
                    PanelTile(symbol: other.deviceType.systemImageName, isColored: false)
                } trailing: {
                    if phase?.isBusy == true { ProgressView().controlSize(.small) }
                }
                .help(phase?.text ?? other.name)
            }
        }
        if MirrorSettings.shared.isEnabled {
            ForEach(PhoneLinkCenter.shared.unmatched.filter { $0 !== link && $0.isOnline }) { other in
                PanelRow(title: other.name, subtitle: other.connectionLine) { show(.screen, of: other) } icon: {
                    PanelTile(symbol: "iphone.gen3", isColored: false)
                } trailing: {
                    IconButton(title: "Show \(other.name)'s screen in a window", symbol: "macwindow.on.rectangle") { MirrorCenter.shared.open(.screen, on: other) }
                }
            }
        }
        ForEach(appModel.availableDevices) { other in
            PanelRow(title: other.name, subtitle: !other.isAwaitingPairing ? "Nearby" : other.pairingCode.map { "Accept it if the phone shows \($0)" } ?? "Accept it on the phone") {
                PanelTile(symbol: other.deviceType.systemImageName, isColored: false)
            } trailing: {
                if other.isAwaitingPairing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Pair") { other.pair() }
                        .mainButton()
                }
            }
        }
    }

    private func pairRequest(_ request: PairRequestViewModel) -> some View {
        VStack(spacing: 0) {
            PanelRow(title: request.deviceName, subtitle: request.code.map { "Pair if it shows \($0)" } ?? "Wants to pair with this Mac", hasLine: false) {
                PanelTile(symbol: request.deviceType.systemImageName)
            } trailing: {
                EmptyView()
            }
            HStack(spacing: 6) {
                Button { appModel.rejectIncomingPairRequest() } label: { Text("Decline").frame(maxWidth: .infinity) }
                Button { appModel.acceptIncomingPairRequest(request) } label: { Text("Pair").frame(maxWidth: .infinity) }
                    .mainButton()
            }
            .controlSize(.regular)
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.bottom, 10)
        }
        .background(AnyShapeStyle.wash(0.12))
    }

    // MARK: - Apps

    @ViewBuilder
    private var apps: some View {
        if let link {
            let catalog = MirrorCenter.shared.catalog(for: link)
            VStack(alignment: .leading, spacing: 4) {
                if !catalog.recentApps.isEmpty {
                    AppGrid(apps: Array(catalog.recentApps.prefix(4)), catalog: catalog, size: PanelMetrics.icon) { open($0, on: link) }
                    Divider()
                }
                AppGrid(apps: catalog.apps, catalog: catalog, size: PanelMetrics.icon) { open($0, on: link) }
                if catalog.apps.isEmpty {
                    PanelNote(text: catalog.isLoading ? "Reading the phone's apps…" : catalog.problem ?? "The apps show up here once \(link.name) is found.")
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 5)
            .padding(.bottom, 2)
            .onAppear { catalog.refresh() }
            .onChange(of: link.isOnline) { if link.isOnline { catalog.refresh() } }
        } else {
            PanelNote(text: "Opens \(device?.name ?? "a phone")'s apps in windows on this Mac.")
            Button("Set Up…") { show(.screen) }
                .mainButton()
                .padding(.bottom, 12)
        }
    }

    // MARK: - Notifications

    @ViewBuilder
    private var notifications: some View {
        if let device, !device.notifications.isEmpty {
            ForEach(device.notifications) { item in
                NotificationLine(notification: item, device: device, showsAll: true, open: open)
            }
            // So that the last one isn't under it.
            if canClear { Color.clear.frame(height: PillButton.height + 2 * Self.pillMargin - 3) }
        } else {
            PanelNote(text: device.map { "Nothing new on \($0.name)." } ?? "No phone is connected.")
        }
    }

    private static let pillMargin: CGFloat = 8
    private var canClear: Bool { device?.notifications.contains(where: \.isDismissable) == true }

    /// Floats over the list, and so is in reach however long that is.
    @ViewBuilder
    private var clearAll: some View {
        if tab == .notifications, !isSearched, let device, canClear {
            PillButton(title: "Clear All") {
                for item in device.notifications where item.isDismissable { device.dismiss(item) }
                MenuPanel.close(after: MenuPanel.glance)
            }
            .padding(.bottom, Self.pillMargin)
        }
    }

    // MARK: - Search

    private var hits: [SearchHit] { search.groups(in: scope).flatMap(\.hits) }
    private var chosen: SearchHit? { search.chosen(from: hits) }

    private var results: some View {
        PanelResults(search: search, scope: scope, actions: ResultActions(act: act, open: { open($0, at: $1, on: scope.link) }, openNotification: open))
            .background {
                // Return alone does what a click does.
                Button("Call", action: callChosen)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(search.writing != nil)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
    }

    private func step(_ count: Int) -> KeyPress.Result {
        guard isSearched else { return .ignored }
        search.step(count, through: hits)
        return .handled
    }

    private func act(on hit: SearchHit) {
        search.light(hit.id)
        switch hit {
        case .app(let app):
            open(app, on: scope.link)
        case .person(let person):
            switch scope.approach(to: person) {
            case .text: write(to: person, in: hit.id)
            case .chat(let chat): open(chat.app, at: .chat(chat.entry), on: scope.link)
            case .call: call(person, in: hit.id)
            case .none: search.tell("The phone isn't connected", in: hit.id)
            }
        case .message(let message):
            show(message)
        case .notification(let notification):
            guard let code = notification.code else { return open(notification) }
            NotificationPlugin.copyToPasteboard(code)
            search.tell("Copied", in: hit.id)
            MenuPanel.close(after: MenuPanel.glance)
        }
    }

    private func write(to person: PhonePerson, in row: String) {
        guard let way = scope.textWay(to: person.numbers), let number = scope.usualNumber(of: person) else { return }
        switch way {
        case .here(let phone): search.write(in: row, from: phone)
        case .window(let app): open(app, at: .texts(with: number), on: scope.link)
        }
    }

    private func call(_ person: PhonePerson, in row: String) {
        guard scope.canCall, let number = scope.usualNumber(of: person) else { return }
        search.call(number, for: row, in: scope)
    }

    private func callChosen() {
        switch chosen {
        case .person(let person)?:
            call(person, in: "person/\(person.id)")
        case .message(let message)?:
            guard scope.canCall, message.addresses.count == 1, PhoneNumber.dialable(message.addresses[0]) != nil else { return }
            search.call(message.addresses[0], for: "message/\(message.id)", in: scope)
        default: break
        }
    }

    /// In the main window, or in the phone's own app if KDE Connect doesn't
    /// have the conversation.
    private func show(_ message: FoundMessage) {
        let scope = self.scope
        if let phone = scope.phone(message.phone), phone.smsThreads.contains(where: { $0.threadId == message.threadId }) {
            phone.wantedMessage = message
            appModel.select(phone)
            show(.messages)
        } else if let link = scope.link, link.isWithinReach, let package = scope.directory?.textApp, let app = scope.catalog?.app(package) {
            open(app, at: message.addresses.count == 1 ? .texts(with: message.addresses[0]) : nil, on: link)
        }
    }

    // MARK: - Opening things

    /// In its window, which comes to the front if there's one already.
    private func open(_ app: PhoneApp, at place: AppPlace? = nil, on link: PhoneLink?) {
        guard let link else { return }
        search.text = ""
        MirrorCenter.shared.open(.app(app), on: link, at: place)
    }

    /// The app it's from if that can be opened, or all notifications.
    private func open(_ notification: PhoneNotification) {
        if MirrorCenter.shared.open(package: notification.package, of: notification.deviceId) {
            search.text = ""
        } else {
            if let phone = scope.phone(notification.deviceId) { appModel.select(phone) }
            show(.notifications)
        }
    }

    private func show(_ section: DeviceSection, of phone: PhoneLink? = nil) {
        appModel.selectedPhoneId = phone?.id
        appModel.section = section
        showMain()
    }

    private func showMain() {
        MenuPanel.close()
        AppPresence.shared.windowOpens()
        openWindow(id: "main")
        NSApp.activate()
    }

    private func showSettings(at tab: SettingsTab) {
        MenuPanel.close()
        SettingsViewModel.shared.tab = tab
        AppPresence.shared.windowOpens()
        openSettings()
        NSApp.activate()
    }

    private func chooseFiles(for device: DeviceViewModel) {
        MenuPanel.close()
        NSApp.activate()
        device.sendFiles(FilePicker.chooseFiles(sendingTo: device.name))
    }
}

#if DEBUG
#Preview("Connected") {
    MenuBarView(appModel: .mock())
}

#Preview("Pair request") {
    MenuBarView(appModel: .mockPairRequest())
}

#Preview("Empty") {
    MenuBarView(appModel: .mockEmpty())
}
#endif
