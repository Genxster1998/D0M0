//
//  DockApp.swift
//  Domo
//
//  The small app that stands in the Dock for a phone's window. Domo makes it
//  on this Mac, from its helper and the icon from the phone.
//

import CryptoKit
import Foundation

nonisolated struct DockApp: Equatable, Sendable {
    /// What names the window: a link that opens it.
    let window: URL
    /// Below the icon, and in the file's name.
    let name: String
    /// A folder for each phone, with one for each of its windows.
    let place: [String]

    /// Each copy of Domo has its own, such as the one that looks after itself
    /// on a real phone.
    private static let owner = Bundle.main.bundleIdentifier ?? "com.genx.domo"
    static let kind = "\(owner).window"
    static let executable = "DomoDock"

    /// `package` is the app's, or nil for the phone's screen.
    init(phone: String, package: String?, name: String) {
        window = DomoLink.window(phone: phone, package: package).url
        let plain = name.replacing(#/[\/:\p{Cc}]/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        self.name = plain.isEmpty ? package ?? "Phone" : String(plain.prefix(60))
        place = [phone, package ?? "screen"].map { $0.filter { $0.isLetter || $0.isNumber || "._-".contains($0) } }
    }

    /// The same for the same window, so that an icon somebody keeps in the Dock
    /// stays the one.
    var identifier: String { "\(Self.kind).\(Self.digest([Data(place.joined(separator: "/").utf8)]).prefix(16))" }

    static func digest(_ parts: [Data]) -> String {
        var hash = SHA256()
        for part in parts {
            hash.update(data: withUnsafeBytes(of: UInt64(part.count)) { Data($0) })
            hash.update(data: part)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Making it

    /// Next to the app's own files, where Spotlight doesn't look.
    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent(owner == "com.genx.domo" ? "Domo" : owner, isDirectory: true)
            .appendingPathComponent("Dock", isDirectory: true)
    }

    /// Its helper, inside this app.
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(executable)") }

    func url(in folder: URL = DockApp.folder) -> URL {
        place.reduce(folder) { $0.appendingPathComponent($1, isDirectory: true) }.appendingPathComponent("\(name).app", isDirectory: true)
    }

    /// Makes the app, unless there's one already that is just like it.
    func make(showing icon: Data, helper: URL = DockApp.helper, home: URL = Bundle.main.bundleURL, in folder: URL = DockApp.folder) throws -> URL {
        let files = FileManager.default, app = url(in: folder), parent = app.deletingLastPathComponent()
        let program = try Data(contentsOf: helper)
        let stamp = Self.digest([Data(name.utf8), Data(window.absoluteString.utf8), Data(home.path.utf8), icon, program])
        let known = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["DomoStamp"] as? String
        if known == stamp { return app }

        // Under another name first, so that nobody finds half of one. What's
        // left of older ones goes too.
        let draft = parent.appendingPathComponent(".new", isDirectory: true), list = try info(stamp: stamp, home: home)
        try? files.removeItem(at: draft)
        for (part, data) in [("MacOS/\(Self.executable)", program), ("Resources/Icon.icns", icon), ("Info.plist", list)] {
            let file = draft.appendingPathComponent("Contents/\(part)")
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: draft.appendingPathComponent("Contents/MacOS/\(Self.executable)").path)
        for old in try files.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) where old.pathExtension == "app" { try files.removeItem(at: old) }
        try files.moveItem(at: draft, to: app)
        Self.sign(app)
        return app
    }

    private func info(stamp: String, home: URL) throws -> Data {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"
        let info: [String: Any] = [
            "CFBundleInfoDictionaryVersion": "6.0", "CFBundlePackageType": "APPL", "CFBundleIdentifier": identifier,
            "CFBundleExecutable": Self.executable, "CFBundleName": name, "CFBundleDisplayName": name, "CFBundleIconFile": "Icon",
            "CFBundleShortVersionString": version, "CFBundleVersion": version, "LSMinimumSystemVersion": "15.0",
            "NSPrincipalClass": "NSApplication", "NSHighResolutionCapable": true,
            "DomoWindow": window.absoluteString, "DomoHome": home.path, "DomoStamp": stamp,
        ]
        return try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    }

    /// For this Mac only. macOS starts it without, too, but then takes all of
    /// them for the same app in places.
    private static func sign(_ app: URL) {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        tool.arguments = ["--force", "--sign", "-", app.path]
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        do {
            try tool.run()
            tool.waitUntilExit()
            if tool.terminationStatus != 0 { DomoLog("[Dock] codesign ended with \(tool.terminationStatus)") }
        } catch {
            DomoLog("[Dock] \(error.localizedDescription)")
        }
    }
}
