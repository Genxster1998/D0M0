//
//  AppCatalog.swift
//  Domo
//
//  The apps on a phone that can be opened in a window, with their names and
//  icons. Kept on disk, so the list is there before the phone is.
//

import AppKit
import Foundation
import ImageIO
import Observation

nonisolated struct PhoneApp: Codable, Hashable, Identifiable, Sendable {
    let package: String
    var activity: String
    var name: String

    var id: String { package }

    /// ".Main" is short for "com.example.Main".
    static func fullName(of activity: String, in package: String) -> String {
        activity.hasPrefix(".") ? package + activity : activity
    }

    /// Something readable for an app whose name isn't known: "com.example.my_notes" → "My Notes".
    static func guessedName(for package: String) -> String {
        let last = package.split(separator: ".").last.map(String.init) ?? package
        return last.split(whereSeparator: { "_-".contains($0) }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Parses the answer of "pm list packages".
    static func packages(in list: String) -> Set<String> {
        Set(list.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix("package:") ? String(line.dropFirst(8)) : nil
        })
    }

    /// Android's reason for not removing an app, in words.
    static func whyItStays(_ name: String, said: String) -> String {
        if said.contains("DEVICE_POLICY_MANAGER") { return "\(name) manages this phone. Turn it off among the phone's device admin apps first." }
        if said.contains("RESTRICTED") || said.contains("OWNER_BLOCKED") { return "The phone doesn't allow removing \(name)." }
        if said.contains("not installed") { return "\(name) isn't on the phone anymore." }
        return "\(name) wasn't uninstalled. The phone said: \(said.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// Parses Android's list of components, one per line. An app with several
    /// ways in is listed once.
    static func parse(_ components: String) -> [PhoneApp] {
        var seen = Set<String>()
        return components.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0].contains("."), !parts[0].contains(" "), seen.insert(parts[0]).inserted else { return nil }
            return PhoneApp(package: parts[0], activity: fullName(of: parts[1], in: parts[0]), name: guessedName(for: parts[0]))
        }
    }
}

@Observable
final class AppCatalog {
    private(set) var apps: [PhoneApp] = []
    /// Those that somebody installed, and so may remove.
    private(set) var removable: Set<String> = []
    private(set) var isLoading = false
    private(set) var problem: String?
    /// Packages, the last opened first.
    private(set) var recents: [String] = []
    /// Goes up when icons change, so views look again.
    private(set) var iconVersion = 0

    @ObservationIgnored private let link: PhoneLink
    @ObservationIgnored private let client: ADBClient
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var missing = Set<String>()
    /// Apps whose icons the phone couldn't tell, so there's no use in asking.
    @ObservationIgnored private var iconless = Set<String>()
    @ObservationIgnored private var refreshed: Date?

    /// Settings › Screen: ask for root to read names and icons from the launcher.
    static let rootKey = "mirror_use_root"
    static var usesRoot: Bool { UserDefaults.standard.object(forKey: rootKey) as? Bool ?? true }

    private nonisolated static let home = "cmd package resolve-activity --brief --components -a android.intent.action.MAIN -c android.intent.category.HOME"
    private nonisolated static let launchable = "cmd package query-activities --brief --components -a android.intent.action.MAIN -c android.intent.category.LAUNCHER"

    init(link: PhoneLink, client: ADBClient, folder: URL? = nil) {
        self.link = link
        self.client = client
        self.folder = folder ?? URL.cachesDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Domo", isDirectory: true)
            .appendingPathComponent("Phones", isDirectory: true)
            .appendingPathComponent(link.id.filter { $0.isLetter || $0.isNumber }, isDirectory: true)
        if let data = try? Data(contentsOf: self.folder.appendingPathComponent("apps.json")) {
            apps = (try? JSONDecoder().decode([PhoneApp].self, from: data)) ?? []
        }
        recents = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
    }

    private var recentsKey: String { "mirror_recent_apps_\(link.id)" }

    func app(_ package: String) -> PhoneApp? { apps.first { $0.package == package } }

    var recentApps: [PhoneApp] { recents.compactMap(app) }

    func markOpened(_ app: PhoneApp) {
        recents = Array(([app.package] + recents.filter { $0 != app.package }).prefix(12))
        UserDefaults.standard.set(recents, forKey: recentsKey)
    }

    func icon(for package: String) -> NSImage? {
        _ = iconVersion
        if let icon = icons[package] { return icon }
        guard !missing.contains(package) else { return nil }
        guard let picture = Self.picture(at: Self.iconFile(package, in: folder)) else {
            missing.insert(package)
            return nil
        }
        let icon = NSImage(cgImage: Self.shaped(picture), size: .zero)
        icons[package] = icon
        return icon
    }

    /// The icon as the phone has it, for whoever gives it a shape of its own.
    func picture(for package: String) -> CGImage? {
        Self.picture(at: Self.iconFile(package, in: folder)) ?? icon(for: package)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    nonisolated private static func picture(at file: URL) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// As large as it's ever shown. Phones keep most icons as full squares, and
    /// cut them out when they show them. Here those get small corners, and a
    /// margin like icons with a shape of their own have.
    nonisolated static func shaped(_ picture: CGImage) -> CGImage {
        let isSquare = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(picture.alphaInfo)
        guard isSquare || picture.width > 128, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return picture }
        let side = CGFloat(min(picture.width, 128)), size = Int((isSquare ? side / AppIcon.share : side).rounded())
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return picture }
        let margin = (CGFloat(size) - side) / 2, frame = CGRect(x: margin, y: margin, width: side, height: side)
        context.interpolationQuality = .high
        if isSquare {
            let radius = side * AppIcon.roundness
            context.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
        }
        context.draw(picture, in: frame)
        return context.makeImage() ?? picture
    }

    nonisolated private static func iconFile(_ package: String, in folder: URL) -> URL {
        folder.appendingPathComponent("icons", isDirectory: true).appendingPathComponent("\(package).png")
    }

    // MARK: - Loading

    /// The phone's app told of an app that came, went or changed.
    func listChanged() {
        refreshed = nil
        iconless = []
        if link.isInUse { refresh() }
    }

    /// Reads the list again when it's old, or right away when asked to.
    func refresh(force: Bool = false) {
        guard !isLoading, let serial = link.route?.serial else { return }
        if !force, let refreshed, Date().timeIntervalSince(refreshed) < 300 { return }
        isLoading = true
        problem = nil
        let known = force ? [] : apps
        if force { self.iconless = [] }
        let (client, folder, usesRoot, iconless) = (self.client, self.folder, Self.usesRoot, self.iconless)
        let listed: @Sendable () -> [LauncherIcon] = link.known.deviceId.map { DomoService.shared.appListPlugin.apps(of: $0).reader } ?? { [] }
        Task {
            defer { isLoading = false }
            do {
                let (list, others, installed) = try await Background.run {
                    let (list, others) = try Self.read(from: serial, known: known, iconless: iconless, usesRoot: usesRoot, folder: folder, client: client,
                                                       listed: listed)
                    return (list, others, PhoneApp.packages(in: (try? client.run("pm list packages -3", on: serial).text) ?? ""))
                }
                removable = installed
                refreshed = Date()
                self.iconless = others
                if list != apps {
                    apps = list
                    DomoShortcuts.appsChanged()
                }
                icons = [:]
                missing = []
                iconVersion += 1
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// Removes an app and its data from the phone.
    func uninstall(_ app: PhoneApp) async throws {
        do {
            let said = try await link.run("pm uninstall --user 0 \(ADBClient.quote(app.package))", timeout: 60).text
            guard said.contains("Success") else { throw ADBFailure.commandFailed(said) }
        } catch ADBFailure.commandFailed(let said) {
            throw ADBFailure.commandFailed(PhoneApp.whyItStays(app.name, said: said))
        }
        apps.removeAll { $0.package == app.package }
        removable.remove(app.package)
        try? JSONEncoder().encode(apps).write(to: folder.appendingPathComponent("apps.json"), options: .atomic)
        DomoShortcuts.appsChanged()
        refreshed = nil
    }

    /// Lists the apps, and looks up names and icons only of those that lack
    /// them. Also returns the apps that have no icon to be had.
    private nonisolated static func read(from serial: String, known: [PhoneApp], iconless: Set<String>, usesRoot: Bool, folder: URL,
                                         client: ADBClient, listed: () -> [LauncherIcon] = { [] }) throws -> ([PhoneApp], Set<String>) {
        var apps = PhoneApp.parse(try client.run(launchable, on: serial).text), iconless = iconless
        guard !apps.isEmpty else { throw ADBFailure.commandFailed("The phone listed no apps.") }
        let names = Dictionary(known.map { ($0.package, $0.name) }, uniquingKeysWith: { a, _ in a })
        for index in apps.indices { apps[index].name = names[apps[index].package] ?? apps[index].name }
        var unnamed = Set(apps.map(\.package).filter { names[$0] == nil })
        // Whoever has no name yet gets a new icon as well.
        var plain = unnamed.union(apps.map(\.package).filter { !FileManager.default.fileExists(atPath: iconFile($0, in: folder).path) }).subtracting(iconless)

        func take(_ found: [LauncherIcon]) {
            for icon in found {
                guard let index = apps.firstIndex(where: { $0.package == icon.package && $0.activity == icon.activity }) else { continue }
                if !icon.name.isEmpty {
                    apps[index].name = icon.name
                    unnamed.remove(icon.package)
                }
                if let data = icon.icon, (try? save(data, for: icon.package, in: folder)) == true { plain.remove(icon.package) }
            }
        }

        // The phone's app may have told them already.
        if !unnamed.isEmpty || !plain.isEmpty { take(listed()) }
        if !unnamed.isEmpty || !plain.isEmpty {
            // The launcher has them ready, with root and if it's one of most.
            if usesRoot, let launcher = PhoneApp.parse((try? client.shell(home, on: serial).text) ?? "").first?.package {
                do {
                    take(try LauncherIcons.read(launcher: launcher, from: serial, adb: client))
                } catch {
                    DomoLog("[Mirror] No icons from \(launcher): \(error.localizedDescription)")
                }
            }
            // Android has the rest, and lets everybody ask.
            let wanted = unnamed.union(plain)
            if !wanted.isEmpty {
                do {
                    let start = Date(), found = try AndroidIcons.read(wanted.count > 40 ? [] : wanted.sorted(), from: serial, adb: client)
                    take(found)
                    iconless.formUnion(plain)
                    DomoLog("[Mirror] Android told \(found.count) names and icons in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                } catch {
                    DomoLog("[Mirror] No icons from Android: \(error.localizedDescription)")
                }
            }
            if !unnamed.isEmpty, let all = try? ScrcpyServer.appNames(on: serial, adb: client) {
                for index in apps.indices where unnamed.contains(apps[index].package) {
                    apps[index].name = all[apps[index].package] ?? apps[index].name
                }
            }
        }
        apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(apps).write(to: folder.appendingPathComponent("apps.json"), options: .atomic)
        return (apps, iconless)
    }

    /// False for one that the Mac can't draw: some launchers use a format of
    /// their own.
    private nonisolated static func save(_ icon: Data, for package: String, in folder: URL) throws -> Bool {
        guard icon.starts(with: [0x89, 0x50, 0x4E, 0x47]) || icon.starts(with: Array("RIFF".utf8)) else { return false }
        let file = iconFile(package, in: folder)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try icon.write(to: file, options: .atomic)
        return true
    }

    #if DEBUG
    /// Sample apps for screenshots and design work.
    func showDemo(_ sample: [PhoneApp], icons images: [String: NSImage], recents names: [String]) {
        apps = sample
        removable = Set(sample.map(\.package))
        icons = images
        recents = names
        refreshed = .distantFuture
        iconVersion += 1
    }
    #endif
}
