//
//  PanelButtonTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

struct PanelButtonTests {
    @Test func aLongNameGetsItsRoom() {
        #expect(FairRow.widths(of: [30, 20, 52, 25, 30], in: 224) == [43, 43, 52, 43, 43])
        #expect(FairRow.widths(of: [30, 20, 30], in: 224).allSatisfy { abs($0 - 224.0 / 3) < 0.01 })
        // Too little for all of them, or nothing at all.
        #expect(FairRow.widths(of: [80, 90], in: 100) == [50, 50] && FairRow.widths(of: [], in: 100).isEmpty)
    }

    @Test func fiveAtMostAndAlwaysInOrder() {
        let usual = PanelButton.usual
        #expect(PanelButton.chosen(in: usual) == [.screen, .ring, .clipboard, .files, .lock])
        // The row is full.
        #expect(PanelButton.toggled(.photo, in: usual) == usual)
        let four = PanelButton.toggled(.ring, in: usual)
        let withPhoto = PanelButton.toggled(.photo, in: four)
        #expect(PanelButton.chosen(in: withPhoto) == [.screen, .clipboard, .files, .lock, .photo])
        // Back again, it's where it was.
        let back = PanelButton.toggled(.ring, in: PanelButton.toggled(.photo, in: withPhoto))
        #expect(back == usual)
    }

    @Test func oddThingsStored() {
        // None at all is a choice, too.
        #expect(PanelButton.chosen(in: "").isEmpty)
        #expect(PanelButton.chosen(in: "photo,unknown,screen,photo") == [.screen, .photo])
        #expect(PanelButton.chosen(in: PanelButton.store(PanelButton.allCases)).count == PanelButton.most)
    }
}
