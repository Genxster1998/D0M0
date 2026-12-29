//
//  InterfaceTests.swift
//  DomoTests
//
//  What the main window offers for a device, and how it lays things out.
//

import CoreGraphics
import Foundation
import Testing
import UserNotifications
@testable import Domo

@MainActor
struct InterfaceTests {
    private func choice(_ type: DeviceType, _ status: DeviceStatus, wants section: DeviceSection) -> SectionChoice {
        let model = DomoAppModel(isMock: true)
        model.section = section
        return SectionChoice(device: DeviceViewModel(id: "a", name: "A", deviceType: type, status: status), appModel: model)
    }

    @Test func sectionsFollowTheDevice() {
        #expect(choice(.phone, .connected, wants: .screen).sections == DeviceSection.allCases)
        #expect(!choice(.laptop, .connected, wants: .screen).sections.contains(.screen))
        #expect(choice(.phone, .connected, wants: .messages).current == .messages)
        // adb reaches phones that KDE Connect lost.
        #expect(choice(.phone, .offline, wants: .screen).current == .screen)
        #expect(choice(.phone, .offline, wants: .messages).current == .overview)
        #expect(choice(.laptop, .connected, wants: .screen).current == .overview)
        #expect(choice(.phone, .available, wants: .screen).current == .overview)
    }

    @Test func notificationsKnowTheirApp() {
        func package(_ id: String) -> String? {
            PhoneNotification(id: id, deviceId: "a", appName: "Notes", title: "", text: "", date: Date(), replyId: nil, isDismissable: true).package
        }
        #expect(package("0|com.example.notes|12|null|10123") == "com.example.notes")
        #expect(package("0|com.example.notes|12|a tag|with a bar|10123") == "com.example.notes")
        #expect(package("0|notes|12|null|10123") == nil)
        #expect(package("12") == nil)
    }

    @Test func notificationsBringTheirButtons() throws {
        let line = #"{"id": 1, "type": "kdeconnect.notification", "body": {"id": "0|com.example.mail|1|null|1", "actions": ["Archive", "Mark as read ", " ", "Archive", "Mute"]}}"#
        let packet = try JSONDecoder().decode(NetworkPacket.self, from: Data(line.utf8))
        // Just as they came, since the phone finds them by their titles.
        #expect(NotificationPlugin.actions(in: packet) == ["Archive", "Mark as read ", "Mute"])
        #expect(NotificationPlugin.actions(in: NetworkPacket(type: "kdeconnect.notification")).isEmpty)
    }

    @Test func bannersOfferWhatTheNotificationDoes() {
        func buttons(_ actions: [String], code: String? = nil, replyId: String? = nil, isDismissable: Bool = true) -> NotificationButtons {
            NotificationButtons(for: PhoneNotification(id: "n", deviceId: "a", appName: "Mail", title: "", text: "", date: Date(), replyId: replyId,
                                                       isDismissable: isDismissable, code: code, actions: actions))
        }
        let all = buttons(["Archive", "Mute"], code: "123456", replyId: "r").category
        #expect(all.actions.map(\.title) == ["Copy Code", "Reply", "Archive", "Mute", "Dismiss on Phone"])
        #expect(all.actions.map { NotificationButtons.title(pressed: $0.identifier, among: ["Archive", "Mute"]) } == [nil, nil, "Archive", "Mute", nil])
        #expect(NotificationButtons.title(pressed: "DOMO_PHONE_ACTION_2", among: ["Archive", "Mute"]) == nil)
        #expect(buttons([], isDismissable: false).isEmpty)
        // One name for each set of buttons.
        let names = [buttons(["Archive", "Mute"]), buttons(["Archive"]), buttons(["ArchiveMute"]), buttons(["Archive|4:Mute"]), buttons([]),
                     buttons([], isDismissable: false), buttons([], code: "1"), buttons([], replyId: "r")].map(\.name)
        #expect(Set(names).count == names.count)
        #expect(buttons(["Archive"]).name == buttons(["Archive"]).name)
    }

    @Test func rowsWrap() {
        let size = CGSize(width: 40, height: 20)
        let places = FlowRow.places(for: [size, size, CGSize(width: 30, height: 30), size], width: 100, spacing: 4)
        #expect(places.map(\.origin) == [CGPoint(x: 0, y: 0), CGPoint(x: 44, y: 0), CGPoint(x: 0, y: 24), CGPoint(x: 34, y: 24)])
        // Something wider than the row gets one of its own, and no more room
        // than there is.
        let wide = FlowRow.places(for: [CGSize(width: 200, height: 10), size], width: 100, spacing: 4, lineSpacing: 1)
        #expect(wide.map(\.minY) == [0, 11] && wide.map(\.width) == [100, 40])
        #expect(FlowRow.places(for: [], width: 100, spacing: 4).isEmpty)
    }
}
