//
//  PhoneCodeSafe.swift
//  Domo
//
//  Keeps the PIN of a phone, if its owner wants that. It's encrypted for a key
//  that this Mac's Secure Enclave made and never gives away, and that only
//  works after Touch ID or the Mac's password. Not in the keychain: that asks
//  again after each update of an app like this one.
//

import Foundation
import LocalAuthentication

nonisolated struct PhoneCodeSafe: Sendable {
    enum Failure: LocalizedError {
        case unavailable, broken

        var errorDescription: String? {
            switch self {
            case .unavailable: "This Mac has no Secure Enclave to keep it with."
            case .broken: "The saved PIN can't be read anymore. Enter it again."
            }
        }
    }

    private static let purpose = "Domo phone code"

    static let shared = PhoneCodeSafe(folder: URL.applicationSupportDirectory.appendingPathComponent("Domo/Unlock", isDirectory: true))
    static var isAvailable: Bool { MacSeal.isAvailable }

    let folder: URL

    private func file(_ deviceId: String) -> URL {
        folder.appendingPathComponent(deviceId.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } + ".json")
    }

    func hasCode(for deviceId: String) -> Bool { FileManager.default.fileExists(atPath: file(deviceId).path) }

    func forget(_ deviceId: String) { try? FileManager.default.removeItem(at: file(deviceId)) }

    /// Takes no Touch ID: only reading it does.
    func save(_ code: String, for deviceId: String) throws {
        guard Self.isAvailable else { throw Failure.unavailable }
        let sealed = try MacSeal.seal(Data(code.utf8), for: Self.purpose, about: deviceId, guardedBy: .itsOwner)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try sealed.write(to: file(deviceId), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(deviceId).path)
    }

    /// Blocks while macOS asks for Touch ID. Throws an `LAError` or a CryptoKit
    /// error if nobody is allowed in.
    func code(for deviceId: String, with context: LAContext) throws -> String {
        guard let data = try? Data(contentsOf: file(deviceId)) else { throw Failure.broken }
        do {
            guard let code = String(data: try MacSeal.open(data, for: Self.purpose, about: deviceId, with: context), encoding: .utf8) else { throw Failure.broken }
            return code
        } catch is MacSeal.Failure {
            throw Failure.broken
        }
    }
}
