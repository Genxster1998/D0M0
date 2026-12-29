//
//  QuietSyncTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

struct QuietSyncTests {
    @Test func looksLessOftenWhenNothingIsExpected() {
        let now = Date()
        #expect(DomoService.tailscalePause(missing: [now.addingTimeInterval(-60), .distantPast], now: now) == 0)
        #expect(DomoService.tailscalePause(missing: [.distantPast], now: now) > 200)
        #expect(DomoService.tailscalePause(missing: [], now: now) > 500)
        #expect(ClipboardPlugin.pause(idleFor: 1, isWatched: true) == 0.5)
        #expect(ClipboardPlugin.pause(idleFor: 60, isWatched: true) == 2)
        #expect(ClipboardPlugin.pause(idleFor: 1, isWatched: false) > 2)
    }

    @Test func bothFollowEachOther() {
        var quiet = QuietSteps()
        // Phones that connect change nothing, whatever they say.
        let first = quiet.phoneChanged("a", to: true), other = quiet.phoneChanged("b", to: false)
        #expect(first.isEmpty && other.isEmpty && quiet.mac == nil)
        // Somebody turns it off on one. The other is quiet already.
        let off = quiet.phoneChanged("a", to: false)
        #expect(off == [.mac(false)])
        // The Mac's own change goes to both, and their answers go nowhere.
        let on = quiet.macChanged(to: true)
        #expect(on == [.phone("a", true), .phone("b", true)])
        let answerA = quiet.phoneChanged("a", to: true), answerB = quiet.phoneChanged("b", to: true), again = quiet.macChanged(to: true)
        #expect(answerA.isEmpty && answerB.isEmpty && again.isEmpty)
        // One phone's change reaches the Mac and the other phone.
        let everywhere = quiet.phoneChanged("b", to: false)
        #expect(everywhere == [.mac(false), .phone("a", false)])
        quiet.phoneLeft("a")
        let alone = quiet.macChanged(to: true)
        #expect(alone == [.phone("b", true)])
    }

    @Test func linksOfTheAutomations() throws {
        let on = try #require(URL(string: QuietSync.linkOn)), off = try #require(URL(string: QuietSync.linkOff))
        let nonsense = try #require(URL(string: "domo://quiet/maybe"))
        #expect(DomoLink(on) == .quiet(true) && DomoLink(off) == .quiet(false) && DomoLink(nonsense) == nil)
    }
}
