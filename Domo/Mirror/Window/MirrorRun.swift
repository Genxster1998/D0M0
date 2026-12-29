//
//  MirrorRun.swift
//  Domo
//
//  One connection's worth of mirroring: the server on the phone, the thread
//  that reads its pictures, and the way to talk back. A session starts a new
//  one whenever the connection was lost.
//

import CoreVideo
import Foundation
import Synchronization

/// Notices when pictures arrive later and later, which means the connection
/// can't carry them. The phone's clock and the Mac's aren't in step, so it
/// compares each delay with the shortest one seen lately.
nonisolated struct LagMeter {
    /// Seconds behind that are tolerated, and for how long.
    static let tolerance = 1.0
    static let patience = 3.0

    private var shortest = Double.infinity
    private var lateSince: Double?

    /// Takes one picture's time on the phone and here, in seconds. Returns true
    /// once the connection has fallen behind for good.
    mutating func isBehind(sent: Double, received: Double) -> Bool {
        let delay = received - sent
        // Let the baseline creep up, as two clocks drift a little.
        shortest = min(shortest + 0.0005, delay)
        guard delay - shortest > Self.tolerance else {
            lateSince = nil
            return false
        }
        let since = lateSince ?? received
        lateSince = since
        return received - since > Self.patience
    }
}

nonisolated final class MirrorRun: @unchecked Sendable {
    nonisolated enum Event: Sendable {
        /// The picture's size in pixels, right before the first one of that size.
        case size(width: Int, height: Int, requested: Bool)
        case firstPicture
        case clipboard(String)
        /// About once a second, while they're asked for.
        case numbers(Numbers)
        case fallsBehind
        /// The last event, with what the phone said went wrong.
        case ended(String?)
    }

    /// What the pictures are like, for whoever tunes them.
    nonisolated struct Numbers: Equatable, Sendable {
        var codec: VideoCodec
        var width = 0, height = 0
        /// Pictures and megabits per second.
        var rate = 0.0, megabits = 0.0
        /// Milliseconds this Mac took to decode one.
        var decoding = 0.0

        func lines(latency: TimeInterval?) -> [String] {
            ["\(width) × \(height)  \(codec.title)", "\(Int(rate.rounded())) fps  \(String(format: "%.1f", megabits)) Mbit/s",
             "\(String(format: "%.1f", decoding)) ms to decode" + (latency.map { "  \(Int(($0 * 1000).rounded())) ms away" } ?? "")]
        }
    }

    let server: ScrcpyServer
    private let channel: ControlChannel
    private let output: PictureOutput
    /// Seconds to wait for the first picture.
    private let patience: TimeInterval
    private let onEvent: @MainActor @Sendable (Event) -> Void
    private let lock = NSLock()
    private var lastReset = Date.distantPast
    private let isMeasuring = Atomic<Bool>(false)
    private let isHidden = Atomic<Bool>(false)

    init(server: ScrcpyServer, output: PictureOutput, patience: TimeInterval = 12, onEvent: @escaping @MainActor @Sendable (Event) -> Void) {
        self.server = server
        self.output = output
        self.patience = patience
        self.onEvent = onEvent
        channel = ControlChannel(server.control) { reply in
            if case .clipboard(let text) = reply { Background.main { onEvent(.clipboard(text)) } }
        }
    }

    func start() {
        Background.thread("scrcpy.video") { [self] in
            var reason: String?
            do { try readPictures() } catch SocketFailure.closed {} catch { reason = error.localizedDescription }
            // Nothing else ends the server when only the pictures stopped.
            stop()
            let complaint = server.complaint ?? reason
            let onEvent = onEvent
            Background.main { onEvent(.ended(complaint)) }
        }
    }

    func send(_ message: ControlMessage) { channel.send(message) }

    var measures: Bool {
        get { isMeasuring.load(ordering: .relaxed) }
        set { isMeasuring.store(newValue, ordering: .relaxed) }
    }

    /// Nobody can see the pictures, so they needn't be decoded. The phone has
    /// to be listened to all the same, or it would give up.
    func setHidden(_ hides: Bool) {
        guard isHidden.exchange(hides, ordering: .relaxed) != hides, !hides else { return }
        // The next pictures only say what's different from the ones that were
        // skipped.
        channel.send(.resetVideo)
    }

    func stop() {
        channel.close()
        server.stop()
    }

    private func readPictures() throws {
        guard let socket = server.video else { return }
        socket.setReadTimeout(patience)
        let id = try socket.read(4).bigEndian(UInt32.self)
        guard let codec = VideoCodec(streamId: id) else { throw ScrcpyFailure.stopped("The phone sent a kind of video this app doesn't know.") }

        let onEvent = onEvent
        var size = (width: 0, height: 0, requested: false)
        var isNew = true, hasPicture = false
        /// Of the packet that is being decoded.
        var sent: UInt64 = 0
        var lag = LagMeter()
        var count = (since: ProcessInfo.processInfo.systemUptime, pictures: 0, bytes: 0, decoding: 0.0)
        let decoder = VideoDecoder(codec: codec) { [output] picture in
            if isNew {
                // The window makes room before the picture is shown, or it
                // would flash up stretched.
                isNew = false
                let new = size
                DispatchQueue.main.sync { MainActor.assumeIsolated { onEvent(.size(width: new.width, height: new.height, requested: new.requested)) } }
            }
            output.show(picture, sent: sent)
            if !hasPicture {
                hasPicture = true
                Background.main { onEvent(.firstPicture) }
            }
        }
        func next() throws -> ScrcpyStream.Event {
            do { return try ScrcpyStream.next(from: socket) } catch SocketFailure.timedOut { throw ScrcpyFailure.noPicture }
        }
        var isPatient = false
        while true {
            // From its first picture on, a still screen sends nothing.
            if hasPicture, !isPatient {
                isPatient = true
                socket.setReadTimeout(nil)
            }
            switch try next() {
            case .size(let width, let height, let requested):
                size = (width, height, requested)
                isNew = true
            case .packet(let packet):
                let received = ProcessInfo.processInfo.systemUptime
                if hasPicture, !packet.isConfig, isHidden.load(ordering: .relaxed) {
                    decoder.skip()
                } else {
                    sent = packet.time
                    if !decoder.decode(packet) { askForFullPicture() }
                }
                if !packet.isConfig, lag.isBehind(sent: Double(packet.time) / 1e6, received: received) {
                    lag = LagMeter()
                    Background.main { onEvent(.fallsBehind) }
                }
                guard measures else { continue }
                count.pictures += packet.isConfig ? 0 : 1
                count.bytes += packet.data.count
                count.decoding += ProcessInfo.processInfo.systemUptime - received
                let seconds = received - count.since
                guard seconds >= 1 else { continue }
                let numbers = Numbers(codec: codec, width: size.width, height: size.height, rate: Double(count.pictures) / seconds,
                                      megabits: Double(count.bytes) * 8 / 1e6 / seconds, decoding: count.decoding * 1000 / Double(max(count.pictures, 1)))
                count = (received, 0, 0, 0)
                Background.main { onEvent(.numbers(numbers)) }
            }
        }
    }

    /// Starts the video over, at most once a second.
    func askForFullPicture() {
        let isDue = lock.withLock { () -> Bool in
            guard Date().timeIntervalSince(lastReset) > 1 else { return false }
            lastReset = Date()
            return true
        }
        if isDue { channel.send(.resetVideo) }
    }
}
