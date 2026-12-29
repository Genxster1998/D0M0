//
//  SwipeAndAppMenuTests.swift
//  DomoTests
//

import CoreGraphics
import Testing
@testable import Domo

@MainActor
struct SwipeAndAppMenuTests {
    @Test func onlySidewaysCounts() {
        var swipe = Swipe()
        for _ in 0..<20 { swipe.move(x: 1, y: 6) }
        #expect(swipe.course == .upright && !swipe.isEnough(for: 300))
        swipe = Swipe()
        swipe.move(x: 1, y: 1)
        #expect(swipe.course == .undecided)
        for _ in 0..<20 { swipe.move(x: -6, y: 1) }
        #expect(swipe.course == .sideways && swipe.isEnough(for: 300))
    }

    @Test func aShortSwipeNeedsAFlick() {
        var slow = Swipe(), flick = Swipe(), back = Swipe()
        for _ in 0..<20 { slow.move(x: 2, y: 0) }
        for _ in 0..<2 { flick.move(x: 20, y: 0) }
        for step in [40, 40, -15] { back.move(x: CGFloat(step), y: 0) }
        #expect(!slow.isEnough(for: 300) && flick.isEnough(for: 300) && !back.isEnough(for: 300))
    }

    @Test func anAppsPageInTheSettings() {
        let app = PhoneApp(package: "com.example.notes", activity: "", name: "Notes")
        #expect(AppPlace.details(of: app).command(in: "com.android.settings", on: 4)
            == "am start --display 4 -p com.android.settings -a android.settings.APPLICATION_DETAILS_SETTINGS -d 'package:com.example.notes' -f 0x10008000")
    }

    @Test func whatMayBeUninstalled() {
        #expect(PhoneApp.packages(in: "package:com.example.a\r\npackage:com.example.b\n\nWarning: x\n") == ["com.example.a", "com.example.b"])
        #expect(PhoneApp.whyItStays("Notes", said: "Failure [DELETE_FAILED_DEVICE_POLICY_MANAGER]").contains("device admin"))
        #expect(PhoneApp.whyItStays("Notes", said: "Failure [not installed for 0]").contains("isn't on the phone"))
    }
}
