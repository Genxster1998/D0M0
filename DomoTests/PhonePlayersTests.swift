//
//  PhonePlayersTests.swift
//  DomoTests
//

import Foundation
import Testing
@testable import Domo

@MainActor
struct PhonePlayersTests {
    private func report(_ player: String, _ title: String, plays: Bool, more: [String: Any] = [:]) -> NetworkPacket {
        var body: [String: Any] = ["player": player, "title": title, "isPlaying": plays, "volume": 40]
        body.merge(more) { $1 }
        return NetworkPacket(type: "kdeconnect.mpris", body: body)
    }

    @Test func eachPlayerForItself() {
        var phone = PhonePlayers()
        phone.update(names: ["Music", "Podcasts"])
        #expect(phone.nowPlaying == nil)
        let none = phone.update(from: report("Music", "Song", plays: true, more: ["shuffle": true, "loopStatus": "Track"]))
        #expect(none == nil && phone.current == "Music" && phone.nowPlaying?.shuffles == true && phone.nowPlaying?.repeats == .one)
        // One that's paused doesn't push itself to the front.
        _ = phone.update(from: report("Podcasts", "Episode", plays: false))
        #expect(phone.nowPlaying?.title == "Song")
        phone.picked = "Podcasts"
        #expect(phone.nowPlaying?.title == "Episode" && phone.nowPlaying?.shuffles == nil && phone.nowPlaying?.repeats == nil)
        // Until another one is started on the phone.
        _ = phone.update(from: report("Music", "Song", plays: false))
        #expect(phone.current == "Podcasts")
        _ = phone.update(from: report("Music", "Next Song", plays: true))
        #expect(phone.nowPlaying?.title == "Next Song" && phone.nowPlaying?.shuffles == nil)
        phone.update(names: ["Podcasts"])
        #expect(phone.nowPlaying?.title == "Episode")
        phone.update(names: [])
        #expect(phone.nowPlaying == nil)
    }

    @Test func picturesBelongToTheirTrack() {
        var phone = PhonePlayers()
        phone.update(names: ["Music", "Podcasts"])
        let first = phone.update(from: report("Music", "Song", plays: true, more: ["albumArtUrl": "one"]))
        #expect(first?.player == "Music" && first?.url == "one")
        let again = phone.update(from: report("Music", "Song", plays: true, more: ["albumArtUrl": "one"]))
        #expect(again == nil)
        phone.receive(Data([1]), url: "one", of: "Podcasts")
        #expect(phone.artwork == nil)
        phone.receive(Data([1]), url: "one", of: "Music")
        #expect(phone.artwork == Data([1]))
        _ = phone.update(from: report("Music", "Next Song", plays: true, more: ["albumArtUrl": "two"]))
        phone.receive(Data([1]), url: "one", of: "Music")
        #expect(phone.artwork == nil)
    }
}
