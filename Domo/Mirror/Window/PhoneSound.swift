//
//  PhoneSound.swift
//  Domo
//
//  The phone's sound on this Mac, once for all of a phone's windows: Android
//  mixes what its apps play, so there is only one stream to take.
//

import Foundation
import Observation

@Observable
final class PhoneSound {
    private(set) var isPlaying = false
    private(set) var problem: String?
    /// Recordings of this phone's windows.
    @ObservationIgnored let listeners = SoundListeners()

    @ObservationIgnored private let link: PhoneLink
    @ObservationIgnored private let client: ADBClient
    @ObservationIgnored private let settings: MirrorSettings
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var server: ScrcpyServer?
    @ObservationIgnored private var player: SoundPlayer?
    @ObservationIgnored private var isNeeded = false
    /// What plays now, or is about to.
    @ObservationIgnored private var used: Wish?

    nonisolated private enum Ending: Sendable {
        case unsupported, stopped
    }

    /// The sound to ask for, and how many seconds of it to collect before
    /// playing any.
    nonisolated struct Wish: Equatable, Sendable {
        var sound: ScrcpyOptions.Sound
        var extra: [String]
        var delay: Double

        init(_ tuning: MirrorTuning, isSlow: Bool, alsoOnPhone: Bool) {
            sound = tuning.sound(isSlow: isSlow, alsoOnPhone: alsoOnPhone)
            extra = tuning.extraArguments(forSound: true)
            delay = tuning.soundDelay.map { min(max($0, 10), 600) / 1000 } ?? Self.usualDelay(isSlow: isSlow)
        }

        static func usualDelay(isSlow: Bool) -> Double { isSlow ? 0.16 : 0.06 }
    }

    init(link: PhoneLink, client: ADBClient, settings: MirrorSettings) {
        self.link = link
        self.client = client
        self.settings = settings
    }

    /// Something was heard in the last few seconds.
    var isHeard: Bool { isPlaying && (player?.ring.isHeard ?? false) }

    /// Brings the sound in line with the windows that are open.
    func update(isNeeded: Bool) {
        self.isNeeded = isNeeded
        if isNeeded, settings.sound != .phone {
            if task == nil { start() }
        } else {
            stop()
        }
    }

    /// The same for the settings, which may ask for another kind of sound.
    func takeUpSettings() {
        if let used, let route = link.route, used != wish(on: route) { stop() }
        update(isNeeded: isNeeded)
    }

    private func wish(on route: PhoneRoute) -> Wish {
        Wish(settings.tuning, isSlow: route.network == .tailscale, alsoOnPhone: settings.sound == .both)
    }

    private func start() {
        problem = nil
        link.hold()
        task = Task { await keepRunning() }
    }

    private func stop() {
        guard let task else { return }
        self.task = nil
        task.cancel()
        server?.stop()
        server = nil
        player?.stop()
        player = nil
        used = nil
        isPlaying = false
        link.release()
    }

    private func keepRunning() async {
        var pause = 0.5
        while !Task.isCancelled {
            guard let route = await link.nextRoute() else { return }
            let wish = self.wish(on: route)
            used = wish
            var options = ScrcpyOptions()
            options.video = nil
            options.staysActive = false
            options.sound = wish.sound
            options.extra = wish.extra
            let request = options
            let client = self.client
            if let server = try? await Background.run({ try ScrcpyServer.start(request, on: route.serial, adb: client) }) {
                guard !Task.isCancelled else { return server.stop() }
                let player = SoundPlayer(delay: wish.delay)
                (self.server, self.player) = (server, player)
                player.start()
                isPlaying = true
                let ending = await Self.play(server, into: player.ring, and: listeners)
                guard !Task.isCancelled else { return }
                player.stop()
                server.stop()
                isPlaying = false
                if ending == .unsupported {
                    problem = "This phone doesn't let this sound be captured. It takes Android 11 or later."
                    return
                }
                pause = 0.5
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(pause))
            pause = min(pause * 2, 10)
        }
    }

    /// Runs until the stream ends.
    private nonisolated static func play(_ server: ScrcpyServer, into ring: SoundRing, and listeners: SoundListeners) async -> Ending {
        await withCheckedContinuation { continuation in
            Background.thread("scrcpy.sound") {
                var ending = Ending.stopped
                do {
                    guard let socket = server.audio else { throw SocketFailure.closed }
                    guard let codec = AudioCodec(streamId: try socket.read(4).bigEndian(UInt32.self)) else {
                        ending = .unsupported
                        throw SocketFailure.closed
                    }
                    let decoder = SoundDecoder(codec: codec, ring: ring, listeners: listeners)
                    while true {
                        if case .packet(let packet) = try ScrcpyStream.next(from: socket) { decoder.decode(packet) }
                    }
                } catch {}
                continuation.resume(returning: ending)
            }
        }
    }
}
