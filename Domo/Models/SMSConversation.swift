//
//  SMSConversation.swift
//  Domo
//
//  Data model representing an SMS conversation thread.
//

import Foundation

nonisolated public struct SMSConversation: Identifiable, Sendable, Equatable {
    public var id: Int64 { threadId }
    public let threadId: Int64
    public var addresses: [String]
    public var messages: [SMSMessage]

    public init(threadId: Int64, addresses: [String] = [], messages: [SMSMessage] = []) {
        self.threadId = threadId
        self.addresses = addresses
        self.messages = messages
    }

    /// Adds the ones that aren't here yet, and brings the others up to date.
    /// - Returns: The date of the oldest one that is new.
    @discardableResult
    mutating func merge(_ new: [SMSMessage]) -> Date? {
        var numbered: [Int64: [Int]] = [:], unnumbered: [Int] = []
        for (index, message) in messages.enumerated() {
            if let id = message.phoneId { numbered[id, default: []].append(index) } else { unnumbered.append(index) }
        }
        var oldest: Date?
        for message in new {
            if addresses.isEmpty { addresses = message.addresses }
            var place: Int?
            if let id = message.phoneId {
                // Texts and picture messages are numbered separately.
                place = numbered[id]?.first { messages[$0].date == message.date || messages[$0].body == message.body }
                if place == nil, let position = unnumbered.firstIndex(where: { messages[$0].looksLike(message) }) {
                    let index = unnumbered.remove(at: position)
                    numbered[id, default: []].append(index)
                    place = index
                }
            } else {
                place = messages.firstIndex { $0.looksLike(message) }
            }
            if let place {
                let updated = messages[place].updated(to: message)
                if updated != messages[place] { messages[place] = updated }
            } else {
                if let id = message.phoneId { numbered[id, default: []].append(messages.count) } else { unnumbered.append(messages.count) }
                messages.append(message)
                oldest = min(oldest ?? message.date, message.date)
            }
        }
        if !zip(messages, messages.dropFirst()).allSatisfy({ $0.date <= $1.date }) { messages.sort { $0.date < $1.date } }
        return oldest
    }

    public var lastMessage: SMSMessage? {
        messages.last
    }

    public var title: String {
        if !addresses.isEmpty {
            return addresses.joined(separator: ", ")
        }
        return "Conversation \(threadId)"
    }

    public var snippet: String {
        lastMessage?.body ?? ""
    }

    public var unreadCount: Int {
        messages.filter { !$0.read && !$0.isOutgoing }.count
    }

    public var lastDate: Date {
        lastMessage?.date ?? Date.distantPast
    }
}
