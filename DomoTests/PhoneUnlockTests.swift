//
//  PhoneUnlockTests.swift
//  DomoTests
//

import Combine
import CryptoKit
import Foundation
import LocalAuthentication
import Testing
@testable import Domo

@MainActor
struct PhoneUnlockTests {
    @Test func knowsWhatTheButtonDoes() {
        #expect(LockToggle(isLocked: true, isAwake: false, canUnlock: true) == .unlock)
        #expect(LockToggle(isLocked: true, isAwake: true, canUnlock: true) == .unlock)
        #expect(LockToggle(isLocked: false, isAwake: false, canUnlock: true) == .wake)
        #expect(LockToggle(isLocked: false, isAwake: true, canUnlock: true) == .lock)
        // Nobody keeps it up to date, or nobody can open it.
        #expect(LockToggle(isLocked: true, isAwake: nil, canUnlock: true) == .lock)
        #expect(LockToggle(isLocked: true, isAwake: false, canUnlock: false) == .lock)
    }

    @Test func understandsThePhone() {
        #expect(PhoneUnlockSteps.isLocked("something else\ndeviceLocked=1\r\n") == true)
        #expect(PhoneUnlockSteps.isLocked("deviceLocked=0\n") == false)
        #expect(PhoneUnlockSteps.isLocked("") == nil)
        #expect(PhoneUnlockSteps.isRight("typed\ndeviceLocked=0\n"))
        #expect(!PhoneUnlockSteps.isRight("deviceLocked=0\n") && !PhoneUnlockSteps.isRight("typed\ndeviceLocked=1\n"))
        #expect(PhoneUnlockSteps.canType("2580") && PhoneUnlockSteps.canType("a b$'\"\\"))
        #expect(!PhoneUnlockSteps.canType("") && !PhoneUnlockSteps.canType("50%s") && !PhoneUnlockSteps.canType("Größe"))
    }

    @Test(.enabled(if: SecureEnclave.isAvailable)) func givesNothingWithoutTouchID() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let safe = PhoneCodeSafe(folder: folder)
        #expect(!safe.hasCode(for: "phone"))
        try safe.save("made up 1234", for: "phone")
        #expect(safe.hasCode(for: "phone") && !safe.hasCode(for: "other"))
        let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        #expect(try !String(decoding: Data(contentsOf: file), as: UTF8.self).contains("1234"))

        let context = LAContext()
        context.interactionNotAllowed = true
        #expect(throws: (any Error).self) { try safe.code(for: "phone", with: context) }
        safe.forget("phone")
        #expect(!safe.hasCode(for: "phone"))
    }

    // MARK: - From the question to the open phone

    private func safe() -> PhoneCodeSafe {
        PhoneCodeSafe(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    @Test func savesOnlyTheRightOne() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link(), safe = safe()
        defer { try? FileManager.default.removeItem(at: safe.folder) }
        bench.phone.pin = "2580"
        var shown: UnlockAttempt?
        let unlocker = PhoneUnlocker(safe: safe) { $0.isShown = true; shown = $0 }
        unlocker.unlock(link, deviceId: "phone", isLocked: true)
        try #require(await eventually { shown != nil })
        let attempt = try #require(shown)
        attempt.saves = true

        attempt.type()
        attempt.submit("1111")
        #expect(attempt.phase == .checking)
        // Return and the button are one click.
        attempt.submit("1111")
        try #require(await eventually { attempt.refusals == 1 })
        #expect(attempt.phase == .asking && attempt.problem != nil)
        #expect(!safe.hasCode(for: "phone") && unlocker.busy.contains("phone"))

        // Never gets as far as the phone.
        attempt.submit("Größe")
        try #require(await eventually { attempt.refusals == 2 })
        attempt.submit("2580")
        try #require(await eventually { attempt.phase == .open })
        #expect(bench.phone.typed == ["1111", "2580"] && attempt.problem == nil)
        #expect(safe.hasCode(for: "phone") == PhoneCodeSafe.isAvailable)
        try #require(await eventually { unlocker.busy.isEmpty })
    }

    @Test func endsWithItsWindow() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link()
        bench.phone.pin = "2580"
        var shown: UnlockAttempt?
        let unlocker = PhoneUnlocker(safe: safe()) { $0.isShown = true; shown = $0 }
        unlocker.unlock(link, deviceId: "phone")
        try #require(await eventually { shown != nil })
        shown?.close()
        try #require(await eventually { unlocker.busy.isEmpty })
        #expect(bench.phone.typed.isEmpty && shown?.phase == .closed)

        // Open by the time it's awake: nothing to type, and nothing to save.
        bench.phone.pin = nil
        shown = nil
        unlocker.unlock(link, deviceId: "phone", isLocked: true)
        try #require(await eventually { shown?.phase == .open })
        #expect(bench.phone.typed.isEmpty)
        shown = nil
        try #require(await eventually { unlocker.busy.isEmpty })
        unlocker.unlock(link, deviceId: "phone")
        try #require(await eventually { unlocker.busy.isEmpty })
        #expect(shown == nil)
    }

    /// A click is never without an answer.
    @Test func saysThatItCannotReachThePhone() async throws {
        let link = PhoneLink(known: KnownPhone(id: "s", name: "Phone", model: "Phone", deviceId: "nobody", usesShizuku: true), center: PhoneLinkCenter(shizukuFirst: 60))
        #expect(!link.takesCommands)
        var shown: UnlockAttempt?
        let unlocker = PhoneUnlocker(safe: safe()) { $0.isShown = true; shown = $0 }
        unlocker.unlock(link, deviceId: "nobody", isLocked: true)
        try #require(await eventually { shown?.phase == .checking })
        for _ in 0..<100 where shown?.phase == .checking { try await Task.sleep(for: .milliseconds(100)) }
        #expect(shown?.phase == .failed && shown?.problem?.contains("Shizuku") == true)
        try #require(await eventually { unlocker.busy.isEmpty })
    }

    /// By its owner's finger, for example, or faster than adb tells.
    @Test func believesThePhone() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn("A1B2C3D4E5F", usb: true)
        let link = try await bench.link()
        bench.phone.pin = "2580"
        let locks = CurrentValueSubject<[String: Bool], Never>(["phone": true, "other": false])
        var shown: UnlockAttempt?
        let unlocker = PhoneUnlocker(safe: safe(), locks: locks.eraseToAnyPublisher()) { $0.isShown = true; shown = $0 }
        unlocker.unlock(link, deviceId: "phone", isLocked: true)
        try #require(await eventually { shown != nil })
        // Another phone's news.
        locks.value["other"] = true
        locks.value["other"] = false
        try await Task.sleep(for: .milliseconds(200))
        #expect(shown?.phase == .asking)
        locks.value["phone"] = false
        try #require(await eventually { shown?.phase == .open && unlocker.busy.isEmpty })
        #expect(bench.phone.typed.isEmpty)
    }
}
