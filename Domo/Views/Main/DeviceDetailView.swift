//
//  DeviceDetailView.swift
//  Domo
//
//  The main window's content for one device: the chosen section, or what's
//  there to say while the device is nearby but unpaired, or out of reach.
//

import SwiftUI

struct DeviceDetailView: View {
    @Bindable var device: DeviceViewModel
    let appModel: DomoAppModel
    let section: DeviceSection
    let onSelectSection: (DeviceSection) -> Void
    let onConnectByIP: () -> Void

    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if device.isConnected, appModel.isNotificationPermissionDenied {
                NotificationPermissionBanner { appModel.openNotificationSettings() }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Files dropped anywhere on a connected device's page are sent to it.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard device.isConnected, !files.isEmpty else { return false }
            device.sendFiles(files)
            onSelectSection(.files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted, device.isConnected {
                DropOverlay(deviceName: device.name)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case _ where device.status == .available: NearbyDeviceView(device: device)
        case .screen: ScreenPane(device: device)
        case _ where !device.isConnected: OfflineDeviceView(device: device, appModel: appModel, onConnectByIP: onConnectByIP)
        case .overview: OverviewPane(device: device, onSelectSection: onSelectSection)
        // The chosen conversation is one of this phone's.
        case .messages: MessagesPane(device: device).id(device.id)
        case .contacts: ContactsPane(device: device, appModel: appModel).id(device.id)
        case .notifications: NotificationsPane(device: device)
        case .photos: PhotosPane(device: device).id(device.id)
        case .files: FilesPane(device: device)
        case .commands: CommandsPane(device: device)
        }
    }
}

private struct DropOverlay: View {
    let deviceName: String

    var body: some View {
        RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
            .strokeBorder(.tint, lineWidth: 2)
            .background(AnyShapeStyle.wash(0.06), in: .rect(cornerRadius: GlassMetrics.panelRadius))
            .overlay(alignment: .bottom) {
                Text("Drop to send to \(deviceName)")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .floatingPanel()
                    .padding(.bottom, 16)
            }
            .padding(4)
            .allowsHitTesting(false)
    }
}

struct NotificationPermissionBanner: View {
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bell.slash.fill")
                .foregroundStyle(.orange)
            Text("Notifications are turned off for Domo, so phone alerts and replies won't appear on this Mac.")
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Turn On…", action: openSettings)
        }
        .padding(.horizontal, GlassMetrics.pagePadding)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - Nearby (unpaired)

struct NearbyDeviceView: View {
    @Bindable var device: DeviceViewModel

    var body: some View {
        VStack(spacing: 10) {
            DeviceHero(type: device.deviceType, isActive: device.status != .offline)

            VStack(spacing: 2) {
                Text(device.name)
                    .font(.title3.bold())
                Text("Nearby on your network")
                    .foregroundStyle(.secondary)
            }

            if device.isAwaitingPairing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Accept the request on \(device.name) to finish pairing.")
                        .foregroundStyle(.secondary)
                }
                .frame(height: 36)
                if let code = device.pairingCode { PairingCodeBox(code: code, name: device.name) }
            } else {
                Button {
                    device.pair()
                } label: {
                    Text("Pair")
                        .frame(minWidth: 90)
                }
                .mainButton()
                .controlSize(.regular)
                .frame(height: 36)
            }

            Text("Pairing lets this Mac and \(device.name) share notifications, messages, files and the clipboard. Data stays on your local network and is encrypted.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 380)
        .padding(20)
        .task(id: device.isAwaitingPairing) {
            // The phone may ignore the request; don't spin forever.
            guard device.isAwaitingPairing else { return }
            try? await Task.sleep(for: .seconds(30))
            device.isAwaitingPairing = false
        }
    }
}

// MARK: - Offline (paired, not reachable)

struct OfflineDeviceView: View {
    let device: DeviceViewModel
    let appModel: DomoAppModel
    let onConnectByIP: () -> Void

    @State private var isConfirmingUnpair = false

    var body: some View {
        VStack(spacing: 10) {
            DeviceHero(type: device.deviceType, isActive: device.status != .offline)

            VStack(spacing: 2) {
                Text(device.name)
                    .font(.title3.bold())
                Text(InstantHotspot.shared.phases[device.id]?.text ?? device.statusLine)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
            }

            Text("Open \(device.phoneApp) on \(device.name) and make sure it's on the same Wi-Fi as this Mac, or that both are connected to Tailscale. It reconnects automatically.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 6) {
                if appModel.scan.isRunning {
                    ScanSpokes(scan: appModel.scan, size: 28)
                } else {
                    Button("Look Again") { appModel.scan.start() }
                }
                Button("Connect by Address…", action: onConnectByIP)
                if device.canBeMirrored {
                    Button("Screen & Apps") { appModel.section = .screen }
                        .help("Works through adb, also while \(device.phoneApp) isn't connected")
                }
            }

            if InstantHotspot.shared.canStart(device.id) {
                Button("Go Online with Its Hotspot", systemImage: "personalhotspot") { InstantHotspot.shared.start(device.id) }
                    .mainButton()
                    .disabled(InstantHotspot.shared.phases[device.id]?.isBusy == true)
                    .help("Turns on the phone's hotspot over Bluetooth, and joins it")
            }

            Button("Unpair…", role: .destructive) { isConfirmingUnpair = true }
                .buttonStyle(.textLink)
                .font(.callout)
        }
        .frame(maxWidth: 380)
        .padding(20)
        .confirmationDialog("Unpair \(device.name)?", isPresented: $isConfirmingUnpair) {
            Button("Unpair", role: .destructive) { device.unpair() }
        } message: {
            Text("You'll need to pair again from \(device.name) to reconnect.")
        }
    }
}

// MARK: - Nothing yet

struct NoDevicesView: View {
    let appModel: DomoAppModel

    var body: some View {
        VStack(spacing: 12) {
            DomoLogo()
                .padding(.bottom, 4)
            VStack(spacing: 3) {
                Text("No Devices Yet")
                    .font(.title2.bold())
                Text("Domo brings your Android phone to this Mac.")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("How It Works") { appModel.startSetup(at: .welcome) }
                Button("Add a Device…") { appModel.startSetup(at: .find) }
                    .mainButton()
            }
            .controlSize(.regular)
            // Mirroring needs no KDE Connect.
            ForEach(PhoneLinkCenter.shared.unmatched) { link in
                Button("Show \(link.name)'s screen and apps…") { appModel.selectedPhoneId = link.id }
                    .buttonStyle(.textLink)
                    .font(.callout)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// To compare with the other screen before anybody accepts.
struct PairingCodeBox: View {
    let code: String
    let name: String

    var body: some View {
        VStack(spacing: 4) {
            Text(code)
                .font(.system(.title2, design: .monospaced).bold())
                .textSelection(.enabled)
            Text("Accept only if \(name) shows the same code.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .glassPanel()
    }
}

// MARK: - Sheets

struct PairRequestSheet: View {
    let request: PairRequestViewModel
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            DeviceHero(type: request.deviceType, isActive: true)

            VStack(spacing: 4) {
                Text("Pair with \(request.deviceName)?")
                    .font(.title3.bold())
                Text("Only accept if you just started pairing on \(request.deviceName).")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let code = request.code { PairingCodeBox(code: code, name: request.deviceName) }

            HStack(spacing: 8) {
                Button(role: .cancel, action: onDecline) {
                    Text("Decline").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)

                Button(action: onAccept) {
                    Text("Pair").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .mainButton()
            }
        }
        .padding(20)
        .frame(width: 390)
        .compactControls()
        .controlSize(.regular)
        .interactiveDismissDisabled()
    }
}

struct ConnectByIPSheet: View {
    /// Resolves and adds the address; false if it couldn't be resolved.
    let onConnect: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var isResolving = false
    @State private var failedAddress: String?
    @FocusState private var isFocused: Bool

    private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// An IPv4 address or a host name such as a Tailscale MagicDNS name.
    private var isPlausible: Bool {
        guard !trimmed.isEmpty, trimmed.count <= 253, !trimmed.hasPrefix("."), !trimmed.hasSuffix("..") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        return trimmed.unicodeScalars.allSatisfy(allowed.contains)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Connect by Address")
                    .font(.headline)
                Text("Use your phone's Wi-Fi IP address (Settings › About phone › Status), or its Tailscale address or name to connect from anywhere.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField("Address", text: $address, prompt: Text("192.168.1.45 or phone.tailnet.ts.net"))
                    .compactField()
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onSubmit(connect)
                    .onChange(of: address) { failedAddress = nil }

                if let failedAddress {
                    Text("Couldn't find “\(failedAddress)”. Check the address, and that Tailscale is connected if you're using it.")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                if isResolving {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Connect", action: connect)
                    .keyboardShortcut(.defaultAction)
                    .mainButton()
                    .disabled(!isPlausible || isResolving)
            }
        }
        .padding(16)
        .frame(width: 410)
        .compactControls()
        .onAppear { isFocused = true }
    }

    private func connect() {
        guard isPlausible, !isResolving else { return }
        let target = trimmed
        isResolving = true
        Task {
            let added = await onConnect(target)
            isResolving = false
            if added {
                dismiss()
            } else {
                failedAddress = target
            }
        }
    }
}
