//
//  PairingCode.swift
//  Domo
//
//  The code that both sides show while they pair, the same as KDE Connect's.
//  It comes from both keys and the time of the request. Somebody in between
//  would have keys of their own, and the two codes would differ.
//

import CryptoKit
import Foundation
import Security

nonisolated enum PairingCode {
    /// Devices from before protocol 8 leave out the time.
    static func make(_ one: SecCertificate, _ other: SecCertificate, timestamp: Int64?) -> String? {
        guard let a = publicKey(in: SecCertificateCopyData(one) as Data), let b = publicKey(in: SecCertificateCopyData(other) as Data) else { return nil }
        let keys = a.lexicographicallyPrecedes(b) ? b + a : a + b
        let digest = SHA256.hash(data: keys + Data((timestamp.map(String.init) ?? "").utf8))
        return digest.prefix(4).map { String(format: "%02X", $0) }.joined()
    }

    /// The key with its kind, as it stands in a certificate. Security only
    /// gives the bare key.
    static func publicKey(in certificate: Data) -> Data? {
        var outer = DER(certificate[...])
        guard let whole = outer.next(), whole.tag == 0x30 else { return nil }
        var inner = DER(whole.content)
        guard let signed = inner.next(), signed.tag == 0x30 else { return nil }
        var fields = DER(signed.content)
        guard var field = fields.next() else { return nil }
        // The version may be left out.
        if field.tag == 0xa0 {
            guard let serial = fields.next() else { return nil }
            field = serial
        }
        guard field.tag == 0x02 else { return nil }
        // Algorithm, issuer, dates and subject come before it.
        for _ in 0..<4 { guard fields.next()?.tag == 0x30 else { return nil } }
        guard let key = fields.next(), key.tag == 0x30 else { return nil }
        return Data(key.whole)
    }

    private struct DER {
        private var rest: Data.SubSequence

        init(_ data: Data.SubSequence) { rest = data }

        mutating func next() -> (tag: UInt8, content: Data.SubSequence, whole: Data.SubSequence)? {
            let start = rest.startIndex
            guard rest.count >= 2 else { return nil }
            let tag = rest[start]
            var length = Int(rest[start + 1]), at = start + 2
            if length >= 0x80 {
                let count = length - 0x80
                guard (1...4).contains(count), rest.endIndex - at >= count else { return nil }
                length = rest[at..<at + count].reduce(0) { $0 << 8 | Int($1) }
                at += count
            }
            guard rest.endIndex - at >= length else { return nil }
            defer { rest = rest[(at + length)...] }
            return (tag, rest[at..<at + length], rest[start..<at + length])
        }
    }
}
