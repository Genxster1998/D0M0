//
//  DomoKey
//
//  Keeps the key that Domo encrypts its files with in the login keychain, and
//  gives it to Domo alone: macOS checks the signature of whoever asks.
//
//  It's a program of its own because macOS lets only the very build that made
//  an entry read it, unless Apple issued the certificate. Domo changes with
//  each version, and this doesn't. If it does change one day, there's a new key,
//  and Domo gets from the phone again what it can't read anymore.
//

import Foundation
import Security

final class Keeper: NSObject, NSXPCListenerDelegate, KeyKeeping {
    private static let purpose = "Domo key"
    private let domo: String
    private let entry: [CFString: Any]
    private let lock = NSLock()

    init?(_: Void = ()) {
        var code: SecCode?, file: SecStaticCode?, about: CFDictionary?
        guard let domo = SignedAlike.requirement(for: "com.genx.domo"),
              SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, [], &about) == errSecSuccess,
              let build = (about as? [CFString: Any])?[kSecCodeInfoUnique] as? Data else { return nil }
        self.domo = domo
        // Another build could neither read nor replace the entry of this one.
        entry = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Domo", kSecAttrAccount: "Key " + build.prefix(8).map { String(format: "%02x", $0) }.joined()]
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(domo)
        connection.exportedInterface = NSXPCInterface(with: KeyKeeping.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func key(_ reply: @escaping @Sendable (Data?) -> Void) {
        reply(lock.withLock { saved() })
    }

    /// Also sealed for this Mac: a copy of the keychain is worth nothing
    /// elsewhere, even together with its password.
    private func saved() -> Data? {
        var found: CFTypeRef?
        switch SecItemCopyMatching(entry.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) {
        case errSecSuccess:
            if let sealed = found as? Data, let key = try? MacSeal.open(sealed, for: Self.purpose, about: ""), key.count == 32 { return key }
            // It's from another Mac.
            guard SecItemDelete(entry as CFDictionary) == errSecSuccess else { return nil }
        case errSecItemNotFound: break
        case let problem:
            NSLog("DomoKey: the keychain said %d", problem)
            return nil
        }
        var key = Data(count: 32)
        guard key.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess,
              let sealed = try? MacSeal.seal(key, for: Self.purpose, about: "", guardedBy: .thisMac) else { return nil }
        let new: [CFString: Any] = [kSecValueData: sealed, kSecAttrLabel: "Domo", kSecAttrDescription: "Key for contacts"]
        let problem = SecItemAdd(entry.merging(new) { $1 } as CFDictionary, nil)
        if problem != errSecSuccess { NSLog("DomoKey: couldn't save the key: %d", problem) }
        return problem == errSecSuccess ? key : nil
    }
}

// Rather no key than a window that asks for a password.
SecKeychainSetUserInteractionAllowed(false)
guard let keeper = Keeper() else {
    NSLog("DomoKey: not signed with a certificate")
    exit(1)
}
let listener = NSXPCListener.service()
listener.delegate = keeper
listener.resume()
