//
//  ADBTool.swift
//  Domo
//
//  Finds the adb tool on this Mac and starts its server. That's the only thing
//  the tool itself is run for; everything else goes through `ADBClient`.
//

import Foundation

nonisolated enum ADBTool {
    /// Settings › Screen › adb, when the automatic search isn't right.
    static let pathKey = "mirror_adb_path"

    /// Where people keep adb: a personal bin folder, Homebrew, MacPorts, the
    /// Android SDK, and the folder Google's download unpacks to.
    static var searchPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let environment = ProcessInfo.processInfo.environment
        var folders = [
            "\(home)/.bin", "\(home)/bin", "\(home)/.local/bin",
            "/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
            "\(home)/Library/Android/sdk/platform-tools",
            "\(home)/platform-tools", "\(home)/Downloads/platform-tools",
        ]
        for variable in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
            if let sdk = environment[variable] { folders.append("\(sdk)/platform-tools") }
        }
        folders += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return folders.map { "\($0)/adb" }
    }

    static var path: String? {
        let manager = FileManager.default
        if let chosen = UserDefaults.standard.string(forKey: pathKey), !chosen.isEmpty, manager.isExecutableFile(atPath: chosen) {
            return chosen
        }
        return searchPaths.first { manager.isExecutableFile(atPath: $0) }
    }

    /// Makes sure an adb server is running. Blocking.
    static func startServer(for client: ADBClient) throws {
        if client.isServerRunning { return }
        guard let path else { throw ADBFailure.noServer }
        DomoLog("[ADB] Starting the adb server with \(path)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = client.port == ADBClient.usualPort ? ["start-server"] : ["-P", "\(client.port)", "start-server"]
        // The server keeps running and would hold on to a pipe, so its output
        // goes nowhere.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw ADBFailure.noServer }

        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if client.isServerRunning { return }
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw ADBFailure.noServer
    }
}
