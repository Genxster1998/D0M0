import AppKit
import SwiftUI
import Testing
@testable import Domo

@MainActor
struct NotificationTextTests {
    private func note(_ title: String, _ text: String) -> PhoneNotification {
        PhoneNotification(id: "0|com.example.store|2000|null|10174", deviceId: "mock_phone", appName: "Store", title: title, text: text,
                          date: Date(timeIntervalSinceNow: -120), replyId: nil, isDismissable: true)
    }

    private func draw(_ notes: [PhoneNotification], showsAll: Bool) throws -> CGImage {
        let device = DeviceViewModel.mockConnectedPhone()
        let list = VStack(spacing: 0) {
            ForEach(notes) { NotificationLine(notification: $0, device: device, showsAll: showsAll) { _ in } }
        }
        let renderer = ImageRenderer(content: list.frame(width: 320).background(Color(white: 0.16)).environment(\.colorScheme, .dark))
        renderer.scale = 2
        return try #require(renderer.cgImage)
    }

    /// An app that lists things only does so in the opened up notification.
    @Test func listsShowAllTheirLines() throws {
        let updates = note("New versions available", "Example Browser v2.1\nExample Terminal 0.119\nExample Notes 4.0")
        let short = try draw([updates], showsAll: false), whole = try draw([updates], showsAll: true)
        #expect(short.height == Int(PanelMetrics.rowHeight) * 2)
        #expect(whole.height > short.height + 30)
        // Those with little to say stay as they are.
        #expect(try draw([note("Alex", "See you at four")], showsAll: true).height == short.height)

        guard let folder = ProcessInfo.processInfo.environment["DOMO_PICTURES"] else { return }
        let several = [updates, note("Alex", "See you at four"),
                       note("Your order has shipped", "It arrives on Thursday between nine and twelve. Somebody has to be at home, as the driver needs a signature for it.")]
        for index in several.indices {
            let picture = try draw([several[index]], showsAll: true)
            try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("notification-\(index).png"))
        }
    }

    /// Without a phone in reach there's no window to be had.
    @Test func opensNothingForUnknownPhones() {
        #expect(!MirrorCenter.shared.open(package: "com.example.store", of: "nobody"))
        #expect(!MirrorCenter.shared.open(package: nil, of: "nobody"))
    }
}
