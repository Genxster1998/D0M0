//
//  IntentTests.swift
//  DomoTests
//
//  What Domo offers to Shortcuts, as far as that works without the system
//  asking for it.
//

import AppIntents
import Foundation
import Testing
@testable import Domo

@MainActor
@Suite(.serialized)
struct IntentTests {
    /// With a sample phone that both adb and KDE Connect have, and no time to
    /// wait for another.
    private func withPhone(_ work: (DeviceViewModel) async throws -> Void) async throws {
        let model = DomoAppModel.shared, device = DeviceViewModel.mockConnectedPhone(), before = (model.connectedDevices, IntentPhone.patience)
        defer {
            (model.connectedDevices, IntentPhone.patience) = before
            PhoneLinkCenter.shared.showDemo([])
        }
        MirrorDemo.show()
        model.connectedDevices = [device]
        IntentPhone.patience = 0.2
        try await work(device)
    }

    /// The system reads what there is from a file that the build makes.
    @Test func theSystemFindsThem() throws {
        let folder = try #require(Bundle.main.resourceURL).appendingPathComponent("Metadata.appintents")
        let data = try Data(contentsOf: folder.appendingPathComponent("extract.actionsdata")), list = String(decoding: data, as: UTF8.self)
        for name in ["OpenPhoneScreenIntent", "OpenPhoneAppIntent", "ScanDocumentIntent", "TakePhotoIntent", "PhoneScreenshotIntent", "SendFilesIntent",
                     "SendClipboardIntent", "RingPhoneIntent", "PhoneBatteryIntent", "PhoneAppEntity"] {
            #expect(list.contains(name), "\(name) is missing")
        }
        // Spotlight has some of them without anybody setting them up. The
        // system takes no more than ten.
        let content = try JSONSerialization.jsonObject(with: data) as? [String: Any], ready = try #require(content?["autoShortcuts"] as? [[String: Any]])
        #expect(ready.count == DomoShortcuts.appShortcuts.count && (1...10).contains(ready.count))
        #expect(ready.allSatisfy { $0["systemImageName"] is String && ($0["phraseTemplates"] as? [Any])?.isEmpty == false })
    }

    @Test func choosesFromThePhonesApps() async throws {
        try await withPhone { _ in
            let query = PhoneAppQuery(), found = try await query.entities(matching: "map"), maps = try #require(found.first)
            #expect(found.count == 1 && maps.id == "com.example.maps" && maps.name == "Maps")
            #expect(maps.icon?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true && (maps.icon?.count ?? 0) < 16_000)
            // A shortcut keeps an app that is gone.
            let kept = try await query.entities(for: [maps.id, "com.example.gone_app"])
            #expect(kept.map(\.name) == ["Maps", "Gone App"] && kept[1].icon == nil)
            let all = try await query.suggestedEntities()
            #expect(all.count == MirrorDemo.apps.count && all.first?.name == "Maps" && Set(all.map(\.id)).count == all.count)
        }
    }

    @Test func asksThePhone() async throws {
        try await withPhone { device in
            var rings = 0, clipboards = 0, sent: [URL] = []
            device.onFindPhone = { rings += 1 }
            device.onSendClipboard = { clipboards += 1 }
            device.onSendFiles = { sent = $0 }
            _ = try await RingPhoneIntent().perform()
            _ = try await SendClipboardIntent().perform()
            #expect(rings == 1 && clipboards == 1)
            let level = try await PhoneBatteryIntent()(donate: false)
            #expect(level == device.batteryPercent)

            let intent = SendFilesIntent()
            intent.files = [IntentFile(data: Data("Hello".utf8), filename: "Hello.txt"), IntentFile(data: Data(), filename: "a/b")]
            _ = try await intent.perform()
            let first = try #require(sent.first), text = try String(contentsOf: first, encoding: .utf8)
            #expect(sent.map(\.lastPathComponent) == ["Hello.txt", "a-b"] && text == "Hello")
            for file in sent { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
    }

    @Test func saysWhatIsMissing() async throws {
        try await withPhone { _ in
            PhoneLinkCenter.shared.showDemo([])
            DomoAppModel.shared.connectedDevices = []
            await #expect(throws: IntentProblem.noPhone) { _ = try await IntentPhone.link() }
            await #expect(throws: IntentProblem.noDevice) { _ = try await IntentPhone.device() }
            let apps = try await PhoneAppQuery().suggestedEntities()
            #expect(apps.isEmpty)
        }
    }
}
