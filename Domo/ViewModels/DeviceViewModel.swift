//
//  DeviceViewModel.swift
//  Domo
//
//  Observable view state for one device. Instances are cached by device ID in
//  DomoAppModel and updated in place, so view state survives model refreshes.
//

import SwiftUI
import AppKit
import Observation

public enum DeviceStatus: String, CaseIterable, Sendable {
    case connected = "Connected"
    case available = "Nearby"
    case offline = "Offline"
}

@Observable
@MainActor
public final class DeviceViewModel: Identifiable, Hashable {
    public let id: String
    public var name: String
    public var deviceType: DeviceType
    public var status: DeviceStatus
    public var lastSeen: Date?

    public var batteryPercent: Int?
    public var isCharging: Bool
    public var networkType: String?
    public var cellularSignalStrength: Int?
    /// The phone's SIMs, when it has reported them.
    public var sims: [PhoneSIM] = []

    public var volume: Float
    public var isMuted: Bool
    public var nowPlayingTitle: String?
    public var nowPlayingArtist: String?
    public var nowPlayingAlbum: String?
    public var nowPlayingIsPlaying: Bool
    /// Nil when the player doesn't have it.
    var shuffles: Bool?
    var repeats: NowPlaying.Repeat?
    /// The app that plays, and all that could.
    var player: String?
    var players: [String] = []
    /// Decoded once when the bytes change, never in a view body.
    public private(set) var albumArt: NSImage?
    @ObservationIgnored private var albumArtData: Data?

    public var transfers: [TransferItem]
    public var smsThreads: [SMSConversation] {
        didSet { threadsByNumber = nil }
    }
    /// What's above the oldest message of each conversation, by thread.
    var chatStarts: [Int64: ChatStart] = [:]
    /// Where the conversations with just one number are, by its key.
    @ObservationIgnored private var threadsByNumber: [String: Int]?
    /// The phone's contacts, for names and photos instead of numbers.
    var contacts = ContactBook()
    public var commands: [RemoteCommand]
    public var notifications: [PhoneNotification]

    /// True between asking a nearby device to pair and it answering.
    public var isAwaitingPairing = false
    /// The device shows the same one meanwhile, unless somebody is in between.
    var pairingCode: String?
    /// Whether the device accepts lock requests. KDE Connect for Android has no
    /// lock feature, so this is only true for desktops running KDE Connect.
    public var canLock = false
    /// The app on it that this Mac talks to.
    var phoneApp = "Domo"
    /// As far as it tells.
    var isLocked: Bool?
    var isAwake: Bool?
    /// Whether it sends text messages for this Mac.
    public var canText = false
    /// A text message to go to in the Messages section.
    var wantedMessage: FoundMessage?
    /// Somebody to write to there.
    var wantedRecipient: MessageRecipient?
    /// Whether there's anything to set the volume of: on Android, a media app
    /// with an active session.
    public var canSetVolume = false
    /// Connected through Tailscale rather than the local network.
    public var isViaTailscale = false
    /// Connected through adb over a USB cable, without any network.
    public var isViaCable = false
    public var isViaBluetooth = false

    // Action handlers injected by DomoAppModel or mocked
    public var onPing: (() -> Void)?
    public var onSendClipboard: (() -> Void)?
    public var onSendFiles: (([URL]) -> Void)?
    public var onFindPhone: (() -> Void)?
    public var onLockDevice: (() -> Void)?
    public var onPair: (() -> Void)?
    public var onUnpair: (() -> Void)?
    public var onExecuteCommand: ((String) -> Void)?
    public var onSaveCommand: ((RemoteCommand) -> Void)?
    public var onDeleteCommand: ((String) -> Void)?
    public var onSendSMS: (([String], String, Int64?, Int64?) -> Void)?
    public var onRefreshMessages: (() -> Void)?
    public var onRefreshContacts: (() -> Void)?
    public var onOpenThread: ((Int64) -> Void)?
    /// With true when it's about finding a certain message.
    var onLoadEarlierMessages: ((Int64, Bool) -> Void)?
    public var onSetVolume: ((Float) -> Void)?
    public var onMediaAction: ((String) -> Void)?
    var onShuffle: ((Bool) -> Void)?
    var onRepeat: ((NowPlaying.Repeat) -> Void)?
    var onPickPlayer: ((String) -> Void)?
    public var onReplyToNotification: ((PhoneNotification, String) -> Void)?
    public var onDismissNotification: ((PhoneNotification) -> Void)?
    public var onNotificationAction: ((PhoneNotification, String) -> Void)?
    public var onOpenURL: ((URL) -> Void)?

    public init(
        id: String,
        name: String,
        deviceType: DeviceType = .phone,
        status: DeviceStatus = .connected,
        lastSeen: Date? = nil,
        batteryPercent: Int? = nil,
        isCharging: Bool = false,
        networkType: String? = nil,
        cellularSignalStrength: Int? = nil,
        volume: Float = 0.5,
        isMuted: Bool = false,
        nowPlayingTitle: String? = nil,
        nowPlayingArtist: String? = nil,
        nowPlayingAlbum: String? = nil,
        nowPlayingIsPlaying: Bool = false,
        transfers: [TransferItem] = [],
        smsThreads: [SMSConversation] = [],
        commands: [RemoteCommand] = [],
        notifications: [PhoneNotification] = []
    ) {
        self.id = id
        self.name = name
        self.deviceType = deviceType
        self.status = status
        self.lastSeen = lastSeen
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.networkType = networkType
        self.cellularSignalStrength = cellularSignalStrength
        self.volume = volume
        self.isMuted = isMuted
        self.nowPlayingTitle = nowPlayingTitle
        self.nowPlayingArtist = nowPlayingArtist
        self.nowPlayingAlbum = nowPlayingAlbum
        self.nowPlayingIsPlaying = nowPlayingIsPlaying
        self.transfers = transfers
        self.smsThreads = smsThreads
        self.commands = commands
        self.notifications = notifications
    }

    public nonisolated static func == (lhs: DeviceViewModel, rhs: DeviceViewModel) -> Bool {
        lhs.id == rhs.id
    }

    public nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    public var isConnected: Bool { status == .connected }

    /// Whether adb could show its screen, going by what kind of device it is.
    var canBeMirrored: Bool { deviceType == .phone || deviceType == .tablet }

    func setAlbumArt(_ data: Data?) {
        guard data != albumArtData else { return }
        albumArtData = data
        albumArt = data.flatMap(NSImage.init(data:))
    }

    public var hasNowPlaying: Bool {
        !(nowPlayingTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var activeTransferCount: Int {
        transfers.filter { $0.status == .transferring }.count
    }

    /// One-line status used under the device name in lists.
    public var statusLine: String {
        switch status {
        case .connected:
            var parts = ["Connected"]
            if let batteryPercent { parts.append("\(batteryPercent)%") }
            return parts.joined(separator: " · ")
        case .available:
            return isAwaitingPairing ? "Waiting for phone…" : "Ready to pair"
        case .offline:
            if let lastSeen {
                return "Last seen \(lastSeen.formatted(.relative(presentation: .named)))"
            }
            return "Not nearby"
        }
    }

    // Actions
    public func ping() { onPing?() }
    public func sendClipboard() { onSendClipboard?() }
    public func sendFiles(_ urls: [URL]) { onSendFiles?(urls) }
    public func findMyPhone() { onFindPhone?() }
    public func lockDevice() { onLockDevice?() }
    public func pair() {
        isAwaitingPairing = true
        onPair?()
    }
    public func unpair() { onUnpair?() }
    public func executeCommand(id: String) { onExecuteCommand?(id) }
    public func saveCommand(_ command: RemoteCommand) { onSaveCommand?(command) }
    public func deleteCommand(id: String) { onDeleteCommand?(id) }
    public func sendSMS(to addresses: [String], message: String, threadId: Int64?, subId: Int64? = nil) {
        onSendSMS?(addresses, message, threadId, subId)
    }

    /// The SIM to offer for a conversation: the one it last used, else the one
    /// the latest sent message went out on, else the first.
    func defaultSIM(for thread: SMSConversation?) -> Int64? {
        let ids = Set(sims.map(\.id))
        if let used = thread?.messages.last(where: { $0.subId.map(ids.contains) ?? false })?.subId {
            return used
        }
        let lastSent = smsThreads
            .flatMap(\.messages)
            .filter { $0.isOutgoing && ($0.subId.map(ids.contains) ?? false) }
            .max { $0.date < $1.date }
        return lastSent?.subId ?? sims.first?.id
    }

    /// The conversation with just this number, however it's written.
    func thread(with number: String) -> SMSConversation? {
        guard let key = ContactBook.key(for: number) else { return nil }
        // Looked up again and again while a search is drawn.
        let threads = smsThreads
        let places = threadsByNumber ?? Dictionary(threads.enumerated().compactMap { index, thread -> (String, Int)? in
            guard thread.addresses.count == 1, let other = ContactBook.key(for: thread.addresses[0]) else { return nil }
            return (other, index)
        }, uniquingKeysWith: { first, _ in first })
        threadsByNumber = places
        return places[key].map { threads[$0] }
    }

    /// The thread's people by name where the phone's contacts know them.
    func title(for thread: SMSConversation) -> String {
        guard !thread.addresses.isEmpty else { return thread.title }
        return thread.addresses.map { contacts.contact(for: $0)?.name ?? $0 }.joined(separator: ", ")
    }

    /// The contact photo for a one-to-one thread.
    func photo(for thread: SMSConversation) -> Data? {
        guard thread.addresses.count == 1, let address = thread.addresses.first else { return nil }
        return contacts.contact(for: address)?.photo
    }

    public func refreshMessages() { onRefreshMessages?() }
    public func refreshContacts() { onRefreshContacts?() }
    public func openThread(_ threadId: Int64) { onOpenThread?(threadId) }
    func loadEarlierMessages(_ threadId: Int64, isHunting: Bool = false) { onLoadEarlierMessages?(threadId, isHunting) }
    public func setVolume(_ val: Float) { onSetVolume?(val) }
    public func playPauseMedia() { onMediaAction?("PlayPause") }
    public func nextMedia() { onMediaAction?("Next") }
    public func previousMedia() { onMediaAction?("Previous") }
    func toggleShuffle() { if let shuffles { onShuffle?(!shuffles) } }
    func changeRepeat() { if let repeats { onRepeat?(repeats.next) } }
    func pick(player: String) { onPickPlayer?(player) }
    public func reply(to notification: PhoneNotification, text: String) { onReplyToNotification?(notification, text) }
    public func dismiss(_ notification: PhoneNotification) { onDismissNotification?(notification) }
    /// Presses one of the notification's own buttons.
    public func perform(_ action: String, on notification: PhoneNotification) { onNotificationAction?(notification, action) }
    /// Opens a link on the device.
    public func openURL(_ url: URL) { onOpenURL?(url) }
}

#if DEBUG
// MARK: - Mocks for Previews

extension DeviceViewModel {
    public static func mockConnectedPhone() -> DeviceViewModel {
        let now = Date()
        /// `ago` counts minutes.
        func text(_ body: String, _ thread: Int64, _ number: String, ago: Double, isMine: Bool = false, isRead: Bool = true) -> SMSMessage {
            SMSMessage(body: body, addresses: [number], date: now.addingTimeInterval(-60 * ago), type: isMine ? 2 : 1, threadId: thread, read: isRead)
        }
        let (alexNumber, momNumber, samNumber, mayaNumber) = ("+1 415 555 0142", "+1 415 555 0117", "+1 415 555 0163", "+1 415 555 0134")
        let alex = SMSConversation(threadId: 101, addresses: [alexNumber], messages: [
            text("Did the slides come through?", 101, alexNumber, ago: 60 * 26),
            text("Yep, opening them now", 101, alexNumber, ago: 60 * 25, isMine: true),
            text("Are we still on for 4?", 101, alexNumber, ago: 4, isRead: false),
            text("Running ten minutes late, save me a seat", 101, alexNumber, ago: 1, isMine: true)
        ])
        let mom = SMSConversation(threadId: 102, addresses: [momNumber], messages: [text("Call me when you land ✈️", 102, momNumber, ago: 120)])
        let sam = SMSConversation(threadId: 103, addresses: [samNumber], messages: [text("Sending you the photos from Saturday", 103, samNumber, ago: 60 * 30)])
        let maya = SMSConversation(threadId: 104, addresses: [mayaNumber], messages: [
            text("I put the keys and the trail map in your mailbox", 104, mayaNumber, ago: 60 * 52),
        ])

        let phone = DeviceViewModel(
            id: "mock_phone",
            name: "Pixel 9 Pro",
            deviceType: .phone,
            status: .connected,
            batteryPercent: 82,
            isCharging: true,
            networkType: "5G",
            cellularSignalStrength: 3,
            volume: 0.6,
            nowPlayingTitle: "Midnight City",
            nowPlayingArtist: "M83",
            nowPlayingAlbum: "Hurry Up, We're Dreaming",
            nowPlayingIsPlaying: true,
            transfers: [
                TransferItem(deviceId: "mock_phone", deviceName: "Pixel 9 Pro", filename: "IMG_2041.HEIC", totalBytes: 3_420_000, transferredBytes: 2_100_000, direction: .incoming, status: .transferring, progress: 0.61),
                TransferItem(deviceId: "mock_phone", deviceName: "Pixel 9 Pro", filename: "Quarterly Report.pdf", totalBytes: 15_420_000, transferredBytes: 15_420_000, direction: .outgoing, status: .completed, progress: 1, timestamp: now.addingTimeInterval(-900)),
                TransferItem(deviceId: "mock_phone", deviceName: "Pixel 9 Pro", filename: "Boarding Pass.pdf", totalBytes: 820_000, transferredBytes: 820_000, direction: .incoming, status: .completed, progress: 1, timestamp: now.addingTimeInterval(-4000))
            ],
            smsThreads: [alex, mom, sam, maya],
            commands: RemoteCommand.defaultCommands,
            notifications: [
                PhoneNotification(id: "0|com.example.messages|7|null|10101", deviceId: "mock_phone", appName: "Messages", title: "Northwind", text: "739104 is your Northwind sign-in code. It expires in 10 minutes.", date: now.addingTimeInterval(-30), replyId: nil, isDismissable: true, code: "739104", actions: ["Mark as read"]),
                PhoneNotification(id: "n1", deviceId: "mock_phone", appName: "WhatsApp", title: "Alex Smith", text: "Are we meeting at 4 PM today?", date: now.addingTimeInterval(-120), replyId: "r1", isDismissable: true, imageData: MirrorDemo.face("AS", .indigo), actions: ["Mark as read"]),
                PhoneNotification(id: "0|com.example.mail|3|null|10102", deviceId: "mock_phone", appName: "Gmail", title: "Your order has shipped", text: "Arriving Thursday. Track your package for live updates.", date: now.addingTimeInterval(-1800), replyId: nil, isDismissable: true, actions: ["Archive", "Reply all"])
            ]
        )
        phone.canSetVolume = true
        phone.shuffles = true
        phone.repeats = .off
        phone.players = ["Music", "Podcasts"]
        phone.player = "Music"
        phone.canText = true
        phone.contacts = ContactBook([
            "alex": Contact(name: "Alex Rivera", numbers: [alexNumber], photo: nil),
            "amara": Contact(name: "Amara Okafor", numbers: ["+1 646 555 0129"], photo: nil),
            "marcus": Contact(name: "Marcus Lind", numbers: ["+1 212 555 0188"], photo: MirrorDemo.face("ML", .teal)),
            "maya": Contact(name: "Maya Fernandes", numbers: [mayaNumber, "+1 415 555 0179"], photo: MirrorDemo.face("MF", .pink)),
            "mom": Contact(name: "Mom", numbers: [momNumber], photo: nil),
            "sam": Contact(name: "Sam Chen", numbers: [samNumber], photo: nil),
        ])
        phone.sims = [PhoneSIM(id: 1, number: 1, networkType: "5G"), PhoneSIM(id: 2, number: 2, networkType: "4G")]
        return phone
    }

    public static func mockConnectedTablet() -> DeviceViewModel {
        DeviceViewModel(id: "mock_tablet", name: "Galaxy Tab S9", deviceType: .tablet, status: .connected, batteryPercent: 47, networkType: "Wi-Fi")
    }

    public static func mockAvailablePhone() -> DeviceViewModel {
        DeviceViewModel(id: "mock_available", name: "Nothing Phone (2)", deviceType: .phone, status: .available)
    }

    public static func mockOfflinePhone() -> DeviceViewModel {
        DeviceViewModel(id: "mock_offline", name: "OnePlus 12", deviceType: .phone, status: .offline, lastSeen: Date().addingTimeInterval(-3600 * 5))
    }
}
#endif
