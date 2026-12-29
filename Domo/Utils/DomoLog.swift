//
//  DomoLog.swift
//  Domo
//
//  What Domo did, for finding out why something doesn't work. It's in
//  ~/Library/Logs/Domo, where Console shows it too. What people write, copy
//  or share has no place in there.
//

import Foundation

private nonisolated let logFile = LogFile(in: URL.libraryDirectory.appendingPathComponent("Logs/Domo", isDirectory: true))
private let dateFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

nonisolated public func DomoLog(_ message: String) {
    let line = "[\(dateFormatter.string(from: Date()))] \(message)\n"
    print(line, terminator: "")
    logFile.append(line)
}

/// An error without its text, which often has a file's name in it.
nonisolated func quietly(_ error: Error) -> String {
    let error = error as NSError
    return "\(error.domain) \(error.code)"
}

/// A file that nobody but its user can read. It starts over when it gets long,
/// and the one before that is kept.
nonisolated final class LogFile: @unchecked Sendable {
    let place: URL
    let earlier: URL
    private let limit: Int
    private let queue = DispatchQueue(label: "com.genx.domo.log", qos: .utility)

    init(in folder: URL, limit: Int = 2_000_000) {
        place = folder.appendingPathComponent("Domo.log")
        earlier = folder.appendingPathComponent("Domo (earlier).log")
        self.limit = limit
    }

    func append(_ text: String) { queue.async { [self] in write(text) } }

    /// Waits until everything is in the file.
    func settle() { queue.sync {} }

    private func write(_ text: String) {
        let manager = FileManager.default
        if let size = (try? manager.attributesOfItem(atPath: place.path))?[.size] as? Int, size > limit {
            try? manager.removeItem(at: earlier)
            try? manager.moveItem(at: place, to: earlier)
        }
        // Somebody may have tidied up meanwhile.
        if !manager.fileExists(atPath: place.path) {
            try? manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            manager.createFile(atPath: place.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let file = try? FileHandle(forWritingTo: place) else { return }
        defer { try? file.close() }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(text.utf8))
    }
}
