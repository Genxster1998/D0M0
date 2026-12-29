//
//  SMSPlugin.swift
//  Domo
//
//  Plugin for viewing and replying to SMS conversations from macOS.
//

import Foundation
import Combine

public final class SMSPlugin: ObservableObject, DomoPlugin, @unchecked Sendable {
    public static let messagesType = "kdeconnect.sms.messages"
    public static let attachmentFileType = "kdeconnect.sms.attachment_file"
    public static let requestType = "kdeconnect.sms.request"
    public static let requestConversationsType = "kdeconnect.sms.request_conversations"
    public static let requestConversationType = "kdeconnect.sms.request_conversation"

    public var supportedPacketTypes: [String] {
        [Self.messagesType, Self.attachmentFileType]
    }

    /// By device, and then by thread. Every phone counts its threads for itself.
    @Published public private(set) var conversations: [String: [Int64: SMSConversation]] = [:]

    /// By device and thread, for the main thread.
    @Published private var pagers: [String: [Int64: ChatPager]] = [:]

    private let lock = NSLock()

    public init() {}

    public func onConnected(connection: DeviceConnection) {
        if let deviceId = connection.peerDeviceInfo?.deviceId {
            DispatchQueue.main.async {
                for (threadId, chat) in self.conversations[deviceId] ?? [:] {
                    self.pagers[deviceId, default: [:]][threadId, default: ChatPager()].phoneIsBack(to: chat)
                }
            }
        }
        requestAllConversations(connection: connection)
    }

    public func onDisconnected(connection: DeviceConnection) {}

    public func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        if packet.type == Self.messagesType {
            handleBatchMessages(packet: packet, from: connection.peerDeviceInfo?.deviceId)
        }
    }

    // MARK: - Actions

    public func requestAllConversations(connection: DeviceConnection) {
        let packet = NetworkPacket(type: Self.requestConversationsType)
        connection.send(packet: packet)
        DomoLog("[SMSPlugin] Requested all SMS conversations")
    }

    /// Asks for a thread's messages. A negative `rangeStartTimestamp` means
    /// the newest ones; otherwise the phone returns messages older than it
    /// (milliseconds since 1970). 0 asked for messages from before 1970, which
    /// is why only each thread's latest message ever showed.
    public func requestConversation(threadId: Int64, rangeStartTimestamp: Int64 = -1, numberToRequest: Int = 50, connection: DeviceConnection) {
        let packet = NetworkPacket(
            type: Self.requestConversationType,
            body: [
                "threadID": AnyCodable(threadId),
                "rangeStartTimestamp": AnyCodable(rangeStartTimestamp),
                "numberToRequest": AnyCodable(numberToRequest)
            ]
        )
        connection.send(packet: packet)
        DomoLog("[SMSPlugin] Requested conversation \(threadId)")
    }

    /// What's above the oldest message of each conversation.
    func chatStarts(deviceId: String) -> [Int64: ChatStart] {
        (pagers[deviceId] ?? [:]).mapValues(\.start)
    }

    /// The newest page of a conversation that somebody opens.
    func open(threadId: Int64, connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        if !ask(threadId, of: deviceId, earlier: false, count: ChatPager.firstPage, connection: connection) {
            requestConversation(threadId: threadId, numberToRequest: ChatPager.firstPage, connection: connection)
        }
    }

    /// The page before the oldest message that is here. Bigger ones when it's
    /// about finding a certain message.
    func requestEarlierMessages(threadId: Int64, isHunting: Bool, connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        let known = conversations[deviceId]?[threadId]?.messages.count ?? 0
        ask(threadId, of: deviceId, earlier: true, count: isHunting ? min(max(ChatPager.page, known), 1000) : ChatPager.page, connection: connection)
    }

    @discardableResult
    private func ask(_ threadId: Int64, of deviceId: String, earlier: Bool, count: Int, connection: DeviceConnection) -> Bool {
        let chat = conversations[deviceId]?[threadId] ?? SMSConversation(threadId: threadId)
        var pager = pagers[deviceId]?[threadId] ?? ChatPager()
        guard let question = pager.ask(earlier: earlier, count: count, in: chat) else { return false }
        pagers[deviceId, default: [:]][threadId] = pager
        requestConversation(threadId: threadId, rangeStartTimestamp: question.before.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? -1,
                            numberToRequest: question.count, connection: connection)
        DispatchQueue.main.asyncAfter(deadline: .now() + ChatPager.patience) {
            guard self.pagers[deviceId]?[threadId]?.question == question else { return }
            self.pagers[deviceId]?[threadId]?.giveUp(on: question)
        }
        return true
    }

    /// Sends from SIM `subId` when given, else the one the conversation uses.
    public func sendSMS(text: String, to addresses: [String], threadId: Int64? = nil, subId: Int64? = nil, connection: DeviceConnection) {
        guard !text.isEmpty, !addresses.isEmpty else { return }

        let addressList = addresses.map { ["address": AnyCodable($0)] }
        var body: [String: AnyCodable] = [
            "version": AnyCodable(2),
            "addresses": AnyCodable(addressList),
            "messageBody": AnyCodable(text)
        ]
        // Reply from the SIM the conversation uses, as desktop KDE Connect
        // does. Without it the phone sends from its default SMS SIM, and a
        // dual-SIM phone set to "Ask every time" has none, so nothing is sent.
        // Only a SIM the phone reports now counts, and only when it has more
        // than one: old messages can name a SIM that has since been replaced,
        // and the phone silently drops a message for a SIM it doesn't have.
        let activeSIMs = connection.peerDeviceInfo
            .flatMap { DomoService.shared.connectivityReportPlugin.subscriptions[$0.deviceId] }
            .map { Set($0.keys) } ?? []
        let deviceId = connection.peerDeviceInfo?.deviceId
        let known = deviceId.flatMap { conversations[$0] } ?? [:]
        let conversationSubId = threadId.flatMap { known[$0]?.messages.last(where: { $0.subId != nil })?.subId }
        let chosenSubId = (subId ?? conversationSubId).flatMap { activeSIMs.count > 1 && activeSIMs.contains($0) ? $0 : nil }
        if let chosenSubId {
            body["subID"] = AnyCodable(chosenSubId)
        }
        let packet = NetworkPacket(type: Self.requestType, body: body)
        connection.send(packet: packet)
        DomoLog("[SMSPlugin] Dispatched SMS to \(addresses.count) recipient(s), SIM \(chosenSubId.map(String.init) ?? "default")"
            + " (asked for \((subId ?? conversationSubId).map(String.init) ?? "none"), phone has \(activeSIMs.sorted()))")

        // Optimistically add to local messages
        if let targetThreadId = threadId, let deviceId {
            let optimisticMessage = SMSMessage(
                id: UUID(),
                event: 1,
                body: text,
                addresses: addresses,
                date: Date(),
                type: 2, // outgoing
                threadId: targetThreadId,
                read: true
            )
            DispatchQueue.main.async {
                if var conv = self.conversations[deviceId]?[targetThreadId] {
                    conv.messages.append(optimisticMessage)
                    self.conversations[deviceId]?[targetThreadId] = conv
                }
            }
        }
    }

    /// Drops a device's messages, when it's unpaired.
    func forget(deviceId: String) {
        DispatchQueue.main.async {
            self.gathered[deviceId] = nil
            self.conversations[deviceId] = nil
            self.pagers[deviceId] = nil
        }
    }

    /// A phone sends hundreds of conversations one by one when it connects.
    /// Taking them together keeps the Mac from working on each.
    private var gathered: [String: [SMSMessage]] = [:]
    private var isGathering = false
    private var lastGathered = Date.distantPast

    private func gather(_ messages: [SMSMessage], from deviceId: String) {
        gathered[deviceId, default: []] += messages
        guard !isGathering else { return }
        isGathering = true
        // One that comes by itself is there at once.
        let isMore = Date().timeIntervalSince(lastGathered) < 2
        DispatchQueue.main.asyncAfter(deadline: .now() + (isMore ? 0.7 : 0.05)) {
            let all = self.gathered
            self.gathered = [:]
            self.isGathering = false
            self.lastGathered = .now
            for (deviceId, messages) in all { self.receive(messages, from: deviceId) }
        }
    }

    // MARK: - Internal Message Parsing

    func handleBatchMessages(packet: NetworkPacket, from deviceId: String?) {
        guard let deviceId else { return }
        let messages = packet.objectArray(for: "messages").compactMap(SMSMessage.from(dictionary:))
        DispatchQueue.main.async { self.gather(messages, from: deviceId) }
    }

    private func receive(_ messages: [SMSMessage], from deviceId: String) {
        guard !messages.isEmpty else {
            // It doesn't say which conversation it's about.
            let asking = (pagers[deviceId] ?? [:]).filter { $0.value.question?.before != nil }
            if asking.count == 1, let threadId = asking.first?.key { pagers[deviceId]?[threadId]?.receiveNothing() }
            return
        }
        var chats = conversations[deviceId] ?? [:], pages = pagers[deviceId] ?? [:]
        for (threadId, messages) in Dictionary(grouping: messages, by: \.threadId) {
            var chat = chats[threadId] ?? SMSConversation(threadId: threadId, addresses: messages[0].addresses)
            pages[threadId, default: ChatPager()].receive(messages, into: &chat)
            chats[threadId] = chat
        }
        // A phone that's back sends everything again. Views only follow what is new.
        if conversations[deviceId] != chats { conversations[deviceId] = chats }
        if pagers[deviceId] != pages { pagers[deviceId] = pages }
        DomoLog("[SMSPlugin] Processed \(messages.count) messages across \(chats.count) threads")
    }
}
