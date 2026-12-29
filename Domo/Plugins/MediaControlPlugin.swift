//
//  MediaControlPlugin.swift
//  Domo
//

import Foundation
import Combine

/// What the phone's media player is currently doing.
public struct NowPlaying: Sendable, Equatable {
    public var player: String = ""
    public var title: String = ""
    public var artist: String = ""
    public var album: String = ""

    /// Track length in milliseconds, 0 when unknown (live streams).
    public var length: Int = 0
    /// Playback position in milliseconds.
    public var position: Int = 0

    public var isPlaying: Bool = false
    public var volume: Int = 0

    public var canPlay: Bool = false
    public var canPause: Bool = false
    public var canGoNext: Bool = false
    public var canGoPrevious: Bool = false
    public var canSeek: Bool = false

    /// Nil when the player doesn't have it, or the phone can't tell.
    var shuffles: Bool?
    var repeats: Repeat?

    /// As KDE Connect names them.
    nonisolated enum Repeat: String, Sendable {
        case off = "None", all = "Playlist", one = "Track"

        var next: Repeat {
            switch self {
            case .off: .all
            case .all: .one
            case .one: .off
            }
        }
    }

    public var hasTrack: Bool { !title.isEmpty }
}

/// The players on one phone. Several can be there at once, and each tells about
/// itself.
struct PhonePlayers: Equatable {
    private(set) var names: [String] = []
    private var states: [String: NowPlaying] = [:]
    /// Which picture belongs to each player's track, as the phone names it.
    private var artURLs: [String: String] = [:]
    private var art: [String: Data] = [:]
    /// The one that somebody picked here.
    var picked: String?
    /// The last one that played something.
    private var latest: String?

    var current: String? {
        if let picked, states[picked] != nil { return picked }
        if let latest, states[latest] != nil { return latest }
        // Older apps don't say which player it is.
        return names.first { states[$0]?.hasTrack == true } ?? names.first { states[$0] != nil } ?? states.keys.first
    }
    var nowPlaying: NowPlaying? { current.flatMap { states[$0] } }
    var artwork: Data? { current.flatMap { art[$0] } }

    /// Players come and go with their apps.
    mutating func update(names new: [String]) {
        names = new
        states = states.filter { new.contains($0.key) }
        artURLs = artURLs.filter { new.contains($0.key) }
        art = art.filter { new.contains($0.key) }
        if let picked, !new.contains(picked) { self.picked = nil }
    }

    /// - Returns: The picture to ask for, when there's a new one.
    mutating func update(from packet: NetworkPacket) -> (player: String, url: String)? {
        let name = packet.string(for: "player") ?? current ?? ""
        var state = states[name] ?? NowPlaying()
        let wasPlaying = state.isPlaying
        state.player = name
        if let title = packet.string(for: "title") { state.title = title }
        if let artist = packet.string(for: "artist") { state.artist = artist }
        if let album = packet.string(for: "album") { state.album = album }

        if packet.body["length"] != nil { state.length = packet.int(for: "length") }
        if packet.body["pos"] != nil { state.position = packet.int(for: "pos") }
        if packet.body["volume"] != nil { state.volume = packet.int(for: "volume") }
        if packet.body["isPlaying"] != nil { state.isPlaying = packet.bool(for: "isPlaying") }

        if packet.body["canPlay"] != nil { state.canPlay = packet.bool(for: "canPlay") }
        if packet.body["canPause"] != nil { state.canPause = packet.bool(for: "canPause") }
        if packet.body["canGoNext"] != nil { state.canGoNext = packet.bool(for: "canGoNext") }
        if packet.body["canGoPrevious"] != nil { state.canGoPrevious = packet.bool(for: "canGoPrevious") }
        if packet.body["canSeek"] != nil { state.canSeek = packet.bool(for: "canSeek") }
        // A whole report without them means that the player has none.
        if packet.body["shuffle"] != nil { state.shuffles = packet.bool(for: "shuffle") } else if packet.body["title"] != nil { state.shuffles = nil }
        if let mode = packet.string(for: "loopStatus") { state.repeats = NowPlaying.Repeat(rawValue: mode) } else if packet.body["title"] != nil { state.repeats = nil }
        states[name] = state

        if state.isPlaying, !wasPlaying {
            latest = name
            // Another one was started on the phone since.
            if picked != name { picked = nil }
        }

        guard let url = packet.string(for: "albumArtUrl"), url != artURLs[name] else { return nil }
        artURLs[name] = url
        art[name] = nil
        return url.isEmpty ? nil : (name, url)
    }

    /// Pictures of tracks that are over come too late.
    mutating func receive(_ picture: Data, url: String?, of player: String?) {
        guard let name = player ?? current, let url, artURLs[name] == url else { return }
        art[name] = picture
    }
}

/// Controls the phone's media player (upstream's `mprisremote`).
///
/// Commands go out as `kdeconnect.mpris.request`; state comes back as
/// `kdeconnect.mpris`. Album art, when offered, arrives as a separate payload
/// flagged by `transferringAlbumArt`.
public final class MediaControlPlugin: ObservableObject, DomoPlugin, @unchecked Sendable {

    public let supportedPacketTypes = ["kdeconnect.mpris"]

    /// By device.
    @Published private(set) var phones: [String: PhonePlayers] = [:]

    public init() {}

    func nowPlaying(on deviceId: String) -> NowPlaying? { phones[deviceId]?.nowPlaying }

    public func onConnected(connection: DeviceConnection) {
        requestState(connection: connection)
    }

    public func onDisconnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        phones[deviceId] = nil
    }

    public func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard packet.type == "kdeconnect.mpris", !packet.bool(for: "transferringAlbumArt"),
              let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        var phone = phones[deviceId] ?? PhonePlayers()
        if packet.body["playerList"] != nil {
            let names = packet.stringArray(for: "playerList")
            phone.update(names: names)
            phones[deviceId] = phone
            // The phone tells about a player only when asked for it by name, or
            // when something changes.
            for name in names {
                connection.send(packet: NetworkPacket(type: "kdeconnect.mpris.request",
                                                      body: ["player": name, "requestNowPlaying": true, "requestVolume": true]))
            }
            return
        }
        let wanted = phone.update(from: packet)
        if phone != phones[deviceId] { phones[deviceId] = phone }
        if let wanted {
            connection.send(packet: NetworkPacket(type: "kdeconnect.mpris.request", body: ["player": wanted.player, "albumArtUrl": wanted.url]))
        }
    }

    public func handlePayload(connection: DeviceConnection, packet: NetworkPacket, fileURL: URL) {
        guard packet.type == "kdeconnect.mpris",
              let deviceId = connection.peerDeviceInfo?.deviceId,
              packet.bool(for: "transferringAlbumArt"),
              let data = try? Data(contentsOf: fileURL) else { return }
        phones[deviceId]?.receive(data, url: packet.string(for: "albumArtUrl"), of: packet.string(for: "player"))
    }

    func pick(_ player: String, deviceId: String) { phones[deviceId]?.picked = player }

    // MARK: - Commands

    public func requestState(connection: DeviceConnection) {
        connection.send(packet: NetworkPacket(type: "kdeconnect.mpris.request", body: ["requestPlayerList": true]))
    }

    /// Sends a transport action: Play, Pause, PlayPause, Next or Previous.
    public func sendAction(_ action: String, connection: DeviceConnection) { send(["action": action], to: connection) }

    public func setVolume(_ volume: Int, connection: DeviceConnection) { send(["setVolume": max(0, min(100, volume))], to: connection) }

    public func seek(offsetMilliseconds: Int, connection: DeviceConnection) { send(["Seek": offsetMilliseconds], to: connection) }

    func setShuffle(_ shuffles: Bool, connection: DeviceConnection) { send(["setShuffle": shuffles], to: connection) }
    func setRepeat(_ mode: NowPlaying.Repeat, connection: DeviceConnection) { send(["setLoopStatus": mode.rawValue], to: connection) }

    private func send(_ request: [String: Any], to connection: DeviceConnection) {
        var body = request
        if let player = connection.peerDeviceInfo.flatMap({ nowPlaying(on: $0.deviceId) })?.player, !player.isEmpty { body["player"] = player }
        connection.send(packet: NetworkPacket(type: "kdeconnect.mpris.request", body: body))
    }
}
