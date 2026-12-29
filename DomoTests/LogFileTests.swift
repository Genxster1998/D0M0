//
//  LogFileTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

struct LogFileTests {
    private func rights(_ file: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
    }

    /// Nobody else reads it, it doesn't grow forever, and it's fine to delete it.
    @Test func keepsToItself() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-log-\(UUID().uuidString)/Domo", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let log = LogFile(in: folder, limit: 20)
        log.append("The first line is long\n")
        log.settle()
        let (file, around) = (try rights(log.place), try rights(folder))
        #expect(file == 0o600 && around == 0o700)
        log.append("second\n")
        log.append("third\n")
        log.settle()
        let (now, before) = (try String(contentsOf: log.place, encoding: .utf8), try String(contentsOf: log.earlier, encoding: .utf8))
        #expect(now == "second\nthird\n" && before == "The first line is long\n")
        try FileManager.default.removeItem(at: folder)
        log.append("fourth\n")
        log.settle()
        let last = try String(contentsOf: log.place, encoding: .utf8)
        #expect(last == "fourth\n")
    }
}
