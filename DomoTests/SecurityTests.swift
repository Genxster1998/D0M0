//
//  SecurityTests.swift
//  DomoTests
//

import CryptoKit
import Foundation
import Security
import Testing
@testable import Domo

@MainActor
struct SecurityTests {
    /// The certificates and codes of KDE Connect's own test.
    @Test func showsTheSameCodeAsThePhone() throws {
        func certificate(_ text: String) throws -> SecCertificate {
            try #require(Data(base64Encoded: text).flatMap { SecCertificateCreateWithData(nil, $0 as CFData) })
        }
        let a = try certificate("MIIBkzCCATmgAwIBAgIBATAKBggqhkjOPQQDBDBTMS0wKwYDVQQDDCRlZTA2MWE3NV9lNDAzXzRlY2NfOTI2MV81ZmZlMjcyMmY2OTgxFDASBgNVBAsMC0tERSBDb25uZWN0MQwwCgYDVQQKDANLREUwHhcNMjMwOTE1MjIwMDAwWhcNMzQwOTE1MjIwMDAwWjBTMS0wKwYDVQQDDCRlZTA2MWE3NV9lNDAzXzRlY2NfOTI2MV81ZmZlMjcyMmY2OTgxFDASBgNVBAsMC0tERSBDb25uZWN0MQwwCgYDVQQKDANLREUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAASqOIKTm5j6x8DKgYSkItLmjCgIXP0gkOW6bmVvloDGsYnvqYLMFGe7YW8g8lT/qPBTEfDOM4UpQ8X6jidE+XrnMAoGCCqGSM49BAMEA0gAMEUCIEpk6VNpbt3tfbWDf0TmoJftRq3wAs3Dke7d5vMZlivyAiEA/ZXtSRqPjs/2RN9SynKhSUA9/z0PNq6LYoAaC6TdomM=")
        let b = try certificate("MIIBkzCCATmgAwIBAgIBATAKBggqhkjOPQQDBDBTMS0wKwYDVQQDDCQxNTdiYmMyOF82ZjJiXzRiMTZfYmQwMl8xMzM0NWMwMjU0M2MxFDASBgNVBAsMC0tERSBDb25uZWN0MQwwCgYDVQQKDANLREUwHhcNMjQwMTE3MjMwMDAwWhcNMzUwMTE3MjMwMDAwWjBTMS0wKwYDVQQDDCQxNTdiYmMyOF82ZjJiXzRiMTZfYmQwMl8xMzM0NWMwMjU0M2MxFDASBgNVBAsMC0tERSBDb25uZWN0MQwwCgYDVQQKDANLREUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQ5W53rrDJps9v/sszQf0eLtvoGiRbfsY+snO6IJJfi1pFeHDQj2nAE+aTyUYelrcx1eIuqxFHnJTFt/HqXwuAvMAoGCCqGSM49BAMEA0gAMEUCIBIk3zKPz/M0c82nvCGFDXGGmfdojHsx3G5DbYNNKqFVAiEAzhBGe960/4NDiaVcOplBaeg5xNJKs3Kq+22J6JOii4Y=")
        #expect(PairingCode.make(a, b, timestamp: 1_737_228_658) == "54DC916E")
        #expect(PairingCode.make(b, a, timestamp: 1_737_228_658) == "54DC916E")
        #expect(PairingCode.make(a, b, timestamp: 2_737_228_658) == "8C07153A")
        #expect(PairingCode.make(a, b, timestamp: nil) == "F3900DB5")
        #expect(PairingCode.publicKey(in: Data([0x30, 0x84, 0xff, 0xff, 0xff, 0xff])) == nil && PairingCode.publicKey(in: Data()) == nil)
    }

    @Test(.enabled(if: SecureEnclave.isAvailable)) func sealsForThisMac() throws {
        let sealed = try MacSeal.seal(Data("a made up secret".utf8), for: "test", about: "one", guardedBy: .thisMac)
        #expect(!String(decoding: sealed, as: UTF8.self).contains("secret"))
        #expect(try MacSeal.open(sealed, for: "test", about: "one") == Data("a made up secret".utf8))
        #expect(throws: MacSeal.Failure.self) { try MacSeal.open(sealed, for: "test", about: "two") }
    }

    /// The home folder is made for the tests, so this is a new identity.
    @Test(.enabled(if: SecureEnclave.isAvailable)) func leavesNoKeyLyingOpen() throws {
        let identity = DeviceIdentity.shared
        let folder = URL.applicationSupportDirectory.appendingPathComponent("Domo")
        let files = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
        #expect(files.contains("identity.sealed") && files.isDisjoint(with: ["key.pem", "identity.p12", "identity.pass"]))
        #expect(identity.certificatePEM.contains("BEGIN CERTIFICATE") && identity.deviceId.count == 32)
    }
}
