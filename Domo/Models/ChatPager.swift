//
//  ChatPager.swift
//  Domo
//
//  Long conversations come from the phone in pages, the newest one first.
//

import Foundation

/// What's above the oldest message that is here.
nonisolated public enum ChatStart: Sendable, Equatable {
    /// Perhaps more, nobody asked yet.
    case further
    case asking
    /// The phone didn't answer.
    case silent
    /// Nothing: the conversation begins here.
    case reached
}

/// Asks for one conversation's pages, one at a time, and puts them together.
nonisolated struct ChatPager: Sendable, Equatable {
    static let firstPage = 50, page = 100, patience: TimeInterval = 12

    struct Question: Sendable, Equatable {
        let id = UUID()
        /// Earlier ones than this. Nil for the newest.
        let before: Date?
        let count: Int
        /// How it was when asking.
        let newest: Date?
        let known: Int
    }

    private(set) var question: Question?
    private var isAtStart = false
    private var wasSilent = false
    /// The newest message from before the phone was gone. More may have come
    /// meanwhile than fit in a page.
    private var seen: Date?

    var start: ChatStart {
        if isAtStart { return .reached }
        if question != nil { return .asking }
        return wasSilent ? .silent : .further
    }

    /// Nil while there's no answer to the last question yet.
    mutating func ask(earlier: Bool, count: Int, in chat: SMSConversation) -> Question? {
        guard question == nil, !(earlier && isAtStart) else { return nil }
        let asked = Question(before: earlier ? chat.messages.first?.date : nil, count: count, newest: chat.messages.last?.date, known: chat.messages.count)
        question = asked
        wasSilent = false
        return asked
    }

    mutating func giveUp(on asked: Question) {
        guard question?.id == asked.id else { return }
        question = nil
        wasSilent = true
    }

    mutating func phoneIsBack(to chat: SMSConversation) {
        question = nil
        wasSilent = false
        seen = seen ?? chat.messages.last?.date
    }

    /// The phone had nothing at all to send.
    mutating func receiveNothing() {
        guard question?.before != nil else { return }
        question = nil
        isAtStart = true
    }

    mutating func receive(_ messages: [SMSMessage], into chat: inout SMSConversation) {
        guard let first = messages.map(\.date).min() else { return }
        let answered = question.flatMap { isAnswer(messages, first: first, to: $0) ? $0 : nil }
        if let answered {
            question = nil
            if answered.before == nil {
                // Everything on this page is newer than what was here before the
                // phone was gone, so some may be missing in between. The older
                // ones come again, page by page.
                if messages.count >= answered.count, let seen, first > seen {
                    chat.messages.removeAll { $0.date < first }
                    isAtStart = false
                }
                seen = nil
            }
        }
        let oldest = chat.messages.first?.date
        let added = chat.merge(messages)
        let isLonger = if let added, let oldest { added < oldest } else { false }
        if isLonger { isAtStart = false } else if answered?.before != nil { isAtStart = true }
    }

    /// New messages come in just the same way, at any time.
    private func isAnswer(_ messages: [SMSMessage], first: Date, to asked: Question) -> Bool {
        // The oldest one is always sent again.
        if let before = asked.before { return first <= before }
        guard messages.count < asked.count, let newest = asked.newest else { return true }
        return first <= newest && (messages.count > 1 || asked.known <= 1)
    }
}
