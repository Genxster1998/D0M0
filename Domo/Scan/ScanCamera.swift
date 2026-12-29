//
//  ScanCamera.swift
//  Domo
//
//  The phone's camera, seen on the Mac: scrcpy's server with the camera as its
//  source. Nothing shows up on the phone's screen for that, and it may be off.
//

import CoreGraphics
import CoreVideo
import Foundation
import Observation

@Observable
final class ScanCamera {
    enum Phase: Equatable {
        case off, starting, live
        /// The phone is gone, or didn't answer; it's being looked for.
        case waiting
        case failed(String)
    }

    let link: PhoneLink
    private(set) var phase = Phase.off
    /// Of its pictures, the way the sensor has them: mostly lying on their side.
    private(set) var size = CGSize.zero
    private(set) var route: PhoneRoute?
    private(set) var isLit = false
    private(set) var isFront = false
    /// Steps of the server's, each a sixteenth more.
    private(set) var zoomSteps = 0

    @ObservationIgnored let output = PictureOutput()
    /// Seconds to wait for a first picture before trying again.
    @ObservationIgnored var patience = 12.0
    /// Somebody pressed one of the phone's volume buttons.
    @ObservationIgnored var onButton: (() -> Void)?
    @ObservationIgnored private let client: ADBClient
    @ObservationIgnored private let settings: MirrorSettings
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var run: MirrorRun?
    @ObservationIgnored private var buttons: VolumeButtons?
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private var isHidden = false
    /// How often the connection couldn't keep up.
    @ObservationIgnored private var strain = 0
    /// Not every phone has an encoder for it that takes pictures that large.
    @ObservationIgnored private var avoidsH265 = false
    /// For screenshots, where a picture takes the phone's place.
    @ObservationIgnored private var isDemo = false

    init(link: PhoneLink, client: ADBClient = ADBClient(), settings: MirrorSettings = .shared) {
        self.link = link
        self.client = client
        self.settings = settings
    }

    var isLive: Bool { phase == .live }
    var isOn: Bool { task != nil }

    static let zoomStep = 1 + 1 / 16.0
    /// Farther in, there's nothing more to see. Farther out only works with
    /// some phones.
    static let zoomRange = 0...34
    var magnification: Double { pow(Self.zoomStep, Double(zoomSteps)) }

    // MARK: - On and off

    func start() {
        guard task == nil, !isDemo else { return }
        phase = .starting
        strain = 0
        isRestarting = false
        link.hold()
        task = Task { await keepRunning() }
    }

    func stop() {
        guard !isDemo else { return }
        phase = .off
        guard let task else { return }
        self.task = nil
        task.cancel()
        run?.stop()
        run = nil
        buttons?.stop()
        buttons = nil
        isLit = false
        link.release()
    }

    func startOver() {
        stop()
        start()
    }

    private func restart() {
        guard let run else { return }
        phase = .starting
        isRestarting = true
        run.stop()
    }

    private func keepRunning() async {
        var failures = 0
        while !Task.isCancelled {
            if !link.isOnline { phase = .waiting }
            guard let route = await link.nextRoute(), !Task.isCancelled else { return }
            if route.kind != self.route?.kind { strain = 0 }
            self.route = route
            if let android = link.facts?.android, android > 0, android < 31 { return fail("The camera needs Android 12 or later.") }
            let options = self.options(over: route.network), began = Date()
            var reason: String?
            do {
                let client = self.client
                let server = try await Background.run { try ScrcpyServer.start(options, on: route.serial, adb: client) }
                guard !Task.isCancelled else { return server.stop() }
                // It may have been turned around meanwhile.
                guard options == self.options(over: route.network) else {
                    server.stop()
                    continue
                }
                reason = await follow(server, on: route.serial)
            } catch {
                reason = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            run = nil
            if isRestarting {
                isRestarting = false
                failures = 0
                continue
            }
            DomoLog("[Scan] The camera stopped: \(reason ?? "connection lost")")
            failures = Date().timeIntervalSince(began) > 15 ? 1 : failures + 1
            // The phone is there, but this keeps failing.
            if failures > 2, link.isOnline { return fail(Self.explanation(for: reason)) }
            if phase != .live { avoidsH265 = true }
            phase = .waiting
            try? await Task.sleep(for: .milliseconds(min(400 << failures, 4000)))
        }
    }

    private func fail(_ reason: String) {
        phase = .failed(reason)
        task = nil
        buttons?.stop()
        buttons = nil
        link.release()
    }

    /// What Android's ways to say no mean. It has numbers for some of them.
    nonisolated static func explanation(for reason: String?) -> String {
        guard let reason else { return "The phone keeps ending the connection." }
        let number = reason.firstMatch(of: #/Camera error: (\d)/#).map { String($0.1) }
        if number == "1" || number == "2" || reason.contains("IN_USE") { return "Another app on the phone is using the camera." }
        if number == "3" || reason.contains("CAMERA_DISABLED") { return "The phone doesn't let anyone use its camera right now." }
        if number != nil { return "The phone's camera doesn't work right now." }
        return reason.contains("No matching camera") ? "The phone doesn't have that camera." : reason
    }

    /// Runs until the server ends, and returns why it did.
    private func follow(_ server: ScrcpyServer, on serial: String) async -> String? {
        if buttons?.serial != serial || buttons?.hasEnded == true {
            buttons?.stop()
            buttons = VolumeButtons(on: serial, client: client) { [weak self] in
                Background.main { [weak self] in self?.onButton?() }
            }
        }
        return await withCheckedContinuation { continuation in
            let run = MirrorRun(server: server, output: output, patience: patience) { [weak self] event in
                if case .ended(let reason) = event { continuation.resume(returning: reason) } else { self?.take(event, from: server) }
            }
            self.run = run
            run.setHidden(isHidden)
            run.start()
        }
    }

    private func take(_ event: MirrorRun.Event, from server: ScrcpyServer) {
        guard task != nil, run?.server === server else { return }
        switch event {
        case .size(let width, let height, _): size = CGSize(width: width, height: height)
        case .firstPicture: phase = .live
        case .fallsBehind:
            guard strain < 2 else { return }
            strain += 1
            DomoLog("[Scan] The connection can't keep up; asking for less")
            restart()
        case .clipboard, .numbers, .ended: break
        }
    }

    /// As many pixels as the connection carries. A page doesn't move, so few
    /// pictures a second do, which leaves more data for each.
    private func options(over route: RouteKind) -> ScrcpyOptions {
        var options = ScrcpyOptions()
        let level = (route == .tailscale ? 1 : 0) + strain
        options.video = .init(codec: settings.tuning.encoder?.codec ?? settings.tuning.codec ?? (avoidsH265 ? .h264 : .h265), maxSize: [4096, 2560, 1920, 1280][min(level, 3)],
                              maxFPS: level == 0 ? 15 : 10, bitRate: [40_000_000, 10_000_000, 5_000_000, 2_500_000][min(level, 3)])
        options.display = .camera(.init(isFront: isFront, isLit: isLit && !isFront, zoom: magnification))
        // Its screen has nothing to do with it.
        options.staysActive = false
        return options
    }

    // MARK: - What it does

    func setLight(_ isOn: Bool) {
        isLit = isOn
        run?.send(.setTorch(isOn))
    }

    func turnAround() {
        isFront.toggle()
        isLit = false
        zoomSteps = 0
        // The phone may not have the one it was turned to.
        if case .failed = phase { start() } else { restart() }
    }

    func zoom(by steps: Int) {
        let wanted = min(max(zoomSteps + steps, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        for _ in 0..<abs(wanted - zoomSteps) { run?.send(wanted > zoomSteps ? .zoomCameraIn : .zoomCameraOut) }
        zoomSteps = wanted
    }

    /// Nobody looks at the pictures for a moment.
    func setHidden(_ isHidden: Bool) {
        self.isHidden = isHidden
        run?.setHidden(isHidden)
    }

    /// Tells whoever holds the phone that the picture was taken.
    func buzz() {
        Task { try? await link.run("cmd vibrator_manager synced -f oneshot 60 || cmd vibrator vibrate -f 60 Domo", timeout: 3) }
    }

    #if DEBUG
    func showDemo(_ picture: CVPixelBuffer, phase: Phase = .live) {
        isDemo = true
        size = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        output.show(picture)
        (self.phase, route) = (phase, link.route)
    }
    #endif
}

/// Listens to the phone's volume buttons, which take pictures in every camera
/// app too. The phone still does with them what it always does.
nonisolated final class VolumeButtons: @unchecked Sendable {
    let serial: String
    private let lock = NSLock()
    private var shell: ShellStream?
    private var isStopped = false
    private var isOver = false

    /// Through a terminal, or the lines would come many at a time.
    private static let service = "shell,v2,pty:exec getevent -ql"
    /// Domo for Android has no terminals, and reads the buttons itself.
    private static let shizukuService = "domo:keys"

    init(on serial: String, client: ADBClient, onPress: @escaping @Sendable () -> Void) {
        self.serial = serial
        Background.thread("phone.buttons") { [self] in
            let service = ShizukuDoor.deviceId(in: serial) == nil ? Self.service : Self.shizukuService
            if let socket = try? client.open(service, on: serial) { follow(ShellStream(socket), onPress) }
            lock.withLock { isOver = true }
        }
    }

    /// Some phones don't let adb listen.
    var hasEnded: Bool { lock.withLock { isOver } }

    private func follow(_ shell: ShellStream, _ onPress: () -> Void) {
        let goesOn = lock.withLock { () -> Bool in
            self.shell = shell
            return !isStopped
        }
        guard goesOn else { return shell.close() }
        var rest = Data()
        while let packet = try? shell.next() {
            guard case .output(let data) = packet else { continue }
            rest.append(data)
            while let end = rest.firstIndex(of: 0x0A) {
                if Self.isPress(String(decoding: rest[..<end], as: UTF8.self)) { onPress() }
                rest = Data(rest[rest.index(after: end)...])
            }
        }
    }

    /// "/dev/input/event2: EV_KEY       KEY_VOLUMEUP         DOWN"
    static func isPress(_ line: String) -> Bool {
        let words = line.split(whereSeparator: \.isWhitespace)
        return words.last == "DOWN" && words.contains { ["KEY_VOLUMEUP", "KEY_VOLUMEDOWN", "KEY_CAMERA"].contains($0) }
    }

    func stop() {
        lock.withLock {
            isStopped = true
            shell?.close()
        }
    }
}
