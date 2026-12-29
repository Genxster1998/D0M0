//
//  KeyKeeping.swift
//  Domo and DomoKey
//
//  What Domo and the program that keeps its key know about each other.
//

import Foundation
import Security

@objc(DomoKeyKeeping)
nonisolated protocol KeyKeeping {
    /// Nothing if the keychain is locked.
    func key(_ reply: @escaping @Sendable (Data?) -> Void)
}

nonisolated enum SignedAlike {
    /// What macOS has to find true of a program: this name, and signed by
    /// whoever signed this one. Nil if nobody did.
    static func requirement(for identifier: String) -> String? {
        var code: SecCode?, file: SecStaticCode?, own: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopyDesignatedRequirement(file, [], &own) == errSecSuccess, let own,
              SecRequirementCopyString(own, [], &text) == errSecSuccess, let text = text as String? else { return nil }
        return requirement(for: identifier, from: text)
    }

    static func requirement(for identifier: String, from own: String) -> String? {
        guard own.contains("certificate "), !own.contains("cdhash"), let name = own.range(of: #"identifier "[^"]+""#, options: .regularExpression) else { return nil }
        return own.replacingCharacters(in: name, with: "identifier \"\(identifier)\"")
    }
}
