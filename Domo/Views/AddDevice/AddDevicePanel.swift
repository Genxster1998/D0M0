//
//  AddDevicePanel.swift
//  Domo
//
//  Floats over the main window while a device is added: at the first start
//  from the very beginning, later right from the search.
//

import CoreImage.CIFilterBuiltins
import SwiftUI

/// The panel and what dims the window behind it.
struct AddDeviceLayer: View {
    let appModel: DomoAppModel

    var body: some View {
        ZStack {
            if let setup = appModel.setup {
                Rectangle()
                    .fill(.black.opacity(0.32))
                    .ignoresSafeArea()
                    // Nothing behind it can be clicked meanwhile.
                    .contentShape(.rect)
                    .onTapGesture {}
                    .transition(.opacity)
                AddDevicePanel(appModel: appModel, setup: setup)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.38, bounce: 0.22), value: appModel.setup != nil)
    }
}

struct AddDevicePanel: View {
    let appModel: DomoAppModel
    @Bindable var setup: DeviceSetup
    static let width: CGFloat = 460
    private static var radius: CGFloat { max(GlassMetrics.glassRadius, GlassMetrics.panelRadius) }

    var body: some View {
        VStack(spacing: 0) {
            switch setup.page {
            case .welcome: WelcomePage(appModel: appModel, setup: setup)
            case .find: FindPage(appModel: appModel, setup: setup)
            case .done(let id): DonePage(appModel: appModel, device: appModel.connectedDevices.first { $0.id == id })
            }
        }
        .frame(width: Self.width)
        .floatingPanel(radius: Self.radius)
        .overlay {
            if case .done = setup.page { ArrivalWave(radius: Self.radius, top: DonePage.top + Arrival.size.height - Arrival.middle) }
        }
        .animation(.smooth(duration: 0.3), value: setup.page)
        .controlSize(.regular)
    }
}

/// The buttons at the end of each page.
private struct PageButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .padding(.top, 8)
    }
}

// MARK: - Before anything else

private struct WelcomePage: View {
    let appModel: DomoAppModel
    let setup: DeviceSetup
    @State private var gaze: CGPoint?
    private static let play = URL(string: "https://play.google.com/store/apps/details?id=org.kde.kdeconnect_tp")!
    private static let fdroid = URL(string: "https://f-droid.org/packages/org.kde.kdeconnect_tp/")!

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 3) {
                LivingMascot(mood: .hello, width: 74, gaze: gaze)
                    .padding(.bottom, 5)
                Text("Welcome to Domo")
                    .font(.title2.bold())
                Text("Three small things on the phone, and it's here.")
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .center, spacing: 16) {
                VStack(spacing: 4) {
                    QRCode(text: Self.play.absoluteString)
                        .frame(width: 104, height: 104)
                    Text("Scan with the phone")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 11) {
                    step(1, "Install Domo for Android, or KDE Connect") {
                        HStack(spacing: 10) {
                            Link("Google Play", destination: Self.play)
                            Link("F-Droid", destination: Self.fdroid)
                        }
                        .font(.callout)
                    }
                    step(2, "Join this Mac's Wi-Fi, or use Tailscale on both") { EmptyView() }
                    step(3, "Open the app and leave it open") { EmptyView() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
        .contentShape(.rect)
        // It looks at the pointer.
        .onContinuousHover { hover in
            if case .active(let place) = hover {
                gaze = CGPoint(x: max(-1, min(1, (place.x - AddDevicePanel.width / 2) / 170)), y: max(-1, min(1, (place.y - 75) / 130)))
            } else {
                gaze = nil
            }
        }
        PageButtons {
            Button("Not Now") { appModel.endSetup() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Find My Phone") { appModel.startSetup(at: .find) }
                .mainButton()
                .keyboardShortcut(.defaultAction)
        }
    }

    private func step(_ number: Int, _ title: String, @ViewBuilder detail: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(AnyShapeStyle.mark)
                .accessibilityLabel("Step \(number)")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                detail()
            }
        }
    }
}

private struct QRCode: View {
    let text: String
    var label = "A code with the address of KDE Connect"

    private var picture: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }

    var body: some View {
        if let picture {
            Image(decorative: picture, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(7)
                .background(.white, in: .rect(cornerRadius: GlassMetrics.panelRadius))
                .accessibilityLabel(label)
        }
    }
}

// MARK: - Looking

private struct FindPage: View {
    let appModel: DomoAppModel
    let setup: DeviceSetup

    private var devices: [DeviceViewModel] {
        setup.found.compactMap { id in appModel.availableDevices.first { $0.id == id } }
    }
    private var chosen: DeviceViewModel? { devices.first(where: \.isAwaitingPairing) }

    private var status: String {
        let scan = appModel.scan
        if let chosen { return "Waiting for \(chosen.name)…" }
        if devices.count > DeviceRadar.mostShown { return "\(devices.count) nearby. The menu at the top left has all of them." }
        if !devices.isEmpty { return "Click a device to pair." }
        return scan.isRunning ? "Looking on Wi-Fi and Tailscale…" : "Nothing found. Is the app open on the phone, on the same network?"
    }

    var body: some View {
        if setup.showsCode {
            CodeView()
                .frame(height: Self.height)
        } else {
            nearby
        }
        PageButtons {
            Button("Close") { appModel.endSetup() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if !setup.showsCode {
                Button("Connect by Address…") { appModel.isShowingConnectByIP = true }
            }
            Button(setup.showsCode ? "Look Nearby" : "Show QR Code") { setup.showsCode.toggle() }
        }
        .animation(.smooth(duration: 0.25), value: chosen?.id)
    }

    private static let height: CGFloat = 252

    @ViewBuilder
    private var nearby: some View {
        DeviceRadar(scan: appModel.scan, devices: devices) { $0.pair() }
            .frame(height: Self.height)
            .clipped()
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add a Device").font(.headline)
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
                .padding(14)
            }
            .overlay(alignment: .topTrailing) {
                Group {
                    if appModel.scan.isRunning {
                        ScanSpokes(scan: appModel.scan, size: 38)
                    } else {
                        IconButton(title: "Look again", symbol: "arrow.clockwise", labelEdge: .leading) { appModel.scan.start() }
                            .frame(width: 36, height: 36)
                    }
                }
                .padding(12)
            }
            .onAppear { setup.note(appModel.availableDevices.map(\.id)) }
            .onChange(of: appModel.availableDevices.map(\.id)) { _, ids in setup.note(ids) }
        if let chosen {
            HStack(spacing: 12) {
                if let code = chosen.pairingCode {
                    Text(code)
                        .font(.system(.title2, design: .monospaced).bold())
                        .textSelection(.enabled)
                    Text("Accept on \(chosen.name), but only if it shows this code.")
                } else {
                    Text("Accept the request on \(chosen.name).")
                }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// For Domo for Android to scan. KDE Connect can't.
private struct CodeView: View {
    @State private var offer: PairingOffer?

    var body: some View {
        HStack(spacing: 18) {
            QRCode(text: offer?.text ?? "", label: "A code that pairs a phone with this Mac")
                .frame(width: 200, height: 200)
            VStack(alignment: .leading, spacing: 8) {
                Text("Pair with a Code").font(.headline)
                Text("In Domo for Android, open Devices and tap the code at the top. Then point the phone here.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Whoever scans it is paired at once. It works for one phone, and changes every two minutes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .task {
            // A new one before the old one ends, or once it has been used.
            while !Task.isCancelled {
                if offer.map({ PairingOffers.shared.isOpen($0, at: Date().addingTimeInterval(10)) }) != true {
                    offer = PairingOffers.shared.make()
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { PairingOffers.shared.withdraw() }
    }
}

// MARK: - There it is

private struct DonePage: View {
    let appModel: DomoAppModel
    let device: DeviceViewModel?
    static let top: CGFloat = 8

    var body: some View {
        VStack(spacing: 10) {
            ArrivingMascot(symbol: device?.deviceType.systemImageName ?? "iphone.gen3")
                .padding(.bottom, 4)
            VStack(spacing: 3) {
                Text("\(device?.name ?? "The device") Is Connected")
                    .font(.title2.bold())
                Text("Notifications, messages, files and the clipboard go both ways now.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if appModel.isNotificationPermissionDenied {
                HStack(spacing: 8) {
                    Label("Notifications are turned off for Domo on this Mac.", systemImage: "bell.slash.fill")
                        .font(.callout)
                    Button("Turn On…") { appModel.openNotificationSettings() }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, Self.top)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        PageButtons {
            if let device, device.canBeMirrored {
                Button("Set Up Screen & Apps…") {
                    if let link = PhoneLinkCenter.shared.link(for: device.id) {
                        DomoService.shared.shizukuPlugin.askIfNeeded(for: link)
                    } else if DomoService.shared.shizukuPlugin.states[device.id]?.isWorthAsking == true {
                        DomoService.shared.shizukuPlugin.ask(device.id)
                    }
                    appModel.section = .screen
                    appModel.endSetup()
                }
            }
            Spacer()
            Button("Done") { appModel.endSetup() }
                .mainButton()
                .keyboardShortcut(.defaultAction)
        }
    }
}
