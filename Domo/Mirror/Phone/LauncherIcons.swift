//
//  LauncherIcons.swift
//  Domo
//
//  A phone's launcher keeps every app's name and finished icon in a small
//  database, with the shapes and packs that somebody chose there. Reading that
//  takes root. Without it, there's AndroidIcons.
//

import Foundation
import SQLite3

nonisolated struct LauncherIcon: Equatable, Sendable {
    var package: String
    var activity: String
    var name: String
    var icon: Data?
}

nonisolated enum LauncherIcons {
    /// Launchers built on Android's own (most of them) name the database this way.
    static let database = "app_icons.db"

    /// Copies the phone's icon database and reads it.
    static func read(launcher: String, from serial: String, adb: ADBClient) throws -> [LauncherIcon] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // The newest changes may still be in the second file.
        for suffix in ["", "-wal"] {
            let path = "/data/user/0/\(launcher)/databases/\(database)\(suffix)"
            let result = try adb.shell("su -c \(ADBClient.quote("cat \(path)"))", on: serial, timeout: 40)
            if result.status == 0, !result.output.isEmpty {
                try result.output.write(to: folder.appendingPathComponent(database + suffix))
            } else if suffix.isEmpty {
                throw ADBFailure.commandFailed(result.errorText.isEmpty ? "The launcher keeps no icons." : result.errorText)
            }
        }
        return try read(folder.appendingPathComponent(database))
    }

    static func read(_ file: URL) throws -> [LauncherIcon] {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        guard sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw ADBFailure.commandFailed("The launcher's icons couldn't be read.")
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        // Profile 0 is the owner; a work profile lists its apps again.
        let query = "SELECT componentName, label, icon FROM icons WHERE profileId = 0"
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else {
            throw ADBFailure.commandFailed("The launcher's icons couldn't be read.")
        }

        var icons: [LauncherIcon] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let raw = sqlite3_column_text(statement, 0) else { continue }
            let parts = String(cString: raw).split(separator: "/", maxSplits: 1).map(String.init)
            // "com.example/." stands for the whole package.
            guard parts.count == 2, !parts[1].hasSuffix(".") else { continue }
            let name = sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""
            var icon: Data?
            if let bytes = sqlite3_column_blob(statement, 2) {
                icon = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2)))
            }
            icons.append(LauncherIcon(package: parts[0], activity: PhoneApp.fullName(of: parts[1], in: parts[0]), name: name, icon: icon))
        }
        return icons
    }
}
