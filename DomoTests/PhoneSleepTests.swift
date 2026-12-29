//
//  PhoneSleepTests.swift
//  DomoTests
//
//  App windows on a phone whose displays are all off while it sleeps: when it
//  is woken, whether its own screen stays dark, and when it may sleep again.
//

import CoreGraphics
import Foundation
import Testing
@testable import Domo

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PhoneSleepTests {
    private func bench() async throws -> (Bench, PhoneLink) {
        let bench = try Bench()
        bench.phone.facts += "\n@@sleep\n separate_timeouts:      true (def:true)\n"
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link()
        #expect(link.facts?.appsNeedPhoneAwake == true)
        link.waker.grace = 0.4
        link.waker.patience = 1.2
        return (bench, link)
    }

    /// An app in a window, on a phone that was asleep.
    private func openedAsleep() async throws -> (Bench, PhoneLink, MirrorSession) {
        let (bench, link) = try await bench()
        bench.phone.fallAsleep()
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive })
        try #require(await eventually { bench.phone.isAwake && !bench.phone.isLit && link.waker.isHolding && !link.waker.isAsleep })
        return (bench, link, session)
    }

    @Test func wakesThePhoneInTheDark() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        #expect(bench.phone.helperOptions?["cleanup"] == "false")
        #expect(bench.phone.helperOptions?["keep_active"] == "true")
        // That would keep the phone's own screen on for as long as the window is open.
        #expect(bench.phone.appOptions?["keep_active"] == "false")

        session.finish()
        try #require(await eventually { !bench.phone.isAwake })
        try #require(await eventually { bench.phone.runningServers == 0 && !link.isInUse })
        #expect(bench.phone.stacks.isEmpty)
    }

    /// Quitting doesn't wait for another window to open.
    @Test func sleepsRightAwayWhenDomoQuits() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        link.waker.grace = 60
        session.finish()
        await session.finished()
        await link.waker.finish()
        #expect(!bench.phone.isAwake)
        #expect(!link.isInUse)
    }

    @Test func leavesAPhoneInUseAlone() async throws {
        let (bench, link) = try await bench()
        defer { bench.close() }
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive })
        try await Task.sleep(for: .seconds(0.5))
        #expect(bench.phone.isLit)
        #expect(bench.phone.runningServers == 1)
        session.finish()
        try #require(await eventually { !link.isInUse })
        #expect(bench.phone.isLit)
    }

    /// The phone was put down, and its time is up.
    @Test func goesOnWhenThePhoneFallsAsleep() async throws {
        let (bench, link) = try await bench()
        defer { bench.close() }
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { session.isLive })
        try await Task.sleep(for: .seconds(0.3))
        bench.phone.fallAsleep()
        try #require(await eventually(within: 6) { bench.phone.isAwake && !bench.phone.isLit })
        session.stop()
        try #require(await eventually { !link.isInUse })
    }

    /// The first press puts a dark phone to sleep, the second lights it up.
    @Test func givesThePhoneToItsOwner() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        bench.phone.pressPowerButton()
        #expect(!bench.phone.isAwake)
        try await Task.sleep(for: .seconds(0.4))
        #expect(!bench.phone.isAwake)
        bench.phone.pressPowerButton()
        try #require(await eventually { !link.waker.isHolding && !link.waker.isAsleep })
        try await Task.sleep(for: .seconds(0.5))
        #expect(bench.phone.isLit)
        session.finish()
        try #require(await eventually { !link.isInUse })
        #expect(bench.phone.isLit)
    }

    @Test func wakesAgainAfterASinglePress() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        bench.phone.pressPowerButton()
        try #require(await eventually { link.waker.isAsleep })
        try #require(await eventually(within: 6) { bench.phone.isAwake && !bench.phone.isLit && !link.waker.isAsleep })

        // A click in the window says that nobody is about to pick it up.
        link.waker.patience = 40
        bench.phone.pressPowerButton()
        try #require(await eventually { link.waker.isAsleep })
        try await Task.sleep(for: .seconds(0.3))
        #expect(!bench.phone.isAwake)
        session.press(.enter)
        try #require(await eventually(within: 6) { bench.phone.isAwake && !bench.phone.isLit })
        session.stop()
    }

    @Test func letsThePhoneSleepWhileNobodyLooks() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        session.isVisible = false
        try #require(await eventually { !link.waker.isHolding })
        // Not right away: the app may be back in a second.
        #expect(bench.phone.isAwake && !bench.phone.isLit)
        bench.phone.fallAsleep()
        try await Task.sleep(for: .seconds(0.5))
        #expect(!bench.phone.isAwake)
        session.isVisible = true
        try #require(await eventually { bench.phone.isAwake && !bench.phone.isLit && link.waker.isHolding })
        session.stop()
    }

    @Test func lightsUpForACall() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        link.waker.lightUp()
        try #require(await eventually { bench.phone.isLit && bench.phone.runningServers == 1 })
        try await Task.sleep(for: .seconds(0.4))
        #expect(bench.phone.isLit && session.isLive)
        session.finish()
        try #require(await eventually { !link.isInUse })
        #expect(bench.phone.isAwake)
    }

    /// The button in an app's window is for the phone's own screen only.
    @Test func powerButtonLeavesTheAppRunning() async throws {
        let (bench, link, session) = try await openedAsleep()
        defer { bench.close() }
        session.pressPower()
        try #require(await eventually { bench.phone.isLit && !link.waker.isHolding })
        try await Task.sleep(for: .seconds(0.3))
        session.pressPower()
        try #require(await eventually { bench.phone.isAwake && !bench.phone.isLit && link.waker.isHolding })
        #expect(session.isLive)
        session.finish()
        try #require(await eventually { !bench.phone.isAwake && !link.isInUse })
    }

    /// Mirroring the screen wakes the phone, and undoes that at the end.
    @Test(arguments: [true, false])
    func theScreenPutsThingsBack(wasAsleep: Bool) async throws {
        let (bench, link) = try await bench()
        defer { bench.close() }
        if wasAsleep { bench.phone.fallAsleep() }
        let session = bench.session(.screen, on: link)
        session.start()
        try #require(await eventually { session.isLive })
        #expect(bench.phone.isAwake)
        session.setPhoneScreen(on: false)
        try #require(await eventually { !bench.phone.isLit })
        session.finish()
        try #require(await eventually { !link.isInUse && bench.phone.runningServers == 0 })
        #expect(bench.phone.isAwake == !wasAsleep)
        #expect(bench.phone.isLit == !wasAsleep)
    }

    @Test func givesUpWithoutAPicture() async throws {
        let (bench, link) = try await bench()
        defer { bench.close() }
        bench.phone.isBlank = true
        let session = bench.session(.app(Bench.app), on: link)
        session.patience = 0.3
        session.start()
        try #require(await eventually(within: 25) { session.phase == .failed("The phone sent no picture.") })
        try #require(await eventually { !link.isInUse })
    }

    /// The window was closed before anything showed in it.
    @Test func closesAnAppWithoutAPicture() async throws {
        let (bench, link) = try await bench()
        defer { bench.close() }
        bench.phone.isBlank = true
        let session = bench.session(.app(Bench.app), on: link)
        session.start()
        try #require(await eventually { !bench.phone.stacks.isEmpty })
        session.finish()
        try #require(await eventually { !link.isInUse && bench.phone.runningServers == 0 })
        #expect(bench.phone.stacks.isEmpty)
    }
}
