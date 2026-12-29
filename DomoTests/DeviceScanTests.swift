//
//  DeviceScanTests.swift
//  DomoTests
//

import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Domo

@MainActor
struct DeviceScanTests {
    @Test func countsDown() {
        let scan = DeviceScan(ask: {}, finish: { _ in }), start = Date()
        #expect(!scan.isRunning && scan.progress(at: start) == 0)
        scan.start(at: start)
        #expect(scan.seconds(at: start) == 15 && scan.seconds(at: start.addingTimeInterval(0.5)) == 15 && scan.seconds(at: start.addingTimeInterval(14.2)) == 1)
        #expect(scan.progress(at: start.addingTimeInterval(7.5)) == 0.5 && scan.progress(at: start.addingTimeInterval(99)) == 1)
        scan.stop()
        #expect(!scan.isRunning && !scan.hasEnded)
    }

    @Test func asksTwiceAndEnds() async throws {
        var asked = 0, finished: Date?
        let scan = DeviceScan(length: 0.2, ask: { asked += 1 }, finish: { finished = $0 }), start = Date()
        scan.start(at: start)
        #expect(asked == 1 && scan.isRunning)
        for _ in 0..<100 where !scan.hasEnded { try await Task.sleep(for: .milliseconds(20)) }
        #expect(asked == 2 && scan.hasEnded && !scan.isRunning && finished == start)
        scan.stop()
        #expect(!scan.hasEnded)
    }

    @Test func keepsDevicesWhereTheyAre() {
        let setup = DeviceSetup(page: .find, before: ["mine"])
        setup.note(["b"])
        setup.note(["a", "b", "c"])
        #expect(setup.found == ["b", "a", "c"])
    }

    @Test func shapesTakeTurns() {
        let kinds = Pebble.Kind.ofDevices
        // Side by side they differ, and a new search goes on with the same ones.
        #expect(Set((0..<kinds.count).map { Pebble.ofDevice($0, after: 0).kind }).count == kinds.count)
        for index in 0..<kinds.count { #expect(Pebble.ofDevice(index, after: 0).kind == Pebble.ofDevice(index, after: DeviceScan.usualLength).kind) }
        // Each has been all of them by then.
        #expect(Set(stride(from: 0, to: DeviceScan.usualLength, by: 0.1).map { Pebble.ofDevice(0, after: $0).kind }).count == kinds.count)
        for kind in Pebble.Kind.allCases {
            let bounds = Pebble(kind: kind).path(in: CGRect(x: 0, y: 0, width: 100, height: 100)).boundingRect
            #expect(bounds.minX > -4 && bounds.maxX < 104 && bounds.width > 84 && bounds.height > 84, "\(kind)")
        }
    }
}
