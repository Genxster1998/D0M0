//
//  BluetoothCode.swift
//  Domo
//
//  What both sides work out from the key that they share for Bluetooth. The
//  phone sends out a number that changes every hour, so nobody can follow it
//  around, and lets in only who knows the key. The connection inside is the
//  usual one, with the usual certificates.
//

import CryptoKit
import Foundation

nonisolated struct BluetoothCode: Equatable, Sendable {
    let key: Data

    static let keyLength = 32
    static let nonceLength = 16

    init(key: Data) { self.key = key }

    static func new() -> BluetoothCode { BluetoothCode(key: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }

    private func code(_ text: String, _ more: Data = Data()) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8) + more, using: SymmetricKey(data: key)))
    }

    static func hour(_ date: Date = Date()) -> Int { Int((date.timeIntervalSince1970 / 3600).rounded(.down)) }

    /// What the phone sends out in that hour.
    func beacon(hour: Int) -> UUID {
        let bytes = [UInt8](code("Domo Bluetooth beacon 1\n\(hour)"))
        return NSUUID(uuidBytes: bytes) as UUID
    }

    /// A phone that sleeps may be late with the next one, and clocks differ.
    func beacons(_ date: Date = Date()) -> [UUID] {
        let now = Self.hour(date)
        return (now - 3...now + 1).map(beacon)
    }

    /// The answer to the number that the phone sends to whoever comes in.
    func proof(for nonce: Data) -> Data { Data([1]) + code("Domo Bluetooth door 1\n", nonce) }
}
