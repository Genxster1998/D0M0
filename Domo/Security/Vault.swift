//
//  Vault.swift
//  Domo
//
//  Encrypts files that nobody but Domo should read. The key is in the login
//  keychain, where only DomoKey gets at it, and that gives it to nobody else.
//  Where there's no key, there's no file either: never an open one instead.
//

import CryptoKit
import Foundation
import os

nonisolated final class Vault: Sendable {
    static let shared = Vault(fetch: Vault.fromKeeper)

    private let fetch: @Sendable () -> Data?
    private let known = OSAllocatedUnfairLock<SymmetricKey?>(initialState: nil)

    init(fetch: @escaping @Sendable () -> Data?) { self.fetch = fetch }

    /// Waits for the other program the first time, so not for the main thread.
    private var key: SymmetricKey? {
        known.withLock { known in
            if known == nil, let data = fetch(), data.count == 32 { known = SymmetricKey(data: data) }
            return known
        }
    }

    var isAvailable: Bool { key != nil }

    /// `about` has to be the same for opening it, so files can't be swapped.
    func seal(_ data: Data, about: String) -> Data? {
        key.flatMap { try? ChaChaPoly.seal(data, using: $0, authenticating: Data(about.utf8)).combined }
    }

    func open(_ data: Data, about: String) -> Data? {
        guard let key, let box = try? ChaChaPoly.SealedBox(combined: data) else { return nil }
        return try? ChaChaPoly.open(box, using: key, authenticating: Data(about.utf8))
    }

    private static func fromKeeper() -> Data? {
        let name = "com.genx.domo.Key"
        guard let keeper = SignedAlike.requirement(for: name) else {
            DomoLog("[Vault] Domo isn't signed with a certificate, so there's no key")
            return nil
        }
        let connection = NSXPCConnection(serviceName: name)
        connection.setCodeSigningRequirement(keeper)
        connection.remoteObjectInterface = NSXPCInterface(with: KeyKeeping.self)
        connection.resume()
        defer { connection.invalidate() }

        let answer = OSAllocatedUnfairLock<Data?>(initialState: nil), done = DispatchSemaphore(value: 0)
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            DomoLog("[Vault] No answer about the key: \(error.localizedDescription)")
            done.signal()
        } as? KeyKeeping
        proxy?.key { data in
            answer.withLock { $0 = data }
            done.signal()
        }
        guard proxy != nil, done.wait(timeout: .now() + 5) == .success, let data = answer.withLock({ $0 }) else {
            DomoLog("[Vault] There's no key now")
            return nil
        }
        return data
    }
}
