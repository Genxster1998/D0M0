//
//  ChatPagerTests.swift
//  DomoTests
//
//  Long conversations, page by page. All messages are made up.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Domo

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ChatPagerTests {
    private func message(_ number: Int, _ body: String? = nil, type: Int = 1) -> SMSMessage {
        SMSMessage(phoneId: Int64(number), body: body ?? "Message \(number)", addresses: ["+1 415 555 0134"],
                   date: Date(timeIntervalSince1970: Double(number) * 60), type: type, threadId: 1, read: true)
    }

    /// What the phone has, answered as KDE Connect does: also the one it starts from.
    private func page(of all: [SMSMessage], for asked: ChatPager.Question) -> [SMSMessage] {
        Array(all.filter { $0.date <= asked.before ?? .distantFuture }.sorted { $0.date > $1.date }.prefix(asked.count))
    }

    @Test func goesBackToTheBeginning() throws {
        let all = (1...330).map { message($0) }
        var pager = ChatPager(), chat = SMSConversation(threadId: 1), asks = 0
        pager.receive([all[329]], into: &chat)
        let newestAsked = pager.ask(earlier: false, count: 50, in: chat)
        let newest = try #require(newestAsked)
        let second = pager.ask(earlier: true, count: 100, in: chat)
        #expect(second == nil && pager.start == .asking)
        // A new message meanwhile isn't the answer.
        pager.receive([message(331)], into: &chat)
        #expect(pager.start == .asking)
        pager.receive(page(of: all, for: newest), into: &chat)
        #expect(chat.messages.count == 51 && pager.start == .further)
        while let asked = pager.ask(earlier: true, count: 100, in: chat), asks < 20 {
            asks += 1
            pager.receive(page(of: all, for: asked), into: &chat)
        }
        #expect(asks == 4 && pager.start == .reached)
        #expect(chat.messages.map(\.phoneId) == (1...331).map { Int64($0) })
    }

    @Test func aPhoneThatIsSilentOrGoneForLong() throws {
        var pager = ChatPager(), chat = SMSConversation(threadId: 1)
        pager.receive((1...20).map { message($0) }, into: &chat)
        let askedAsked = pager.ask(earlier: true, count: 100, in: chat)
        let asked = try #require(askedAsked)
        pager.giveUp(on: asked)
        #expect(pager.start == .silent)
        let againAsked = pager.ask(earlier: true, count: 100, in: chat)
        let again = try #require(againAsked)
        // Too late for the first one, which mustn't end the second.
        pager.giveUp(on: asked)
        #expect(pager.start == .asking)
        pager.receive(page(of: chat.messages, for: again), into: &chat)
        #expect(pager.start == .reached)

        // 100 came while it was gone. A page doesn't reach back that far.
        let all = (1...120).map { message($0) }
        pager.phoneIsBack(to: chat)
        pager.receive([all[119]], into: &chat)
        let newestAsked = pager.ask(earlier: false, count: 50, in: chat)
        let newest = try #require(newestAsked)
        pager.receive(page(of: all, for: newest), into: &chat)
        #expect(chat.messages.count == 50 && pager.start == .further)
        let restAsked = pager.ask(earlier: true, count: 100, in: chat)
        let rest = try #require(restAsked)
        pager.receive(page(of: all, for: rest), into: &chat)
        #expect(chat.messages.count == 120)
    }

    @Test func sameMessageOnlyOnce() {
        var chat = SMSConversation(threadId: 1)
        // Sent from here, and later told by the phone, a little later in its time.
        let sent = SMSMessage(body: "OK", addresses: [], date: Date(timeIntervalSince1970: 590), type: 2, threadId: 1, read: true)
        chat.merge([sent])
        chat.merge([message(10, "OK", type: 2)])
        #expect(chat.messages.count == 1 && chat.messages[0].id == sent.id && chat.messages[0].phoneId == 10)
        // Twice the same words at once are two messages.
        let twin = SMSMessage(phoneId: 11, body: "OK", addresses: [], date: Date(timeIntervalSince1970: 600.5), type: 2, threadId: 1, read: true)
        chat.merge([twin])
        chat.merge([twin, message(10, "OK", type: 2)])
        #expect(chat.messages.count == 2)
    }

    /// Off the screen: scrolls up to the top, where a page comes, and looks
    /// whether the same messages are still in view.
    @Test func staysInPlaceWhenAPageComes() async throws {
        let phone = DeviceViewModel(id: "one", name: "One")
        let all = (1...400).map { message($0, "Message \($0) " + String(repeating: "and so on ", count: $0 % 9)) }
        phone.smsThreads = [SMSConversation(threadId: 1, addresses: ["+1 415 555 0134"], messages: Array(all[300...]))]
        var asks = 0
        phone.onLoadEarlierMessages = { _, _ in asks += 1 }
        let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 820, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: MessagesPane(device: phone).frame(width: 820, height: 480))
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(700))

        func scrollViews(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews) }
        let content = try #require(window.contentView)
        let scroll = try #require(scrollViews(in: content).max { $0.frame.width < $1.frame.width })
        let document = try #require(scroll.documentView)
        #expect(asks == 0 && document.bounds.height - scroll.documentVisibleRect.maxY < 60)

        // As AppKit tells of somebody's fingers.
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        for _ in 0..<80 where scroll.documentVisibleRect.minY > 200 {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: max(100, scroll.documentVisibleRect.minY - 120)))
            scroll.reflectScrolledClipView(scroll.contentView)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
            try await Task.sleep(for: .milliseconds(30))
        }
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try #require(await eventually(within: 4) { asks > 0 })
        try await Task.sleep(for: .milliseconds(300))
        let below = document.bounds.height - scroll.documentVisibleRect.minY
        phone.smsThreads[0].messages = Array(all[200...])
        try await Task.sleep(for: .milliseconds(700))
        let place = scroll.documentVisibleRect.minY, belowNow = document.bounds.height - place
        #expect(asks == 1 && place > 1500 && abs(belowNow - below) < 400)
    }
}
