//
//  MacSeal.swift
//  Domo
//
//  Encrypts something small so that only this Mac can read it: for a key that
//  its Secure Enclave made and never gives away. A copy of the file is worth
//  nothing on another computer or in a backup. Programs of the same user could
//  still have this Mac open it, unless it asks for Touch ID.
//

import CryptoKit
import Foundation
import LocalAuthentication

nonisolated enum MacSeal {
    enum Failure: Error { case unavailable, broken }

    enum Guard {
        /// Opens by itself once somebody has logged in.
        case thisMac
        /// Opens after Touch ID or the Mac's password.
        case itsOwner
    }

    private struct Sealed: Codable {
        let key, sender, box: Data
    }

    static var isAvailable: Bool { SecureEnclave.isAvailable }

    static func seal(_ data: Data, for purpose: String, about: String, guardedBy: Guard) throws -> Data {
        guard isAvailable else { throw Failure.unavailable }
        let (when, flags): (CFString, SecAccessControlCreateFlags) = switch guardedBy {
        case .thisMac: (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, [.privateKeyUsage])
        case .itsOwner: (kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence])
        }
        var problem: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, when, flags, &problem) else {
            throw problem?.takeRetainedValue() ?? Failure.unavailable
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let sender = P256.KeyAgreement.PrivateKey()
        let secret = try sender.sharedSecretFromKeyAgreement(with: key.publicKey)
        let box = try ChaChaPoly.seal(data, using: symmetric(secret, purpose, about)).combined
        return try JSONEncoder().encode(Sealed(key: key.dataRepresentation, sender: sender.publicKey.rawRepresentation, box: box))
    }

    /// Blocks while macOS asks, if it does.
    static func open(_ data: Data, for purpose: String, about: String, with context: LAContext? = nil) throws -> Data {
        guard let sealed = try? JSONDecoder().decode(Sealed.self, from: data),
              let sender = try? P256.KeyAgreement.PublicKey(rawRepresentation: sealed.sender),
              let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: sealed.key, authenticationContext: context) else {
            throw Failure.broken
        }
        let secret = try key.sharedSecretFromKeyAgreement(with: sender)
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed.box),
              let opened = try? ChaChaPoly.open(box, using: symmetric(secret, purpose, about)) else { throw Failure.broken }
        return opened
    }

    private static func symmetric(_ secret: SharedSecret, _ purpose: String, _ about: String) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(purpose.utf8), sharedInfo: Data(about.utf8), outputByteCount: 32)
    }
}
