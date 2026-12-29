//
//  SMSMessage.swift
//  Domo
//
//  Data model for KDE Connect SMS messages and attachments.
//

import Foundation

nonisolated public struct SMSAttachment: Identifiable, Sendable, Equatable {
    public let id: String
    public let partId: Int64
    public let mimeType: String
    public let encodedThumbnail: String?
    public let uniqueIdentifier: String

    public init(
        partId: Int64,
        mimeType: String,
        encodedThumbnail: String? = nil,
        uniqueIdentifier: String
    ) {
        self.id = "\(partId)_\(uniqueIdentifier)"
        self.partId = partId
        self.mimeType = mimeType
        self.encodedThumbnail = encodedThumbnail
        self.uniqueIdentifier = uniqueIdentifier
    }
}

nonisolated public struct SMSMessage: Identifiable, Sendable, Equatable {
    public let id: UUID
    /// The phone's own number for it. Nil until the phone has reported one that
    /// was sent from here.
    public let phoneId: Int64?
    public let event: Int
    public let body: String
    public let addresses: [String]
    public let date: Date
    /// 1 = incoming/received, 2 = outgoing/sent, 3 = draft
    public let type: Int
    public let threadId: Int64
    public let read: Bool
    /// The SIM it went through (`sub_id`), when the phone knows.
    public let subId: Int64?
    public var attachments: [SMSAttachment]

    public var isOutgoing: Bool {
        type == 2
    }

    public init(
        id: UUID = UUID(),
        phoneId: Int64? = nil,
        event: Int = 1,
        body: String,
        addresses: [String],
        date: Date,
        type: Int,
        threadId: Int64,
        read: Bool,
        subId: Int64? = nil,
        attachments: [SMSAttachment] = []
    ) {
        self.id = id
        self.phoneId = phoneId
        self.event = event
        self.body = body
        self.addresses = addresses
        self.date = date
        self.type = type
        self.threadId = threadId
        self.read = read
        self.subId = subId
        self.attachments = attachments
    }

    /// For those without a number on either side. One that was sent from here
    /// may take a while on the phone.
    func looksLike(_ other: SMSMessage) -> Bool {
        let patience: TimeInterval = phoneId == nil && other.phoneId != nil && isOutgoing ? 120 : 2
        return body == other.body && type == other.type && abs(date.timeIntervalSince(other.date)) < patience
    }

    /// The same message as the phone tells it later, staying who it was here.
    func updated(to new: SMSMessage) -> SMSMessage {
        SMSMessage(id: id, phoneId: new.phoneId ?? phoneId, event: new.event, body: new.body, addresses: new.addresses, date: new.date,
                   type: new.type, threadId: new.threadId, read: new.read, subId: new.subId, attachments: new.attachments)
    }

    public static func from(dictionary dict: [String: Any]) -> SMSMessage? {
        let body = (dict["body"] as? String) ?? ""
        let event = (dict["event"] as? Int) ?? 1
        let type = (dict["type"] as? Int) ?? 1
        let threadId = (dict["thread_id"] as? Int64) ?? Int64((dict["thread_id"] as? Int) ?? 0)

        let readVal: Bool
        if let b = dict["read"] as? Bool {
            readVal = b
        } else if let i = dict["read"] as? Int {
            readVal = (i != 0)
        } else {
            readVal = true
        }

        // Phones that can't tell report 0, which isn't a real SIM.
        let subId = (dict["sub_id"] as? Int64) ?? (dict["sub_id"] as? Int).map(Int64.init)

        let dateMs = (dict["date"] as? Int64) ?? Int64((dict["date"] as? Int) ?? 0)
        let date = dateMs > 0 ? Date(timeIntervalSince1970: Double(dateMs) / 1000.0) : Date()

        var addressList: [String] = []
        if let addrArray = dict["addresses"] as? [[String: Any]] {
            for item in addrArray {
                if let addr = item["address"] as? String {
                    addressList.append(addr)
                }
            }
        }

        var parsedAttachments: [SMSAttachment] = []
        if let rawAttachments = dict["attachments"] as? [[String: Any]] {
            for att in rawAttachments {
                let partId = (att["part_id"] as? Int64) ?? Int64((att["part_id"] as? Int) ?? 0)
                let mimeType = (att["mime_type"] as? String) ?? "application/octet-stream"
                let thumbnail = att["encoded_thumbnail"] as? String
                let uniqueId = (att["unique_identifier"] as? String) ?? UUID().uuidString
                parsedAttachments.append(SMSAttachment(
                    partId: partId,
                    mimeType: mimeType,
                    encodedThumbnail: thumbnail,
                    uniqueIdentifier: uniqueId
                ))
            }
        }

        let phoneId = (dict["_id"] as? Int64) ?? (dict["_id"] as? Int).map(Int64.init)

        return SMSMessage(
            phoneId: phoneId.flatMap { $0 > 0 ? $0 : nil },
            event: event,
            body: body,
            addresses: addressList,
            date: date,
            type: type,
            threadId: threadId,
            read: readVal,
            subId: subId.flatMap { $0 > 0 ? $0 : nil },
            attachments: parsedAttachments
        )
    }
}
