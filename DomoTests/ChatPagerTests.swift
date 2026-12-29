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
@Suite(.timeLimit(.minutes(2)))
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
    @Test(arguments: [100, 50]) func staysInPlaceWhenAPageComes(known: Int) async throws {
        let phone = DeviceViewModel(id: "one", name: "One")
        let all = (1...400).map { message($0, "Message \($0) " + String(repeating: "and so on ", count: $0 % 9)) }
        phone.smsThreads = [SMSConversation(threadId: 1, addresses: ["+1 415 555 0134"], messages: Array(all.suffix(known)))]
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
        phone.smsThreads[0].messages = Array(all.suffix(known + 100))
        try await Task.sleep(for: .milliseconds(700))
        let place = scroll.documentVisibleRect.minY, belowNow = document.bounds.height - place
        #expect(asks == 1 && place > 1500 && abs(belowNow - below) < 100)
    }

    /// Off the screen: goes from one conversation to the next, also while the
    /// last one still waits for earlier messages. SwiftUI once laid them out
    /// over and over, and the app stopped answering.
    @Test func neverFreezesBetweenConversations() async throws {
        let phone = DeviceViewModel(id: "switch", name: "Pixel")
        func number(_ thread: Int) -> String { "+1 415 555 \(1000 + thread)" }
        var whole: [Int64: [SMSMessage]] = [:]
        for thread in 1...40 {
            let count = [1, 2, 3, 4, 6, 9, 14, 30, 70, 160][thread % 10]
            whole[Int64(thread)] = (1...count).map { index in
                SMSMessage(phoneId: Int64(thread * 1000 + index), body: "Message \(index) " + String(repeating: "and so on ", count: (index * 7 + thread) % 40),
                           addresses: [number(thread)], date: Date(timeIntervalSince1970: Double(1_700_000_000 + index * 40_000 + thread)), type: index % 3 == 0 ? 2 : 1,
                           threadId: Int64(thread), read: true)
            }
        }
        phone.smsThreads = whole.map { SMSConversation(threadId: $0.key, addresses: [number(Int($0.key))], messages: [$0.value.last!]) }.sorted { $0.lastDate > $1.lastDate }

        /// Answers after a while, as a phone does.
        func answer(_ thread: Int64, earlier: Bool) {
            guard phone.chatStarts[thread] != .asking, !(earlier && phone.chatStarts[thread] == .reached), let place = phone.smsThreads.firstIndex(where: { $0.threadId == thread }) else { return }
            let all = whole[thread]!, known = phone.smsThreads[place].messages.count
            phone.chatStarts[thread] = .asking
            Task {
                try? await Task.sleep(for: .milliseconds(150 + Int(thread) * 37 % 500))
                guard let place = phone.smsThreads.firstIndex(where: { $0.threadId == thread }) else { return }
                phone.smsThreads[place].messages = Array(all.suffix(earlier ? known + 100 : max(known, 50)))
                phone.chatStarts[thread] = earlier && known + 100 >= all.count ? .reached : .further
            }
        }
        phone.onOpenThread = { answer($0, earlier: false) }
        phone.onLoadEarlierMessages = { thread, _ in answer(thread, earlier: true) }

        let window = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 820, height: 520), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: MessagesPane(device: phone).frame(width: 820, height: 520))
        window.orderBack(nil)
        defer { window.close() }

        let watch = FreezeWatch(patience: 8)
        defer { watch.stop() }
        for step in 0..<90 {
            phone.wantedRecipient = MessageRecipient(name: nil, number: number(1 + step * 17 % 40))
            watch.note = "step \(step), conversation \(1 + step * 17 % 40)"
            try await Task.sleep(for: .milliseconds([60, 180, 330, 520, 750][step % 5]))
        }
        print("[chat] the longest wait was \(watch.longest) s")
        #expect(watch.longest < 1.5)
    }
}

/// Looks from outside how long the main thread takes to answer. A test that
/// froze could never fail, so this ends the program then.
private final class FreezeWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var isOn = true, worst = 0.0, text = ""

    nonisolated var longest: Double { lock.withLock { worst } }
    nonisolated var note: String {
        get { lock.withLock { text } }
        set { lock.withLock { text = newValue } }
    }

    nonisolated init(patience: Double) {
        Thread.detachNewThread { [self] in
            while lock.withLock({ isOn }) {
                let answered = DispatchSemaphore(value: 0), start = Date()
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + patience) == .timedOut {
                    guard lock.withLock({ isOn }) else { return }
                    fatalError("The main thread froze at \(note)")
                }
                lock.withLock { worst = max(worst, Date().timeIntervalSince(start)) }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    nonisolated func stop() { lock.withLock { isOn = false } }
}
