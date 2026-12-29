//
//  SeveralPhonesTests.swift
//  DomoTests
//
//  Two phones at once: each has its own conversations, the search looks at
//  both, and an answer goes out from the one that it's for.
//

import Foundation
import Testing
@testable import Domo

/// Everyone in here is made up.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SeveralPhonesTests {
    private let maya = "+1 415 555 0134", sam = "+1 415 555 0163"

    private func phone(_ id: String, _ name: String) -> DeviceViewModel {
        let phone = DeviceViewModel(id: id, name: name)
        phone.canText = true
        return phone
    }

    private func thread(_ id: Int64, _ number: String, _ body: String, date: Double) -> SMSConversation {
        SMSConversation(threadId: id, addresses: [number], messages: [
            SMSMessage(body: body, addresses: [number], date: Date(timeIntervalSince1970: date), type: 1, threadId: id, read: true),
        ])
    }

    @Test func eachHasItsOwnConversations() async throws {
        let plugin = SMSPlugin()
        func packet(_ body: String, from number: String, at date: Int) -> NetworkPacket {
            NetworkPacket(type: SMSPlugin.messagesType, body: ["messages": [
                ["body": body, "type": 1, "thread_id": 7, "date": date, "addresses": [["address": number] as [String: Any]]] as [String: Any],
            ]])
        }
        plugin.handleBatchMessages(packet: packet("From Maya", from: maya, at: 100_000), from: "one")
        plugin.handleBatchMessages(packet: packet("From Sam", from: sam, at: 200_000), from: "two")
        plugin.handleBatchMessages(packet: packet("Later", from: maya, at: 300_000), from: "one")
        plugin.handleBatchMessages(packet: packet("From nobody", from: sam, at: 400_000), from: nil)
        try #require(await eventually { plugin.conversations["one"]?[7]?.messages.count == 2 })
        // Both count from 1, so they have the same numbers for other people.
        #expect(plugin.conversations.count == 2)
        #expect(plugin.conversations["one"]?[7]?.addresses == [maya] && plugin.conversations["one"]?[7]?.messages.map(\.body) == ["From Maya", "Later"])
        #expect(plugin.conversations["two"]?[7]?.addresses == [sam] && plugin.conversations["two"]?[7]?.messages.map(\.body) == ["From Sam"])
        plugin.forget(deviceId: "one")
        try #require(await eventually { plugin.conversations["one"] == nil })
        #expect(plugin.conversations["two"] != nil)
    }

    @Test func theConversationWithANumber() {
        let one = phone("one", "One")
        one.smsThreads = [thread(1, "4155550134", "New", date: 300), thread(2, maya, "Old", date: 100)]
        #expect(one.thread(with: maya)?.threadId == 1 && one.thread(with: sam) == nil)
        one.smsThreads.append(thread(3, sam, "Hello", date: 50))
        #expect(one.thread(with: sam)?.threadId == 3)
        one.smsThreads = []
        #expect(one.thread(with: maya) == nil)
    }

    @Test func peopleOfBoth() {
        let own = ContactBook(["1": Contact(name: "Maya Fernandes", numbers: [maya], photo: nil), "2": Contact(name: "Mom", numbers: ["+1 415 555 0117"], photo: nil)])
        let photo = Data([1])
        let other = ContactBook([
            "a": Contact(name: "maya fernandes", numbers: ["4155550134", "+1 415 555 0179"], photo: photo),   // the same, with one more number
            "b": Contact(name: "Mum", numbers: ["+1 415 555 0117"], photo: nil),                              // known by another name
            "c": Contact(name: "Sam Chen", numbers: [sam], photo: nil),
            "2": Contact(name: "Mom", numbers: ["+1 415 555 0118"], photo: nil),
            "d": Contact(name: "Dad", numbers: ["+1 415 555 0117", "+1 415 555 0119"], photo: nil),           // shares the landline
        ])
        let book = PhoneBook(cards: own, others: [other])
        #expect(book.people.map(\.name) == ["Dad", "Maya Fernandes", "Mom", "Sam Chen"])
        #expect(book.people[1].id == "1" && book.people[1].numbers == [maya, "+1 415 555 0179"] && book.people[1].photo == photo)
        #expect(book.people[2].numbers == ["+1 415 555 0117", "+1 415 555 0118"])
        // The chosen phone knows better whose number it is.
        #expect(book.person(for: "+1 415 555 0117")?.name == "Mom" && book.person(for: sam)?.id == "c")
    }

    @Test func messagesOfBoth() {
        func message(_ thread: Int64, _ number: String, on phone: String?) -> FoundMessage {
            FoundMessage(threadId: thread, addresses: [number], date: Date(timeIntervalSince1970: 100), isOutgoing: false, body: "Hello", phone: phone)
        }
        // An older phone's messages were taken along to a new one.
        #expect(message(1, maya, on: "one").isSame(as: message(8, "4155550134", on: "two")))
        #expect(!message(1, maya, on: "one").isSame(as: message(1, sam, on: "two")))
        #expect(!message(1, maya, on: "one").isSame(as: message(2, maya, on: "one")))
        #expect(FoundMessage.thinned([message(1, maya, on: "one"), message(1, maya, on: "two")], for: SearchWords("0134")).count == 2)
    }

    @Test func findsThingsOnBoth() async throws {
        let one = phone("one", "One"), two = phone("two", "Two")
        one.contacts = ContactBook(["1": Contact(name: "Maya Fernandes", numbers: [maya], photo: nil)])
        two.contacts = ContactBook(["9": Contact(name: "Sam Mayer", numbers: [sam], photo: nil)])
        one.smsThreads = [thread(7, maya, "Maybe later", date: 100)]
        two.smsThreads = [thread(7, sam, "In May then", date: 200)]
        func note(_ device: String, _ date: Double) -> PhoneNotification {
            PhoneNotification(id: "0|com.example.chat|1", deviceId: device, appName: "Chat", title: "Mayday", text: "", date: Date(timeIntervalSince1970: date), replyId: nil, isDismissable: true)
        }
        one.notifications = [note("one", 1)]
        two.notifications = [note("two", 2)]
        let scope = SearchScope(device: one, others: [two], link: nil), search = PanelSearch("may")
        await search.lookThroughMessages(in: scope)
        #expect(search.messages.map(\.phone) == ["two", "one"])
        #expect(search.groups(in: scope).flatMap(\.hits).map(\.id) == [
            "person/1", "person/9", "message/7/200000/false/In May then", "message/7/100000/false/Maybe later",
            "notification/two/0|com.example.chat|1", "notification/one/0|com.example.chat|1",
        ])
        #expect(search.name(of: search.messages[0], in: scope) == "Sam Mayer")
        #expect(search.question(in: scope) != search.question(in: SearchScope(device: one, link: nil)))
    }

    /// Texts go out from the phone that somebody was written with last.
    @Test func theRightPhoneAnswers() {
        let one = phone("one", "One"), two = phone("two", "Two")
        let scope = SearchScope(device: one, others: [two], link: nil)
        func sender(_ numbers: String...) -> String? {
            if case .here(let phone)? = scope.textWay(to: numbers) { return phone.id }
            return nil
        }
        // Neither was used so far.
        #expect(sender(sam) == "one")
        two.smsThreads = [thread(7, maya, "Hello", date: 200)]
        // Only this one is for texts, it seems.
        #expect(sender(maya) == "two" && sender(sam) == "two")
        one.smsThreads = [thread(3, maya, "Hi", date: 100), thread(4, "+1 212 555 0188", "Hey", date: 50)]
        #expect(sender(maya) == "two" && sender(sam) == "one" && sender("2125550188", sam) == "one")

        let person = PhonePerson(id: "1", name: "Maya", numbers: ["+1 212 555 0188", maya])
        #expect(scope.usualNumber(of: person) == maya)
        func phoneThatAnswers(_ id: String?) -> String? {
            let message = FoundMessage(threadId: 7, addresses: [maya], date: Date(), isOutgoing: false, body: "Hello", phone: id)
            if case .here(let phone)? = scope.textWay(for: message) { return phone.id }
            return nil
        }
        #expect(phoneThatAnswers("two") == "two" && phoneThatAnswers("one") == "one" && phoneThatAnswers(nil) == nil)
        two.status = .offline
        #expect(sender(maya) == "one" && phoneThatAnswers("two") == nil)
    }
}
