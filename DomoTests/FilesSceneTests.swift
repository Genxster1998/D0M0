//
//  FilesSceneTests.swift
//  DomoTests
//

import SwiftUI
import Testing
@testable import Domo

struct FilesSceneTests {
    @Test func readsOutlines() {
        let path = FilesArt.outline("M0 -20H50V60L0 60Z M5 5Q6 6 7 7C8 8 9 9 6 6")
        #expect(path.contains(CGPoint(x: 30, y: 45)))
        #expect(path.currentPoint == CGPoint(x: 6, y: 6))
        #expect(path.boundingRect.minY == -20)
    }

    @Test func jointsKeepTheirLengths() {
        let start = CGPoint(x: 10, y: 10), end = CGPoint(x: 90, y: 70)
        let joint = FilesArt.joint(from: start, to: end, lengths: (80, 60), side: 1)
        #expect(abs(hypot(joint.x - start.x, joint.y - start.y) - 80) < 0.001)
        #expect(abs(hypot(joint.x - end.x, joint.y - end.y) - 60) < 0.001)
        #expect(FilesArt.joint(from: start, to: CGPoint(x: 900, y: 10), lengths: (80, 60), side: 1).y == 10)
    }

    @Test func endsWithAHandshake() {
        let start = FilesPose(at: 0), end = FilesPose(at: 60)
        #expect(start.away > 600 && start.handshake == 0 && !start.isFiled)
        #expect(end.away == 0 && end.handshake == 1 && end.isFiled)
        #expect(abs(end.phoneHand.y - 472) < 0.5 && end.phoneHand.y == end.macHand.y)
    }

    @Test func nothingJumps() {
        var last = FilesPose(at: 0)
        for frame in 1...Int(FilesPose.end * 60) {
            let pose = FilesPose(at: Double(frame) / 60)
            #expect(abs(pose.away - last.away) < 12)
            for (now, before) in [(pose.phoneHand, last.phoneHand), (pose.macHand, last.macHand), (pose.sheet, last.sheet)] {
                #expect(hypot(now.x - before.x, now.y - before.y) < 14)
            }
            last = pose
        }
    }
}
