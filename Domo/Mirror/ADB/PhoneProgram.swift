//
//  PhoneProgram.swift
//  Domo
//
//  A program that comes with the app and runs on the phone: a single file in
//  the phone's temporary folder, where adb may write, which Android starts
//  directly. Nothing is installed.
//

import Foundation

nonisolated struct PhoneProgram: Sendable {
    /// Its name in the app. They aren't called .jar there, as Xcode leaves such
    /// files out of apps.
    let resource: String
    let path: String
    /// Of the file's right version, in SHA-256.
    let checksum: String

    /// Our own exit code for "the file isn't there".
    static let isMissing: UInt8 = 42

    var bundledFile: URL? { Self.bundledFile(resource) }
    static func bundledFile(_ resource: String) -> URL? { Bundle.main.url(forResource: resource, withExtension: "dat") }

    /// How a command starts that needs it.
    var check: String { "[ \"$(sha256sum < \(path) 2>/dev/null | cut -c1-64)\" = \(checksum) ] || exit \(Self.isMissing); " }

    /// Does the work, and brings the program to the phone if it turns out to
    /// be missing there.
    func installing<Value>(on serial: String, adb: ADBClient, _ work: () throws -> Value) throws -> Value {
        do {
            return try work()
        } catch ScrcpyFailure.notInstalled {
            try install(on: serial, adb: adb)
            return try work()
        }
    }

    private func install(on serial: String, adb: ADBClient) throws {
        guard let bundledFile, let data = try? Data(contentsOf: bundledFile) else { throw ScrcpyFailure.missingFromApp }
        // Moved into place in one step, as two windows may open at once.
        let part = "\(path).\(UInt32.random(in: 0 ... .max))"
        try adb.push(data, to: part, on: serial)
        try adb.run("mv \(part) \(path)", on: serial)
    }
}
