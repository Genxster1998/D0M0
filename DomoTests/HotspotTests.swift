//
//  HotspotTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

struct HotspotTests {
    @Test func accessIsSealed() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("domo-hotspots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = Vault { Data(repeating: 1, count: 32) }
        let access = HotspotAccess(name: "A phone", password: "secret words", calls: (0..<4).map { _ in UUID() }, listens: true)
        let sealed = try #require(vault.seal(try JSONEncoder().encode(["phone": access]), about: "hotspots"))
        try sealed.write(to: file)
        #expect(sealed.range(of: Data("secret".utf8)) == nil)
        #expect(HotspotPlugin.read(file, with: vault) == ["phone": access])
        #expect(HotspotPlugin.read(file, with: Vault { Data(repeating: 2, count: 32) }).isEmpty)
    }

    /// A phone doesn't send what this Mac didn't announce.
    @MainActor @Test func phonesKnowWhatEachPluginTakes() {
        for plugin in DomoService.shared.plugins {
            for type in plugin.supportedPacketTypes { #expect(DeviceInfo.defaultIncomingCapabilities.contains(type), "\(type)") }
        }
        #expect(DeviceInfo.defaultOutgoingCapabilities.contains(HotspotPlugin.requestType))
    }

    @Test func asksAgainOnceSomethingIsMissing() {
        var access = HotspotAccess(name: "A phone", password: "", calls: (0..<4).map { _ in UUID() }, listens: true)
        #expect(!access.isOld)
        access.calls.removeLast()
        #expect(access.isOld)
        access.calls.append(UUID())
        access.asked = Date().addingTimeInterval(-24 * 3600)
        #expect(access.isOld)
    }

    @Test func theMascotComesToRest() {
        #expect(MascotPose.at(0, .hello, gaze: nil).lift > 1 && MascotPose.at(0, .hello, gaze: nil).openness == 0)
        let later = MascotPose.at(6, .hello, gaze: nil)
        #expect(later.lift == 0 && abs(later.tall - 1) < 0.02 && abs(later.leftAntenna) < 0.5 && later.sign > 0.99)
        // Nothing jumps from one picture to the next.
        for mood in [MascotPose.Mood.hello, .searching, .glad] {
            for step in 40..<1200 {
                let (a, b) = (MascotPose.at(Double(step) / 40, mood, gaze: nil), MascotPose.at(Double(step + 1) / 40, mood, gaze: nil))
                #expect(abs(a.lift - b.lift) < 0.08 && abs(a.tall - b.tall) < 0.08 && abs(a.rightAntenna - b.rightAntenna) < 16, "\(mood) at \(step)")
            }
        }
    }
}
