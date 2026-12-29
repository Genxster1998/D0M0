//
//  VaultTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

@MainActor
struct VaultTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-vault-\(UUID().uuidString)", isDirectory: true)

    /// As build 35 left them.
    private func makeOpenOnes() throws -> URL {
        let device = folder.appendingPathComponent("phone1", isDirectory: true)
        try FileManager.default.createDirectory(at: device, withIntermediateDirectories: true)
        try JSONEncoder().encode(["1a:b": Int64(5), "2": Int64(6), "missing": Int64(7)]).write(to: device.appendingPathComponent("index.json"))
        for (name, person) in [("1a_3ab", "Ada Example"), ("2", "Bob Example")] {
            try Data("BEGIN:VCARD\nVERSION:3.0\nFN:\(person)\nTEL:+4915550001\(name.count)\nEND:VCARD".utf8).write(to: device.appendingPathComponent(name + ".vcf"))
        }
        return device
    }

    private func files(_ device: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: device.path).sorted() }

    @Test func opensOnlyWithItsKeyAndPlace() throws {
        let vault = Vault { Data(repeating: 1, count: 32) }
        let sealed = try #require(vault.seal(Data("Ada".utf8), about: "phone1"))
        #expect(vault.open(sealed, about: "phone1") == Data("Ada".utf8))
        #expect(vault.open(sealed, about: "phone2") == nil)
        #expect(Vault { Data(repeating: 2, count: 32) }.open(sealed, about: "phone1") == nil)
        #expect(Vault { nil }.seal(Data(), about: "") == nil && Vault { Data(count: 5) }.seal(Data(), about: "") == nil)
    }

    @Test func sealsContactsThatLayOpen() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = try makeOpenOnes(), vault = Vault { Data(repeating: 1, count: 32) }
        let first = ContactsPlugin(vault: vault, root: folder)
        first.waitForFiles()
        #expect(try files(device) == ["contacts.sealed"])
        let sealed = try Data(contentsOf: device.appendingPathComponent("contacts.sealed"))
        #expect(sealed.range(of: Data("Example".utf8)) == nil)

        // The next start reads them, and with another key there are none.
        #expect(ContactsPlugin(vault: vault, root: folder).namesOnDisk(of: "phone1") == ["Ada Example", "Bob Example"])
        #expect(ContactsPlugin(vault: Vault { Data(repeating: 2, count: 32) }, root: folder).namesOnDisk(of: "phone1") == [])
    }

    /// Nothing gets lost, and nothing new is written.
    @Test func leavesThemWithoutAKey() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let device = try makeOpenOnes()
        ContactsPlugin(vault: Vault { nil }, root: folder).waitForFiles()
        #expect(try files(device) == ["1a_3ab.vcf", "2.vcf", "index.json"])
    }

    @Test func asksForTheSameSigner() {
        let own = #"identifier "com.genx.domo" and certificate leaf = H"0123""#
        #expect(SignedAlike.requirement(for: "com.genx.domo.Key", from: own) == #"identifier "com.genx.domo.Key" and certificate leaf = H"0123""#)
        // Anybody can sign like that.
        #expect(SignedAlike.requirement(for: "a", from: #"cdhash H"0123""#) == nil)
        #expect(SignedAlike.requirement(for: "a", from: #"identifier "com.genx.domo""#) == nil)
    }
}
