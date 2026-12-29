//
//  MirrorDemo.swift
//  Domo
//
//  A pretend phone with a few apps, for screenshots and design work.
//

#if DEBUG
import AppKit
import SwiftUI

enum MirrorDemo {
    /// Makes the sample phone one that adb reaches.
    @discardableResult
    static func show(for deviceId: String = "mock_phone", over kind: RouteKind = .local) -> PhoneLink {
        let link = PhoneLink(known: KnownPhone(id: "demo", name: "Pixel 9 Pro", model: "Pixel 9 Pro", deviceId: deviceId), center: .shared)
        var facts = PhoneFacts()
        (facts.serial, facts.name, facts.model, facts.android) = ("demo", "Pixel 9 Pro", "Pixel 9 Pro", 36)
        (facts.width, facts.height, facts.density) = (1080, 2400, 420)
        let encoders = PhoneEncoders(
            video: [.init(codec: "h264", name: "c2.google.avc.encoder"), .init(codec: "h264", name: "c2.android.avc.encoder", isSoftware: true),
                    .init(codec: "h265", name: "c2.google.hevc.encoder")],
            sound: [.init(codec: "opus", name: "c2.android.opus.encoder", isSoftware: true), .init(codec: "aac", name: "c2.android.aac.encoder", isSoftware: true)])
        link.showDemo(facts, routes: [PhoneRoute(serial: "demo", kind: kind)], latency: 0.011, encoders: encoders)
        PhoneLinkCenter.shared.showDemo([link])
        link.quick.showDemo([.flashlight: false, .dnd: false, .wifi: true, .data: true, .bluetooth: true, .rotate: false, .dark: true, .saver: false, .location: true, .airplane: false, .nfc: true])
        MirrorCenter.shared.catalog(for: link).showDemo(apps, icons: icons, recents: ["maps", "music", "mail", "notes", "gallery"].map(packageName))
        let profile = "vnd.android.cursor.item/vnd.com.example.chat.profile"
        MirrorCenter.shared.directory(for: link).showDemo(
            ["maya": .init(name: "Maya Fernandes", chats: [ChatEntry(type: profile, row: 41)]), "marcus": .init(name: "Marcus Lind", chats: [ChatEntry(type: profile, row: 42)])],
            handlers: [profile: [packageName("chat")]], textApp: packageName("messages"))
        return link
    }

    static func app(_ name: String) -> PhoneApp {
        PhoneApp(package: packageName(name), activity: "Main", name: name)
    }

    nonisolated private static func packageName(_ name: String) -> String { "com.example.\(name.lowercased())" }

    static let apps = samples.map { app($0.name) }

    /// A picture of someone, as far as there is one.
    static func face(_ letters: String, _ color: Color) -> Data? {
        let renderer = ImageRenderer(content: Text(letters)
            .font(.system(size: 25, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 60, height: 60)
            .background(color.gradient))
        renderer.scale = 2
        return renderer.nsImage?.tiffRepresentation
    }

    private static let icons: [String: NSImage] = Dictionary(uniqueKeysWithValues: samples.compactMap { sample in
        let renderer = ImageRenderer(content: Image(systemName: sample.symbol)
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(sample.color.gradient, in: .rect(cornerRadius: 8))
            .padding(3))
        renderer.scale = 2
        return renderer.nsImage.map { (packageName(sample.name), $0) }
    })

    private static let samples: [(name: String, symbol: String, color: Color)] = [
        ("Books", "book.fill", .orange), ("Browser", "globe", .blue), ("Calculator", "plus.forwardslash.minus", .gray),
        ("Calendar", "calendar", .red), ("Camera", "camera.fill", .brown),
        ("Chat", "bubble.left.and.bubble.right.fill", .green), ("Clock", "clock.fill", .indigo),
        ("Contacts", "person.crop.circle.fill", .teal), ("Files", "folder.fill", .cyan), ("Fitness", "figure.run", .green),
        ("Gallery", "photo.fill", .purple), ("Mail", "envelope.fill", .blue), ("Maps", "map.fill", .green),
        ("Messages", "message.fill", .mint), ("Music", "music.note", .pink), ("News", "newspaper.fill", .orange),
        ("Notes", "note.text", .yellow), ("Phone", "phone.fill", .green), ("Podcasts", "antenna.radiowaves.left.and.right", .purple),
        ("Recorder", "waveform", .red), ("Settings", "gearshape.fill", .gray), ("Store", "bag.fill", .teal),
        ("Videos", "play.rectangle.fill", .red), ("Wallet", "creditcard.fill", .indigo), ("Weather", "cloud.sun.fill", .cyan),
    ]
}
#endif
