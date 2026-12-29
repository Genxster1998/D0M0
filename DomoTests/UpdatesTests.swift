import Foundation
import Testing
@testable import Domo

struct UpdatesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func looksOnceADay() {
        #expect(Updates.isDue(isAutomatic: nil, last: nil, now: now))
        #expect(!Updates.isDue(isAutomatic: true, last: now.addingTimeInterval(-3600), now: now))
        #expect(Updates.isDue(isAutomatic: true, last: now.addingTimeInterval(-Updates.pause), now: now))
    }

    @Test func neverWhenTurnedOff() {
        #expect(!Updates.isDue(isAutomatic: false, last: nil, now: now))
    }

    /// The Mac's clock was wrong, or was set back.
    @Test func aCheckInTheFutureDoesNotCount() {
        #expect(Updates.isDue(isAutomatic: true, last: now.addingTimeInterval(3600), now: now))
    }
}
