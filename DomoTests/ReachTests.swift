//
//  ReachTests.swift
//  DomoTests
//
//  adb is only connected while something needs the phone: a call, a search, a
//  view that can be seen. None of them can count on it being there already.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Domo

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct ReachTests {
    private let usb = "A1B2C3D4E5F"

    /// A phone that was here before and isn't connected any more. It answers at
    /// a port of this Mac, but doesn't let adb in yet.
    private func phone(of bench: Bench) async throws -> PhoneLink {
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link()
        bench.phone.unplug(usb)
        try #require(await eventually { !link.isOnline })
        link.known.hosts = [PhoneHost(ip: "127.0.0.1", port: Int(bench.phone.port), kind: .local)]
        return link
    }

    private func letIn(_ bench: Bench) { bench.phone.reachable = ["127.0.0.1:\(bench.phone.port)"] }

    @Test func findsOutWhetherItIsWithinReach() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let link = try await phone(of: bench)
        // Nobody has looked for it, so it may well be.
        #expect(link.isWithinReach && !link.isInUse)
        var isThere = await link.connects(within: 1.5)
        #expect(!isThere && !link.isWithinReach && !link.isInUse)
        // Another network is another chance.
        link.checkNow()
        #expect(link.isWithinReach)
        letIn(bench)
        isThere = await link.connects(within: 10)
        #expect(isThere && link.isWithinReach && !link.isInUse)
        // One with no address can only be plugged in.
        bench.phone.unplug("127.0.0.1:\(bench.phone.port)")
        try #require(await eventually { !link.isOnline })
        link.known.hosts = []
        #expect(!link.isWithinReach)
    }

    /// Nothing was connected when the phone began to ring, and somebody was
    /// quick to answer.
    @Test func answersWhileItConnects() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let link = try await phone(of: bench), device = "reach-test"
        bench.phone.callAnswers = [.answer: "done"]
        letIn(bench)
        CallControl.callStarted(on: device, over: link)
        let outcome = await CallControl.send(.answer, to: device, over: link)
        #expect(outcome == .done && link.isInUse)
        // It stops ringing, and then somebody talks.
        CallControl.callEnded(on: device, grace: 0.4)
        CallControl.callStarted(on: device, over: link)
        try await Task.sleep(for: .milliseconds(800))
        #expect(link.isInUse)
        CallControl.callEnded(on: device, grace: 0.1)
        try #require(await eventually { !link.isInUse })
        #expect(link.isOnline)
    }

    @Test func searchesOnceItIsConnected() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.answers = [("content://sms", "Row: 0 thread_id=9, address=+14155550134, date=50000, type=2, body=An old calendar\n")]
        let link = try await phone(of: bench), scope = SearchScope(device: nil, link: link), search = PanelSearch("cal")
        await search.lookThroughMessages(in: scope)
        #expect(search.isAsking && search.messages.isEmpty)
        let before = search.question(in: scope)
        #expect(before.nearness == .connecting)
        letIn(bench)
        let isThere = await link.connects(within: 10)
        try #require(isThere)
        // That starts it over in the panel.
        #expect(search.question(in: scope) != before)
        await search.lookThroughMessages(in: scope)
        #expect(!search.isAsking && search.messages.map(\.body) == ["An old calendar"])
    }

    /// What was read over the old connection isn't what the new one reads.
    @Test func startsAnewAfterItWasForgotten() async throws {
        let bench = try Bench(), mirrors = MirrorCenter.shared
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let old = try await bench.link(), directory = mirrors.directory(for: old)
        #expect(mirrors.directory(for: old) === directory)
        bench.center.forget(old)
        #expect(bench.center.phones.isEmpty)
        // It's back as soon as adb tells anything new.
        bench.phone.plugIn("192.168.1.20:5555")
        let new = try await bench.link()
        #expect(new !== old && new.id == old.id && mirrors.directory(for: new) !== directory)
    }

    /// SwiftUI keeps the views of some windows after they were closed.
    @Test func viewsNeedItWhileTheyAreSeen() async throws {
        let bench = try Bench()
        defer { bench.close() }
        let link = try await phone(of: bench)
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 220, height: 120), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Other tests have windows too.
        window.level = .floating
        window.contentView = NSHostingView(rootView: Text("Here").frame(width: 220, height: 120).keepsConnected(link))
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!link.isInUse)
        for close in [{ window.orderOut(nil) }, { window.close() }] {
            window.orderFrontRegardless()
            try #require(await eventually(within: 6) { link.isInUse }, "nothing needs it")
            close()
            try #require(await eventually(within: 6) { !link.isInUse }, "it's still needed")
        }
    }
}
