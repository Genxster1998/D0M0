//
//  AppListPlugin.swift
//  Domo
//
//  The apps on a phone with their names and icons, as Domo for Android tells
//  them. That needs neither adb nor Shizuku, and the phone tells when an app
//  was installed, updated or removed.
//

import AppKit
import Foundation
import ImageIO
import Observation

/// One entry of the phone's home screen.
nonisolated struct ListedApp: Codable, Equatable, Sendable {
    /// "com.example.app/com.example.app.Main".
    var component: String
    var name: String
    /// When it was installed or updated last. Its icon may differ after that.
    var updated: Int64

    var package: String { String(component.prefix { $0 != "/" }) }
    var activity: String { String(component.drop { $0 != "/" }.dropFirst()) }

    init(component: String, name: String, updated: Int64) {
        (self.component, self.name, self.updated) = (component, name, updated)
    }

    init?(_ entry: [String: Any]) {
        guard let component = entry["component"] as? String, component.contains("/"), !component.contains(".."),
              component.allSatisfy({ $0.isLetter || $0.isNumber || "._/$-".contains($0) }) else { return nil }
        let updated = (entry["updated"] as? NSNumber)?.int64Value ?? 0
        self.init(component: component, name: entry["name"] as? String ?? "", updated: updated)
    }
}

/// What one phone told. Kept on disk, as icons rarely change.
@Observable
final class ListedApps {
    private(set) var apps: [ListedApp] = []
    /// Goes up when icons change, so views look again.
    private(set) var iconVersion = 0
    @ObservationIgnored private let folder: URL
    /// The time of the update that each icon belongs to; also of apps that have none.
    @ObservationIgnored private var iconTimes: [String: Int64] = [:]
    @ObservationIgnored private var icons: [String: NSImage] = [:]

    init(folder: URL) {
        self.folder = folder
        func read<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
            (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        apps = read([ListedApp].self, "apps.json") ?? []
        iconTimes = read([String: Int64].self, "icons.json") ?? [:]
    }

    nonisolated private static func file(_ component: String, in folder: URL) -> URL {
        folder.appendingPathComponent("icons", isDirectory: true).appendingPathComponent(component.replacingOccurrences(of: "/", with: "~") + ".png")
    }

    /// Takes a new list, and returns the apps whose icons are missing or old.
    func take(_ list: [ListedApp]) -> [String] {
        apps = list
        let known = Set(list.map(\.component))
        for gone in iconTimes.keys where !known.contains(gone) {
            iconTimes[gone] = nil
            icons[gone] = nil
            try? FileManager.default.removeItem(at: Self.file(gone, in: folder))
        }
        save()
        return list.filter { iconTimes[$0.component] != $0.updated }.map(\.component)
    }

    /// `asked` also has the apps for which the phone had no icon.
    func take(_ found: [LauncherIcon], for asked: [String]) {
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("icons", isDirectory: true), withIntermediateDirectories: true)
        let times = Dictionary(apps.map { ($0.component, $0.updated) }, uniquingKeysWith: { first, _ in first })
        for icon in found {
            let component = "\(icon.package)/\(icon.activity)"
            guard times[component] != nil, let data = icon.icon, data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else { continue }
            try? data.write(to: Self.file(component, in: folder), options: .atomic)
            icons[component] = nil
        }
        for component in asked { iconTimes[component] = times[component] }
        iconVersion += 1
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(apps).write(to: folder.appendingPathComponent("apps.json"), options: .atomic)
        try? JSONEncoder().encode(iconTimes).write(to: folder.appendingPathComponent("icons.json"), options: .atomic)
    }

    func icon(for package: String) -> NSImage? {
        _ = iconVersion
        guard let component = apps.first(where: { $0.package == package })?.component else { return nil }
        if let icon = icons[component] { return icon }
        guard let picture = picture(for: package) else { return nil }
        let icon = NSImage(cgImage: AppCatalog.shaped(picture), size: .zero)
        icons[component] = icon
        return icon
    }

    /// As the phone sent it, without a shape.
    func picture(for package: String) -> CGImage? {
        guard let component = apps.first(where: { $0.package == package })?.component else { return nil }
        return CGImageSourceCreateWithURL(Self.file(component, in: folder) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// Names and icons for the list that comes from adb. Reads files.
    nonisolated static func all(_ apps: [ListedApp], in folder: URL) -> [LauncherIcon] {
        apps.map { app in
            LauncherIcon(package: app.package, activity: app.activity, name: app.name, icon: try? Data(contentsOf: file(app.component, in: folder)))
        }
    }

    /// For work off the main thread.
    var reader: @Sendable () -> [LauncherIcon] {
        let (apps, folder) = (self.apps, self.folder)
        return { Self.all(apps, in: folder) }
    }
}

final class AppListPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.apps.request"
    nonisolated static let listType = "kdeconnect.domo.apps"
    /// The phone draws and keeps them all in memory before it sends any.
    private static let batch = 40

    let supportedPacketTypes = [AppListPlugin.listType]
    private let folder: URL
    private var phones: [String: ListedApps] = [:]
    /// Icons that are still to be asked for.
    private var wanted: [String: [String]] = [:]

    init(folder: URL? = nil) {
        self.folder = folder ?? URL.cachesDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Domo", isDirectory: true)
            .appendingPathComponent("Listed Apps", isDirectory: true)
    }

    func apps(of deviceId: String) -> ListedApps {
        if let apps = phones[deviceId] { return apps }
        let apps = ListedApps(folder: folder.appendingPathComponent(deviceId.filter { $0.isLetter || $0.isNumber }, isDirectory: true))
        phones[deviceId] = apps
        return apps
    }

    func onConnected(connection: DeviceConnection) {
        // The icons can wait for a network.
        guard connection.detour?.isSlow != true, connection.peerDeviceInfo?.incomingCapabilities.contains(Self.requestType) == true else { return }
        connection.send(packet: NetworkPacket(type: Self.requestType))
    }

    func onDisconnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        wanted[deviceId] = nil
    }

    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, TrustStore.shared.pairedDevice(for: deviceId) != nil else { return }
        if packet.body["apps"] != nil {
            let isBusy = wanted[deviceId]?.isEmpty == false
            let list = packet.objectArray(for: "apps").compactMap(ListedApp.init)
            guard !list.isEmpty else { return }
            wanted[deviceId] = apps(of: deviceId).take(list)
            DomoLog("[AppList] \(list.count) apps, \(wanted[deviceId]?.count ?? 0) new icons")
            PhoneLinkCenter.shared.link(for: deviceId).map { MirrorCenter.shared.catalog(for: $0).listChanged() }
            // Otherwise the next answer goes on with it.
            if !isBusy { askForMore(connection, deviceId) }
        } else if packet.payloadSize ?? 0 <= 0 {
            // None of them had one.
            finish([], packet, connection, deviceId)
        }
    }

    func handlePayload(connection: DeviceConnection, packet: NetworkPacket, fileURL: URL) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, TrustStore.shared.pairedDevice(for: deviceId) != nil else { return }
        finish((try? Data(contentsOf: fileURL)).map(AndroidIcons.parse) ?? [], packet, connection, deviceId)
    }

    func handlePayloadFailure(connection: DeviceConnection, packet: NetworkPacket, error: Error) {
        // They stay wanted for the next connection.
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        wanted[deviceId] = nil
    }

    private func finish(_ icons: [LauncherIcon], _ packet: NetworkPacket, _ connection: DeviceConnection, _ deviceId: String) {
        let asked = packet.stringArray(for: "icons")
        guard !asked.isEmpty else { return }
        apps(of: deviceId).take(icons, for: asked)
        wanted[deviceId]?.removeAll(where: Set(asked).contains)
        askForMore(connection, deviceId)
    }

    private func askForMore(_ connection: DeviceConnection, _ deviceId: String) {
        guard let next = wanted[deviceId]?.prefix(Self.batch), !next.isEmpty else {
            // Those that are there now belong to the list from adb as well.
            PhoneLinkCenter.shared.link(for: deviceId).map { MirrorCenter.shared.catalog(for: $0).listChanged() }
            return
        }
        connection.send(packet: NetworkPacket(type: Self.requestType, body: ["icons": Array(next)]))
    }
}
