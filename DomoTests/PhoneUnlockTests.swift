//
//  PhoneUnlockTests.swift
//  DomoTests
//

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
}
