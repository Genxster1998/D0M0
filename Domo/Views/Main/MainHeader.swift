//
//  MainHeader.swift
//  Domo
//
//  The main window's top row, which is its title bar too: which device, how
//  it's doing, and what's done to it most.
//

import SwiftUI

struct MainHeader: View {
    let appModel: DomoAppModel
    let choice: SectionChoice?
    let phone: PhoneLink?

    @AppStorage(RailMode.sectionsKey) private var railMode: RailMode = .pinned
    @State private var deviceToUnpair: DeviceViewModel?

    static let height: CGFloat = 32
    /// The window's own three buttons are there.
    private static let buttons: CGFloat = 78

    private var device: DeviceViewModel? { choice?.device }

    var body: some View {
        HStack(spacing: 8) {
            deviceMenu
            if let choice, railMode != .pinned { sectionMenu(choice) }
            if let device, device.isConnected { DeviceStatusLine(device: device) }
            Spacer(minLength: 0)
            nearby
            if let device, device.isConnected { actions(for: device) }
        }
        .padding(.leading, Self.buttons)
        .padding(.trailing, 6)
        .frame(height: Self.height)
        .background(WindowHandle())
        .confirmationDialog(
            "Unpair \(deviceToUnpair?.name ?? "device")?",
            isPresented: Binding(get: { deviceToUnpair != nil }, set: { if !$0 { deviceToUnpair = nil } }),
            presenting: deviceToUnpair
        ) { device in
            Button("Unpair", role: .destructive) { device.unpair() }
        } message: { device in
            Text("You'll need to pair again from \(device.name) to reconnect.")
        }
    }

    // MARK: - Which device

    private var deviceMenu: some View {
        Menu {
            if !appModel.pairedDevices.isEmpty {
                Section("My Devices") {
                    ForEach(appModel.pairedDevices) { item(for: $0) }
                }
            }
            if !appModel.availableDevices.isEmpty {
                Section("Nearby") {
                    ForEach(appModel.availableDevices) { item(for: $0) }
                }
            }
            let others = PhoneLinkCenter.shared.unmatched
            if !others.isEmpty {
                Section("Screen Only") {
                    ForEach(others) { link in
                        Toggle(isOn: Binding(get: { phone === link }, set: { _ in appModel.selectedPhoneId = link.id })) {
                            Label(link.name, systemImage: "iphone")
                            Text("Connected through adb only")
                        }
                    }
                }
            }
            Divider()
            Button("Add a Device…", systemImage: "plus") { appModel.startSetup(at: .find) }
            Button("Connect by Address…", systemImage: "network") { appModel.isShowingConnectByIP = true }
            if let device, device.status != .available {
                Divider()
                Button("Unpair \(device.name)…", systemImage: "minus.circle", role: .destructive) { deviceToUnpair = device }
            }
        } label: {
            HStack(spacing: 5) {
                if let device {
                    Image(systemName: device.deviceType.systemImageName)
                        .foregroundStyle(device.isConnected ? AnyShapeStyle.mark : AnyShapeStyle(.secondary))
                }
                Text(phone?.name ?? device?.name ?? "Domo")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(height: 22)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose a device")
    }

    private func item(for other: DeviceViewModel) -> some View {
        Toggle(isOn: Binding(get: { phone == nil && appModel.selectedDeviceId == other.id }, set: { _ in appModel.select(other) })) {
            Label(other.name, systemImage: other.deviceType.systemImageName)
            Text(other.statusLine)
        }
    }

    /// An unpaired device that just turned up would go unnoticed in the menu.
    @ViewBuilder
    private var nearby: some View {
        let others = appModel.availableDevices.filter { $0.id != device?.id }
        if let first = others.first {
            let label = Label(others.count == 1 ? "\(first.name) nearby" : "\(others.count) nearby", systemImage: "dot.radiowaves.left.and.right")
                .font(.caption)
                .lineLimit(1)
            // Without its text rather than with half of it.
            ViewThatFits(in: .horizontal) {
                Button { appModel.select(first) } label: { label.fixedSize() }
                Button { appModel.select(first) } label: { label.labelStyle(.iconOnly) }
            }
            .glassButton()
            .help("Pair with \(first.name)")
            .layoutPriority(1)
        }
    }

    // MARK: - Which section

    /// Stands in for the rail while that's hidden.
    private func sectionMenu(_ choice: SectionChoice) -> some View {
        Menu {
            ForEach(choice.sections) { section in
                Toggle(isOn: Binding(get: { choice.current == section }, set: { _ in appModel.section = section })) {
                    Label(section.title, systemImage: section.systemImage)
                }
                .disabled(!choice.isAvailable(section))
            }
            Divider()
            Button("Keep the Side Buttons", systemImage: "sidebar.left") { railMode = .pinned }
            SettingsLink { Label("Settings…", systemImage: "gearshape") }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: choice.current.systemImage)
                Text(choice.current.title)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .frame(height: 22)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose a section")
    }

    // MARK: - What's done to it

    private func actions(for device: DeviceViewModel) -> some View {
        HStack(spacing: Appearance.shared.usesGlass ? 0 : 2) {
            if device.canBeMirrored, let link = PhoneLinkCenter.shared.link(for: device.id) {
                IconButton(title: "Open \(device.name)'s screen (⇧⌘S)", symbol: "iphone.gen3") { appModel.openScreen() }
                IconButton(title: "Scan with \(device.name)'s camera (⌥⌘S)", symbol: "doc.viewfinder") { ScanCenter.shared.open(.document, on: link) }
            }
            IconButton(title: "Ring \(device.name) at full volume", symbol: "speaker.wave.3") { device.findMyPhone() }
            if device.canLock {
                let toggle = device.lockToggle
                IconButton(title: "\(toggle.title) \(device.name)", symbol: toggle.symbol) { device.toggleLock() }
                    .contextMenu { LockMenu(device: device) }
                    .disabled(PhoneUnlocker.shared.busy.contains(device.id))
            }
            IconButton(title: "Send this Mac's clipboard to \(device.name)", symbol: "doc.on.clipboard") { device.sendClipboard() }
            IconButton(title: "Send files to \(device.name)", symbol: "paperplane") {
                device.sendFiles(FilePicker.chooseFiles(sendingTo: device.name))
            }
        }
        .glassGroup()
    }
}

/// How a device is connected, its battery and its mobile network.
struct DeviceStatusLine: View {
    let device: DeviceViewModel

    var body: some View {
        HStack(spacing: 8) {
            if device.isViaCable {
                item("USB", symbol: "cable.connector", tint: AnyShapeStyle(.green))
            } else if device.isViaBluetooth {
                item("Bluetooth", symbol: "dot.radiowaves.left.and.right", tint: AnyShapeStyle(.green))
            } else {
                item(device.isViaTailscale ? "Tailscale" : "Wi-Fi",
                     symbol: device.isViaTailscale ? "point.3.connected.trianglepath.dotted" : "wifi", tint: AnyShapeStyle(.green))
            }
            if let battery = device.batteryPercent {
                item("\(battery)%", symbol: DeviceSymbols.battery(battery, charging: device.isCharging),
                     tint: battery < 20 && !device.isCharging ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            if let network = device.networkType, !network.isEmpty {
                item(network, symbol: "cellularbars", tint: AnyShapeStyle(.secondary))
            }
        }
        .font(.caption)
        .lineLimit(1)
        .fixedSize()
    }

    private func item(_ text: String, symbol: String, tint: AnyShapeStyle) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
