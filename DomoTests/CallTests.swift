//
//  CallTests.swift
//  DomoTests
//
//  What the phone does when it's asked to answer or end a call. The commands
//  run in this Mac's shell, with the two programs they need made up.
//

import Foundation
import Testing
@testable import Domo

struct CallTests {
    /// The states Android's `dumpsys telephony.registry` tells of a SIM.
    private struct SIM {
        var call = 0, ringing = 0, foreground = 0, background = 0
    }

    private func run(_ order: CallControl.Order, on sims: [SIM]?) throws -> (said: String, pressed: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-calls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appendingPathComponent("list"), keys = folder.appendingPathComponent("keys")
        let text = (sims ?? []).enumerated().map { index, sim in
            """
              Phone Id=\(index)
                mCallState=\(sim.call)
                mRingingCallState=\(sim.ringing)
                mForegroundCallState=\(sim.foreground)
                mBackgroundCallState=\(sim.background)
                mCallIncomingNumber=5551234

            """
        }.joined()
        try text.write(to: list, atomically: true, encoding: .utf8)
        try "".write(to: keys, atomically: true, encoding: .utf8)

        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", """
            dumpsys() { [ "$1" = telephony.registry ] && cat "$LIST"; }
            input() { [ "$1" = keyevent ] && echo "$2" >> "$KEYS"; }
            \(order.command)
            """]
        shell.environment = ["LIST": list.path, "KEYS": keys.path, "PATH": "/usr/bin:/bin"]
        shell.standardOutput = output
        try shell.run()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        func trimmed(_ data: Data) -> String { String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        return (shell.terminationStatus == 0 ? trimmed(said) : "failed", trimmed(try Data(contentsOf: keys)))
    }

    @Test func aRingingPhone() throws {
        // On the second of two SIMs.
        let sims = [SIM(), SIM(call: 1, ringing: 5)]
        let answer = try run(.answer, on: sims), decline = try run(.decline, on: sims), hangUp = try run(.hangUp, on: sims)
        #expect(answer.said == "done" && answer.pressed == "KEYCODE_CALL")
        #expect(decline.said == "done" && decline.pressed == "KEYCODE_ENDCALL")
        #expect(hangUp.said == "late" && hangUp.pressed.isEmpty)
    }

    @Test func aPhoneOnACall() throws {
        let sims = [SIM(call: 2, foreground: 1), SIM()]
        let answer = try run(.answer, on: sims), hangUp = try run(.hangUp, on: sims)
        #expect(answer.said == "late" && answer.pressed.isEmpty)
        #expect(hangUp.said == "done" && hangUp.pressed == "KEYCODE_ENDCALL")
    }

    /// The key for declining would end the first one.
    @Test func aSecondCall() throws {
        let sims = [SIM(call: 1, ringing: 6, foreground: 1)]
        let answer = try run(.answer, on: sims), decline = try run(.decline, on: sims)
        #expect(answer.said == "done" && answer.pressed == "KEYCODE_CALL")
        #expect(decline.said == "busy" && decline.pressed.isEmpty)
    }

    /// The same keys would open the dialer, or turn the screen off.
    @Test func nobodyCalls() throws {
        for order in CallControl.Order.allCases {
            let quiet = try run(order, on: [SIM(), SIM()]), unknown = try run(order, on: nil)
            #expect(quiet.said == "late" && quiet.pressed.isEmpty)
            #expect(unknown.said == "failed" && unknown.pressed.isEmpty)
        }
    }
}
