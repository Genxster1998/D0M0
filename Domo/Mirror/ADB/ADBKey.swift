//
//  ADBKey.swift
//  Domo
//
//  Phones know this Mac by adb's key. adb's server reads it once, when it
//  starts, and is a stranger to every phone if it couldn't. That happens right
//  after login when ~/.android is on another disk, which isn't there yet.
//

import Darwin
import Foundation

nonisolated struct ADBKey {
    /// Where adb looks for it.
    var folder = (ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) + "/.android"
    /// Where all of adb's servers write down what they do.
    var log = (ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp") + "/adb.\(getuid()).log"
    var defaults = UserDefaults.standard
    /// How long it's worth waiting for, in seconds.
    var patience = 90.0

    private static let seenKey = "mirror_adb_key_seen"

    var isThere: Bool {
        guard FileManager.default.isReadableFile(atPath: folder + "/adbkey") else { return false }
        if !defaults.bool(forKey: Self.seenKey) { defaults.set(true, forKey: Self.seenKey) }
        return true
    }

    /// Its folder is closed, leads nowhere, or lost all that was in it. Without
    /// any of that, adb is new here and makes a key by itself.
    var isOnItsWay: Bool {
        let manager = FileManager.default
        // Says something about a link even if that leads nowhere.
        guard !isThere, (try? manager.attributesOfItem(atPath: folder)) != nil else { return false }
        guard let content = try? manager.contentsOfDirectory(atPath: folder) else { return true }
        return content.isEmpty && defaults.bool(forKey: Self.seenKey)
    }

    // MARK: - Servers without it

    /// The server a client talks to, if it came up without the key.
    func keylessServer(for client: ADBClient) -> pid_t? {
        guard let file = FileHandle(forReadingAtPath: log) else { return nil }
        defer { try? file.close() }
        // It gets long while somebody looks for a problem with adb.
        let end = (try? file.seekToEnd()) ?? 0, limit: UInt64 = 1 << 20
        try? file.seek(toOffset: end > limit ? end - limit : 0)
        guard let data = try? file.readToEnd() else { return nil }
        return Self.keylessServers(in: String(decoding: data, as: UTF8.self)).first { server in
            // "adb -L tcp:5037 fork-server server --reply-fd 4"
            Self.arguments(of: server).contains { $0.hasPrefix("tcp:") && $0.hasSuffix(":\(client.port)") }
        }
    }

    /// Servers that said they have none, by their process. A process that had
    /// the same number later may have one.
    static func keylessServers(in log: String) -> Set<pid_t> {
        let start = "--- adb starting (pid "
        var found = Set<pid_t>()
        for line in log.split(whereSeparator: \.isNewline) {
            if line.hasPrefix(start), let server = pid_t(line.dropFirst(start.count).prefix(while: \.isNumber)) {
                found.remove(server)
            } else if line.contains("Failed to load (or generate) user key"),
                      // "12-25 21:02:15.648   787  8503 E adb     : auth.cpp:421 Failed …"
                      let server = line.split(separator: " ").compactMap({ pid_t($0) }).first {
                found.insert(server)
            }
        }
        return found
    }

    /// How a program was started, and what it was told about its surroundings.
    /// Empty when it isn't running.
    static func arguments(of process: pid_t) -> [String] {
        var request = [CTL_KERN, KERN_PROCARGS2, process], size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        return bytes.prefix(size).split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }
}
