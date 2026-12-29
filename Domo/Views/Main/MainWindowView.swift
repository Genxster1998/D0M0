//
//  MainWindowView.swift
//  Domo
//
//  The main window: a header with the chosen device and what's done to it
//  most, its sections in a rail at the side, and the section itself.
//

import SwiftUI

enum DeviceSection: String, CaseIterable, Identifiable {
    case overview, screen, messages, contacts, notifications, photos, files, commands

    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .screen: "Screen & Apps"
        case .messages: "Messages"
        case .contacts: "Contacts"
        case .notifications: "Notifications"
        case .photos: "Photos"
        case .files: "Files"
        case .commands: "Commands"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "rectangle.3.group"
        case .screen: "iphone.gen3"
        case .messages: "message"
        case .contacts: "person.crop.circle"
        case .notifications: "bell"
        case .photos: "photo.on.rectangle"
        case .files: "folder"
        case .commands: "terminal"
        }
    }
}

/// A device's sections, as the rail, the header's menu and the View menu show them.
struct SectionChoice {
    let device: DeviceViewModel
    let appModel: DomoAppModel

    /// Only Android's screen can be mirrored.
    var sections: [DeviceSection] {
        device.canBeMirrored ? DeviceSection.allCases : DeviceSection.allCases.filter { $0 != .screen }
    }

    /// The one that was chosen, or the overview while this device doesn't have it.
    var current: DeviceSection { isAvailable(appModel.section) ? appModel.section : .overview }

    func isAvailable(_ section: DeviceSection) -> Bool {
        switch section {
        case .overview: true
        // adb reaches phones that KDE Connect doesn't.
        case .screen: device.canBeMirrored && device.status != .available
        case .messages, .contacts, .notifications, .photos, .files, .commands: device.isConnected
        }
    }

    func badge(for section: DeviceSection) -> Int {
        switch section {
        case .notifications: device.notifications.count
        case .messages: device.smsThreads.reduce(0) { $0 + $1.unreadCount }
        case .files: device.activeTransferCount
        case .overview, .screen, .contacts, .photos, .commands: 0
        }
    }
}

public struct MainWindowView: View {
    @Bindable var appModel: DomoAppModel
    private let initialSection: DeviceSection?
    @AppStorage(RailMode.sectionsKey) private var railMode: RailMode = .pinned

    public init(appModel: DomoAppModel) {
        self.init(appModel: appModel, initialSection: nil)
    }

    init(appModel: DomoAppModel, initialSection: DeviceSection?) {
        self.appModel = appModel
        self.initialSection = initialSection
    }

    /// A phone that only adb knows, when that's what was chosen.
    private var phone: PhoneLink? {
        guard let id = appModel.selectedPhoneId else { return nil }
        return PhoneLinkCenter.shared.phones.first { $0.id == id }
    }

    private var choice: SectionChoice? {
        guard phone == nil, let device = appModel.selectedDevice else { return nil }
        return SectionChoice(device: device, appModel: appModel)
    }

    public var body: some View {
        VStack(spacing: 0) {
            MainHeader(appModel: appModel, choice: choice, phone: phone)
            Divider()
            HStack(spacing: 0) {
                if let choice, railMode == .pinned {
                    SectionRail(choice: choice)
                    Divider()
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .leading) {
                if let choice, railMode == .autoHide { SlidingRail(choice: choice) }
            }
        }
        .frame(minWidth: 560, minHeight: 380)
        .ignoresSafeArea(.container, edges: .top)
        .overlay { AddDeviceLayer(appModel: appModel) }
        .windowLook()
        .sheet(isPresented: $appModel.isShowingConnectByIP) {
            ConnectByIPSheet { await appModel.addManualPeer(address: $0) }
        }
        .sheet(item: pairRequestBinding) { request in
            PairRequestSheet(
                request: request,
                onAccept: { appModel.acceptIncomingPairRequest(request) },
                onDecline: { appModel.rejectIncomingPairRequest() }
            )
        }
        .onAppear {
            appModel.checkNotificationStatus()
            if let initialSection { appModel.section = initialSection }
            if appModel === DomoAppModel.shared, DomoApp.isFirstStart, !UserDefaults.standard.bool(forKey: DomoAppModel.setupSeenKey) { appModel.startSetup(at: .welcome) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let phone {
            ScreenPane(phone: phone)
        } else if let choice {
            DeviceDetailView(
                device: choice.device,
                appModel: appModel,
                section: choice.current,
                onSelectSection: { appModel.section = $0 },
                onConnectByIP: { appModel.isShowingConnectByIP = true }
            )
        } else {
            NoDevicesView(appModel: appModel)
        }
    }

    /// The sheet can only be closed by answering it, which clears the request in the model.
    private var pairRequestBinding: Binding<PairRequestViewModel?> {
        Binding(get: { appModel.incomingPairRequest }, set: { _ in })
    }
}

// MARK: - Menu commands

struct DomoCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let appModel: DomoAppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Domo") { DomoCredits.showAboutPanel() }
            Button("Check for Updates…") { Updates.check() }
                .disabled(!Updates.isPossible)
        }

        CommandGroup(after: .newItem) {
            Button("Connect by Address…") {
                openWindow(id: "main")
                appModel.isShowingConnectByIP = true
            }
            .keyboardShortcut("k")

            Button("Look for Devices") {
                openWindow(id: "main")
                appModel.startSetup(at: .find)
            }
                .keyboardShortcut("r")
        }

        CommandGroup(before: .toolbar) {
            ForEach(Array(DeviceSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { show(section) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }

        CommandMenu("Device") {
            let device = appModel.primaryDevice
            Button("Send Files…") {
                if let device { device.sendFiles(FilePicker.chooseFiles(sendingTo: device.name)) }
            }
            .keyboardShortcut("o")
            .disabled(device == nil)

            Button("Send Clipboard") { device?.sendClipboard() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(device == nil)

            Divider()

            Button("Find Phone") { device?.findMyPhone() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(device == nil)

            if device?.canLock == true {
                Button(device?.lockToggle.title ?? "Lock") { device?.toggleLock() }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }

            Button("Ping") { device?.ping() }
                .disabled(device == nil)
        }

        CommandMenu("Screen") {
            let hasWindows = !MirrorCenter.shared.windows.isEmpty
            Button("Open Phone's Screen") {
                if !appModel.openScreen() { openWindow(id: "main") }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("Open an App…") { show(.screen) }
                .keyboardShortcut("a", modifiers: [.command, .shift])

            Divider()

            Button("Scan Document…") { PhoneErrand.scan.run(with: appModel) }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Button("Take Photo…") { PhoneErrand.photo.run(with: appModel) }

            Divider()

            Button("Arrange Phone Windows") { MirrorCenter.shared.arrange() }
                .disabled(!hasWindows)
            Button("Close Phone Windows") { MirrorCenter.shared.closeAll() }
                .disabled(!hasWindows)
        }
    }

    private func show(_ section: DeviceSection) {
        appModel.section = section
        openWindow(id: "main")
    }
}
