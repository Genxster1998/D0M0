//
//  PairingOffer.swift
//  Domo
//
//  What the QR code says that Domo for Android scans to pair: where this Mac
//  is, the fingerprint of its key, and a secret. The phone checks the key, and
//  proves that it saw the code by means of the secret, which stays off the
//  network. So neither side has to compare anything.
//

import CryptoKit
import Foundation

nonisolated struct PairingOffer: Equatable, Sendable {
    /// How long a code can be used.
    static let lifetime: TimeInterval = 120
    /// The field of a pairing request that carries the proof.
    static let proofField = "domoProof"
    static let mostAddresses = 6

    let deviceId: String
    /// Of this Mac's certificate, as hexadecimal digits, with or without colons.
    let fingerprint: String
    let addresses: [String]
    let port: Int
    let secret: Data
    let until: Date

    var text: String {
        "domo:pair?v=1&id=\(deviceId)&k=\(Self.short(Self.bytes(fingerprint)))&s=\(Self.short(secret))&p=\(port)&a=\(addresses.joined(separator: ","))"
    }

    /// Binds the secret to both keys and to the time of the request, so that a
    /// proof is of no use to anybody else.
    static func proof(secret: Data, phone: String, mac: String, timestamp: Int64) -> String {
        HMAC<SHA256>.authenticationCode(for: message(phone: phone, mac: mac, timestamp: timestamp), using: SymmetricKey(data: secret))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func isProof(_ proof: String, secret: Data, phone: String, mac: String, timestamp: Int64) -> Bool {
        let given = bytes(proof)
        guard given.count == SHA256.byteCount else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(given, authenticating: message(phone: phone, mac: mac, timestamp: timestamp), using: SymmetricKey(data: secret))
    }

    /// Those that a phone may reach, the network's before a VPN's.
    static func reachable(_ all: Set<String>) -> [String] {
        func rank(_ address: String) -> Int? {
            let parts = address.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4 else { return nil }
            switch (parts[0], parts[1]) {
            case (192, 168): return 0
            case (10, _), (172, 16...31): return 1
            case (100, 64...127): return 2
            default: return nil
            }
        }
        let ranked = all.compactMap { address in rank(address).map { (rank: $0, address: address) } }
        let sorted = ranked.sorted { ($0.rank, $0.address) < ($1.rank, $1.address) }.map(\.address)
        guard sorted.count > mostAddresses, let last = sorted.last else { return sorted }
        // Tailscale's works from anywhere, so it's never the one left out.
        return sorted.prefix(mostAddresses - 1) + [last]
    }

    private static func message(phone: String, mac: String, timestamp: Int64) -> Data {
        Data("Domo pairing 1\n\(digits(phone))\n\(digits(mac))\n\(timestamp)".utf8)
    }

    private static func digits(_ text: String) -> String { text.lowercased().filter(\.isHexDigit) }

    private static func bytes(_ text: String) -> Data {
        let digits = digits(text).compactMap(\.hexDigitValue)
        guard digits.count.isMultiple(of: 2) else { return Data() }
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }

    /// Base64 with characters that are safe in an address.
    private static func short(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// The codes that are or were just shown. None outlives the window that shows them.
nonisolated final class PairingOffers: @unchecked Sendable {
    static let shared = PairingOffers()

    private let lock = NSLock()
    private var open: [PairingOffer] = []

    func make(now: Date = Date()) -> PairingOffer {
        let identity = DeviceIdentity.shared
        return make(deviceId: identity.deviceId, fingerprint: identity.certificateFingerprint,
                    addresses: PairingOffer.reachable(SocketTLS.ownAddresses()), port: identity.advertisedTCPPort, now: now)
    }

    func make(deviceId: String, fingerprint: String, addresses: [String], port: Int, now: Date) -> PairingOffer {
        let secret = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let offer = PairingOffer(deviceId: deviceId, fingerprint: fingerprint, addresses: addresses, port: port, secret: secret,
                                 until: now.addingTimeInterval(PairingOffer.lifetime))
        lock.withLock {
            open.removeAll { $0.until <= now }
            open.append(offer)
        }
        return offer
    }

    /// Whether it can still be used at that time.
    func isOpen(_ offer: PairingOffer, at time: Date) -> Bool {
        lock.withLock { open.contains(offer) } && offer.until > time
    }

    func withdraw() { lock.withLock { open.removeAll() } }

    /// Whether the phone with this certificate saw one of them. That works once.
    func accept(_ proof: String, phone: String, timestamp: Int64, now: Date = Date()) -> Bool {
        lock.withLock {
            guard open.contains(where: { offer in
                offer.until > now && PairingOffer.isProof(proof, secret: offer.secret, phone: phone, mac: offer.fingerprint, timestamp: timestamp)
            }) else { return false }
            open.removeAll()
            return true
        }
    }
}
