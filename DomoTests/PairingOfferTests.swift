//
//  PairingOfferTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

struct PairingOfferTests {
    private let phone = String(repeating: "ab", count: 32), mac = String(repeating: "0123456789abcdef", count: 4)
    private let now = Date(timeIntervalSince1970: 1_737_228_658)

    /// Domo for Android has the same test, in PairingOfferTest.kt.
    @Test func agreesWithThePhone() {
        let secret = Data(0..<16)
        let proof = "699be2bd9cbc9abad432693b60f317604e5648b5f8e70bb85371ab9e55c38227"
        #expect(PairingOffer.proof(secret: secret, phone: phone, mac: mac, timestamp: 1_737_228_658) == proof)
        // Certificates' fingerprints also come with colons and capital letters.
        let colons = stride(from: 0, to: 64, by: 2).map { String(phone.dropFirst($0).prefix(2)).uppercased() }.joined(separator: ":")
        #expect(PairingOffer.isProof(proof, secret: secret, phone: colons, mac: mac, timestamp: 1_737_228_658))
        #expect(!PairingOffer.isProof(proof, secret: secret, phone: phone, mac: mac, timestamp: 1_737_228_659))
        #expect(!PairingOffer.isProof(proof, secret: secret, phone: mac, mac: mac, timestamp: 1_737_228_658))
        #expect(!PairingOffer.isProof("", secret: secret, phone: phone, mac: mac, timestamp: 1_737_228_658))

        let offer = PairingOffer(deviceId: "0f", fingerprint: mac, addresses: ["192.168.1.5", "100.64.0.7"], port: 1716, secret: secret, until: now)
        #expect(offer.text == "domo:pair?v=1&id=0f&k=ASNFZ4mrze8BI0VniavN7wEjRWeJq83vASNFZ4mrze8&s=AAECAwQFBgcICQoLDA0ODw&p=1716&a=192.168.1.5,100.64.0.7")
    }

    @Test func worksOnceAndNotForLong() {
        let offers = PairingOffers()
        func make(at date: Date) -> PairingOffer { offers.make(deviceId: "0f", fingerprint: mac, addresses: [], port: 1716, now: date) }
        func use(_ offer: PairingOffer, at date: Date) -> Bool {
            let proof = PairingOffer.proof(secret: offer.secret, phone: phone, mac: mac, timestamp: 5)
            return offers.accept(proof, phone: phone, timestamp: 5, now: date)
        }
        let first = make(at: now)
        #expect(!offers.accept(PairingOffer.proof(secret: Data(count: 16), phone: phone, mac: mac, timestamp: 5), phone: phone, timestamp: 5, now: now))
        #expect(offers.isOpen(first, at: now) && !offers.isOpen(first, at: now.addingTimeInterval(120)))
        #expect(!use(first, at: now.addingTimeInterval(121)))
        // The one before still counts right after a new one is shown.
        let second = make(at: now.addingTimeInterval(110))
        #expect(first.secret != second.secret)
        #expect(use(first, at: now.addingTimeInterval(115)))
        #expect(!use(first, at: now.addingTimeInterval(116)) && !use(second, at: now.addingTimeInterval(116)))
        let third = make(at: now)
        offers.withdraw()
        #expect(!use(third, at: now))
    }

    @Test func tellsOnlyAddressesThatAPhoneReaches() {
        #expect(PairingOffer.reachable(["100.100.1.2", "10.0.0.3", "192.168.1.5", "169.254.3.4", "8.8.8.8", "172.32.0.1", "172.20.0.1", "text"])
            == ["192.168.1.5", "10.0.0.3", "172.20.0.1", "100.100.1.2"])
        let many = Set((1...9).map { "192.168.\($0).1" } + ["100.100.1.2"])
        #expect(PairingOffer.reachable(many).count == PairingOffer.mostAddresses && PairingOffer.reachable(many).last == "100.100.1.2")
    }
}
