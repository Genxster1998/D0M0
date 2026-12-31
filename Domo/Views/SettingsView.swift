//
//  SettingsView.swift
//  Domo
//
//  Settings in dense rows, with their tabs in a rail at the side.
//

import SwiftUI
import UserNotifications

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, appearance, screen, devices, files, permissions, about

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .screen: "macwindow.on.rectangle"
        case .devices: "iphone.gen3"
        case .files: "folder"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

public struct SettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    static let size = CGSize(width: 620, height: 480)

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        viewModel.tab = tab
                    } label: {
                        RailLabel(title: tab.title, symbol: tab.symbol, hasTitle: true)
                    }
                    .buttonStyle(RailButtonStyle(isOn: viewModel.tab == tab))
                }
                Spacer()
            }
            .padding(8)
            .frame(width: 140)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .windowLook()
        .onAppear { viewModel.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.tab {
        case .general: GeneralSettings(viewModel: viewModel)
        case .appearance: AppearanceSettings()
        case .screen: ScreenSettings(page: $viewModel.screenPage)
        case .devices: DevicesSettings(viewModel: viewModel)
        case .files: FilesSettings(viewModel: viewModel)
        case .permissions: PermissionsSettings(viewModel: viewModel)
        case .about: AboutSettings()
        }
    }
}

/// Opens Settings at one of its tabs.
struct SettingsButton: View {
    let title: String
    let tab: SettingsTab
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button(title, systemImage: "gearshape") {
            SettingsViewModel.shared.tab = tab
            openSettings()
            NSApp.activate()
        }
    }
}

/// A choice out of a few, as a row.
struct ChoiceRow<Value: Hashable & Identifiable>: View {
    let title: String
    var detail: String?
    @Binding var selection: Value
    let choices: [Value]
    let name: (Value) -> String
    /// All of them next to each other instead of in a menu.
    var isSegmented = false

    var body: some View {
        LabeledContent {
            let picker = Picker(title, selection: $selection) {
                ForEach(choices) { Text(name($0)).tag($0) }
            }
            .fixedSize()
            if isSegmented { picker.pickerStyle(.segmented) } else { picker.menuText() }
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
    }
}

// MARK: - Files

struct FilesSettings: View {
    @Bindable var viewModel: SettingsViewModel
    @Bindable private var files = PhoneFilesController.shared

    var body: some View {
        Form {
            Section {
                Toggle("Eject drives that nobody uses", isOn: $files.ejectsIdle)
            } footer: {
                Text("A connected phone can be a drive in Finder. Files are read from the phone as you open them, so videos play right away. Other programs on this Mac can read a mounted phone too. After 10 minutes without use it's ejected, unless a program has something open.")
            }

            ForEach(viewModel.pairedDevices) { device in
                PhoneFilesSection(deviceId: device.deviceId, name: device.deviceName, type: device.deviceType)
            }
        }
        .formStyle(.compact)
    }
}

private struct PhoneFilesSection: View {
    let deviceId: String
    let name: String
    let type: DeviceType
    @Bindable private var files = PhoneFilesController.shared
    @State private var method: PhoneFilesMethod = .sftp
    @State private var address = ""

    var body: some View {
        Section {
            ChoiceRow(title: "Mount as a drive", selection: Binding { files.choice(for: deviceId) } set: { files.setChoice($0, for: deviceId) },
                      choices: PhoneDriveChoice.allCases, name: \.title)
            ChoiceRow(title: "Access files using", selection: $method, choices: PhoneFilesMethod.allCases, name: \.title)
                .onChange(of: method) { files.setMethod(method, for: deviceId) }

            if method == .adb {
                LabeledContent("Address") {
                    TextField("Address", text: $address, prompt: Text("Automatic"))
                        .compactField()
                        .frame(width: 170)
                        .onChange(of: address) { files.setADBAddress(address, for: deviceId) }
                }
                if !files.isADBInstalled { problemRow("adb isn't installed.") }
                if let problem = files.adbProblem[deviceId] { problemRow(problem) }
            }

            if let error = files.mountError[deviceId] { problemRow(error) }

            HStack {
                Spacer()
                Button("Show in Finder") { files.showInFinder(deviceId) }
                    .disabled(!files.mountedDevices.contains(deviceId))
            }
        } header: {
            DeviceSymbol(type: type)
            Text(name)
        } footer: {
            if method == .adb {
                Text("Automatic takes the connection that the phone's screen uses: USB, the local network or Tailscale. Or enter the address and port from Developer options › Wireless debugging. While adb doesn't reach the phone, KDE Connect stands in.")
            }
        }
        .onAppear {
            method = files.method(for: deviceId)
            address = files.adbAddress(for: deviceId)
        }
    }

    private func problemRow(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - About

/// Who made Domo and what it's made with, shared with the app menu's About panel.
enum DomoCredits {
    /// Who makes Domo, and who made what it started from.
    static let makerURL = URL(string: "https://github.com/Genxster1998")!
    static let author = "Subhash"
    static let sourceURL = URL(string: "https://github.com/subhashhhhhh/Tether")!
    static let scrcpyURL = URL(string: "https://github.com/Genymobile/scrcpy")!
    static let sparkleURL = URL(string: "https://sparkle-project.org")!
    static let bridgeURL = URL(string: "https://github.com/Bonevane/Bridge")!
    /// In full, of everything that's in the app.
    static let licenses = Bundle.main.url(forResource: "Licenses", withExtension: "txt")

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "Version \(short) (\(build))"
    }

    static var aboutPanelCredits: NSAttributedString {
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let text = NSMutableAttributedString(string: "by @Genxster1998", attributes: [.link: makerURL, .font: small])
        // What others made is named there, and in Settings › About.
        if let licenses {
            text.append(NSAttributedString(string: "  ·  ", attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
            text.append(NSAttributedString(string: "Licenses", attributes: [.link: licenses, .font: small]))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return text
    }

    static func showAboutPanel() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: aboutPanelCredits])
    }
}

struct AboutSettings: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Domo")
                            .font(.headline)
                        Text(DomoCredits.version)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Link("by @Genxster1998", destination: DomoCredits.makerURL)
                            .font(.callout)
                    }
                }
            }

            Section("Made with") {
                credit("Tether", by: DomoCredits.author, detail: "The KDE Connect client this app is built on. GPL-2.0.", at: DomoCredits.sourceURL)
                credit("scrcpy \(ScrcpyServer.version)", by: "Genymobile and Romain Vimont", detail: "Its server sends the phone's picture and sound. Apache License 2.0.", at: DomoCredits.scrcpyURL)
                credit("Sparkle", by: "Andy Matuschak and others", detail: "Installs new versions. MIT License.", at: DomoCredits.sparkleURL)
                credit("Bridge", by: "Bonevane", detail: "The idea of opening every app in a window of its own. None of its code is in here.", at: DomoCredits.bridgeURL)
            }

            Section {
                LabeledContent("Licenses") {
                    Button("Show") {
                        if let file = DomoCredits.licenses { NSWorkspace.shared.open(file) }
                    }
                }
            } footer: {
                Text("Domo is free software under the GPL-2.0 license. It works with KDE Connect, but is an independent project and isn't affiliated with KDE.")
            }
        }
        .formStyle(.compact)
    }

    private func credit(_ name: String, by author: String, detail: String, at url: URL) -> some View {
        LabeledContent {
            Link(author, destination: url)
        } label: {
            Text(name)
            Text(detail)
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var name = ""
    @AppStorage(MotionPreference.key) private var reduceMotion = false
    @AppStorage(OneTimeCode.autoCopyKey) private var copyCodes = false
    @AppStorage(CallMediaPauser.settingKey) private var pauseMediaDuringCalls = true
    @AppStorage(CallCard.settingKey) private var showCallCard = true
    @AppStorage(AwayLock.settingKey) private var lockWhenPhoneLeaves = false
    @AppStorage(RailMode.sectionsKey) private var railMode: RailMode = .pinned
    @AppStorage(TabBarStyle.settingKey) private var tabBarStyle: TabBarStyle = .icons
    @AppStorage(SyncRecovery.cableKey) private var syncsOverUSB = true
    @AppStorage(BluetoothPlugin.settingKey) private var syncsOverBluetooth = false
    @AppStorage(Updates.automaticKey) private var looksForUpdates = true
    @AppStorage(Updates.installsKey) private var installsUpdates = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Name", text: $name)
                        .compactField()
                        .frame(width: 200)
                        .onSubmit { viewModel.saveDeviceName(name) }
                        .onAppear { name = viewModel.deviceName }
                }
                Toggle("Open at login", isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.setLaunchAtLogin($0) }
                ))
            } header: {
                Text("This Mac")
            } footer: {
                Text("The name shows on your phone. Press Return to save it.")
            }

            if Updates.isPossible {
                Section("Updates") {
                    Toggle("Check once a day", isOn: $looksForUpdates)
                    Toggle(isOn: $installsUpdates) {
                        Text("Install them automatically")
                        Text("A new version is ready the next time you open Domo.")
                    }
                    .disabled(!looksForUpdates)
                    LabeledContent(DomoCredits.version) {
                        Button("Check Now") { Updates.check() }
                    }
                }
            }

            Section("Main window") {
                ChoiceRow(title: "Side buttons", detail: "Hidden ones slide in when the pointer gets to the window's edge.",
                          selection: $railMode, choices: RailMode.allCases, name: \.title)
                ChoiceRow(title: "Show them as", selection: $tabBarStyle, choices: TabBarStyle.allCases, name: \.title)
                    .disabled(railMode == .hidden)
                Toggle(isOn: $reduceMotion) {
                    Text("Reduce motion")
                    Text("Turns off Domo's animations, such as the drop highlight and list changes.")
                }
            }

            PanelSettings()

            Section("With your phone") {
                Toggle(isOn: $copyCodes) {
                    Text("Copy login codes automatically")
                    Text("When a text message, an email or an authenticator on your phone brings a code of 4 to 6 digits, Domo puts it on the clipboard.")
                }
                Toggle(isOn: $showCallCard) {
                    Text("Show calls in a floating card")
                    Text("Incoming calls appear in a card at the top right that stays until the phone stops ringing, then becomes a small pill while you're on the call.")
                }
                Toggle(isOn: $pauseMediaDuringCalls) {
                    Text("Pause media during calls")
                    Text("Pauses what's playing on this Mac while your phone rings or you're on a call, and resumes it afterwards.")
                }
                Toggle(isOn: $lockWhenPhoneLeaves) {
                    Text("Lock this Mac when your phone leaves")
                    Text("Locks the screen when your phone has been disconnected for half a minute, such as when you walk away with it.")
                }
            }

            QuietSettings()

            TailscaleSection(viewModel: viewModel)

            Section {
                Toggle("Connect over a USB cable when there's no network", isOn: $syncsOverUSB)
                    .onChange(of: syncsOverUSB) { SyncRecovery.shared.update() }
                    .disabled(!MirrorSettings.shared.isEnabled)
            } header: {
                Text("USB")
            } footer: {
                Text("Notifications, messages, files and everything else then go through the cable, until it's unplugged. The phone needs USB debugging, as for its screen.")
            }

            Section {
                Toggle("Connect over Bluetooth when there's no network", isOn: $syncsOverBluetooth)
                    .onChange(of: syncsOverBluetooth) { DomoService.shared.bluetoothPlugin.settingChanged() }
                ForEach(DomoService.shared.bluetoothPlugin.obstacles.sorted { $0.key < $1.key }, id: \.key) { id, obstacle in
                    Label("\(TrustStore.shared.pairedDevice(for: id)?.deviceName ?? "A phone"): \(obstacle.text)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Bluetooth (Experimental)")
            } footer: {
                Text("For notifications, messages, the clipboard and small files, as it's slow. The phone needs Domo for Android and has to be connected once after this is turned on. A network takes over as soon as there's one.")
            }

            Section("Identity") {
                LabeledContent("Device ID") {
                    Text(viewModel.deviceId)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                LabeledContent("Certificate") {
                    VStack(alignment: .trailing, spacing: 1) {
                        ForEach(FingerprintFormat.rows(viewModel.certificateFingerprint), id: \.self) { Text($0) }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                }
                LabeledContent("Listening on", value: "Port \(viewModel.listeningPort)")
            }
        }
        .formStyle(.compact)
    }
}

// MARK: - Tailscale

private struct TailscaleSection: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        Section {
            Toggle("Find devices over Tailscale", isOn: $viewModel.isTailscaleDiscoveryEnabled)
                .disabled(!isRunning)
            LabeledContent("Status") {
                Text(statusText)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Tailscale")
        } footer: {
            Text("Connects to your phone from anywhere when both devices are on your Tailscale network. Domo only contacts Android and iOS devices signed in to your own Tailscale account.")
        }
    }

    private var isRunning: Bool {
        if case .running = viewModel.tailscaleStatus { return true }
        return false
    }

    private var statusText: String {
        switch viewModel.tailscaleStatus {
        case .notInstalled:
            return "Not installed"
        case .notRunning:
            return "Not connected"
        case .running(let selfIP, let phones):
            if phones.isEmpty { return "Connected as \(selfIP), no phones online" }
            return "Connected as \(selfIP) · \(phones.map(\.name).formatted(.list(type: .and)))"
        }
    }
}

// MARK: - Devices

private struct DevicesSettings: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var deviceToUnpair: PairedDevice?

    var body: some View {
        Form {
            if viewModel.pairedDevices.isEmpty {
                Section {
                    Text("No paired devices. Pair from Domo on your phone, or from the Domo window.")
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(viewModel.pairedDevices) { device in
                Section {
                    Toggle("Share clipboard", isOn: Binding(
                        get: { device.isClipboardSyncEnabled },
                        set: { viewModel.setSync(deviceId: device.deviceId, clipboard: $0, notifications: device.isNotificationSyncEnabled) }
                    ))
                    Toggle("Show phone notifications", isOn: Binding(
                        get: { device.isNotificationSyncEnabled },
                        set: { viewModel.setSync(deviceId: device.deviceId, clipboard: device.isClipboardSyncEnabled, notifications: $0) }
                    ))
                    if let info = DomoService.shared.connectedDevices[device.deviceId]?.peerDeviceInfo {
                        LabeledContent("App on it", value: info.appName)
                    }
                    LabeledContent("Paired", value: device.pairedDate.formatted(date: .abbreviated, time: .omitted))
                    if let lastSeen = device.lastSeenDate {
                        LabeledContent("Last connected", value: lastSeen.formatted(.relative(presentation: .named)))
                    }
                } header: {
                    DeviceSymbol(type: device.deviceType)
                    Text(device.deviceName)
                    Spacer()
                    Button("Unpair…", role: .destructive) { deviceToUnpair = device }
                        .buttonStyle(.textLink)
                }
            }
        }
        .formStyle(.compact)
        .confirmationDialog(
            "Unpair \(deviceToUnpair?.deviceName ?? "device")?",
            isPresented: Binding(get: { deviceToUnpair != nil }, set: { if !$0 { deviceToUnpair = nil } }),
            presenting: deviceToUnpair
        ) { device in
            Button("Unpair", role: .destructive) { viewModel.unpair(deviceId: device.deviceId) }
        } message: { device in
            Text("You'll need to pair again from \(device.deviceName) to reconnect.")
        }
    }
}

// MARK: - Permissions

private struct PermissionsSettings: View {
    @Bindable var viewModel: SettingsViewModel
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        Form {
            Section {
                PermissionRow(
                    title: "Notifications",
                    detail: "Show phone notifications and let you reply from banners.",
                    systemImage: "bell.badge",
                    state: notificationState
                ) {
                    if viewModel.notificationAuthStatus == .notDetermined {
                        Button("Allow") { viewModel.requestNotificationPermission() }
                    } else {
                        Button("Open Settings…") { viewModel.openNotificationSettings() }
                    }
                }

                PermissionRow(
                    title: "Accessibility",
                    detail: "Let your phone move the pointer, type and click as a remote trackpad and presenter.",
                    systemImage: "cursorarrow.motionlines",
                    state: viewModel.isAccessibilityTrusted ? .granted : .needed
                ) {
                    if !viewModel.isAccessibilityTrusted {
                        Button("Allow…") { viewModel.promptAccessibility() }
                    }
                }
            } footer: {
                Text("Domo talks to your devices directly, over USB, your local network or Tailscale. Nothing is sent to a server.")
            }

            Section("Presenter") {
                LabeledContent("Laser pointer") {
                    Button("Show Test Pointer") {
                        PresenterOverlayWindowController.shared.update(xPos: 0.5, yPos: 0.5)
                    }
                }
            }
        }
        .formStyle(.compact)
        .onChange(of: controlActiveState) { viewModel.refresh() }
    }

    private var notificationState: PermissionState {
        switch viewModel.notificationAuthStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        default: .needed
        }
    }
}

private enum PermissionState { case granted, needed, denied }

private struct PermissionRow<Action: View>: View {
    let title: String
    let detail: String
    let systemImage: String
    let state: PermissionState
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(AnyShapeStyle.mark)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(title)
                    statusBadge
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch state {
        case .granted:
            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.green).accessibilityLabel("Allowed")
        case .denied:
            Text("Off").font(.caption.weight(.medium)).foregroundStyle(.orange)
        case .needed:
            Text("Not allowed").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#Preview("Settings") {
    SettingsView(viewModel: .mock())
}

#Preview("Permissions needed") {
    SettingsView(viewModel: .mockDenied())
}
#endif
