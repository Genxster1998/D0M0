//
//  MirrorSession.swift
//  Domo
//
//  What one mirror window shows: the phone's screen, or an app on a display of
//  its own. Keeps it going through lost connections and changes of network,
//  and holds everything the window's buttons do.
//

import AppKit
import CoreVideo
import Foundation
import Observation

@Observable
final class MirrorSession: Identifiable {
    enum Content: Hashable {
        case screen
        case app(PhoneApp)

        var app: PhoneApp? { if case .app(let app) = self { app } else { nil } }
        var kind: Kind { app == nil ? .screen : .app }
        /// Names the window's place among the settings.
        var key: String { app?.package ?? "screen" }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case screen, app

        var id: Self { self }
    }

    enum Phase: Equatable {
        case connecting
        case live
        /// The last picture stays while the phone is looked for.
        case reconnecting
        case appClosed
        case failed(String)
    }

    let id = UUID()
    let link: PhoneLink
    let content: Content
    @ObservationIgnored let output = PictureOutput()

    private(set) var phase = Phase.connecting
    /// In the phone's pixels; zero before the first picture.
    private(set) var pictureSize = CGSize.zero
    private(set) var hasPicture = false
    /// The kind of connection in use.
    private(set) var route: PhoneRoute?
    /// The phone's own screen was turned off to mirror in the dark.
    private(set) var isPhoneScreenOff = false
    /// Mac points per unit of Android's (dp). App windows only.
    private(set) var zoom: Double

    /// Set to leave an app open on the phone when its window closes.
    @ObservationIgnored var staysOnPhone = false
    /// Whether anybody can see the window. The phone may sleep otherwise.
    @ObservationIgnored var isVisible = true {
        didSet { if isVisible != oldValue { watchedChanged() } }
    }
    /// A film goes on while other windows cover this one.
    private var isWatched: Bool { isVisible || recordingSince != nil }
    /// Seconds to wait for a first picture before trying again.
    @ObservationIgnored var patience = 12.0

    /// Called on a new picture size, before the first picture of that size shows.
    @ObservationIgnored var onPictureSize: ((_ wasRequested: Bool) -> Void)?
    /// Called when an app that ran for a while closed itself.
    @ObservationIgnored var onAppClosed: (() -> Void)?

    @ObservationIgnored private let settings: MirrorSettings
    @ObservationIgnored private let client: ADBClient
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var run: MirrorRun?
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// When the last few servers for the phone's screen were started.
    @ObservationIgnored private var starts: [Date] = []
    @ObservationIgnored private var ending: CheckedContinuation<String?, Never>?
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private var isWatchingRoute = false
    @ObservationIgnored private var strain = 0
    /// What the server that runs, or is about to, was asked for.
    @ObservationIgnored private var used: ScrcpyOptions?
    /// Size, rate and so on of the pictures, for Settings › Screen › Expert.
    private(set) var numbers: MirrorRun.Numbers?
    @ObservationIgnored private var liveSince: Date?

    init(link: PhoneLink, content: Content, client: ADBClient = ADBClient(), settings: MirrorSettings = .shared) {
        self.link = link
        self.content = content
        self.client = client
        self.settings = settings
        zoom = content.app.map { settings.zoom(for: $0.package) } ?? 1
    }

    var title: String { content.app?.name ?? link.name }
    var isLive: Bool { phase == .live }
    var tuning: MirrorTuning { settings.tuning }

    // MARK: - Running

    func start() {
        guard task == nil else { return }
        if phase != .reconnecting { phase = .connecting }
        link.hold()
        task = Task { await keepRunning() }
        watchRoute()
    }

    func stop() {
        guard let task else { return }
        self.task = nil
        task.cancel()
        run?.stop()
        letGo()
    }

    private func letGo() {
        covering?.cancel()
        link.waker.leave(id)
        // It did that already.
        if isResting { isResting = false } else { link.release() }
        resting?.resume()
        resting = nil
    }

    // MARK: - Out of sight

    @ObservationIgnored private var covering: Task<Void, Never>?
    /// The phone was let go for a while.
    @ObservationIgnored private(set) var isResting = false
    @ObservationIgnored private var resting: CheckedContinuation<Void, Never>?
    /// Whether nothing speaks against letting go of the phone, such as music.
    @ObservationIgnored var mayRest: () -> Bool = { true }
    @ObservationIgnored var onRest: (() -> Void)?
    /// Seconds until pictures that nobody sees aren't decoded any more.
    nonisolated static let grace = 2.0

    private func watchedChanged() {
        link.waker.setVisible(isWatched, id)
        covering?.cancel()
        covering = nil
        if isWatched {
            run?.setHidden(false)
            return goOn()
        }
        covering = Task { [weak self] in
            // Windows cover each other all the time, but rarely for long.
            try? await Task.sleep(for: .seconds(Self.grace))
            guard !Task.isCancelled, let self else { return }
            run?.setHidden(true)
            // An app would leave its display. The phone's own screen is there
            // whether anybody looks at it or not.
            guard content == .screen else { return }
            var pause = settings.rest.rawValue * 60 - Self.grace
            while settings.rest != .never {
                try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(5))
                guard !Task.isCancelled else { return }
                if mayRest() { return rest() }
                pause = 60
            }
        }
    }

    /// Lets go of the phone, which may sleep then, until `goOn()`.
    private func rest() {
        guard task != nil, !isResting, recordingSince == nil else { return }
        DomoLog("[Mirror] \(title) rests")
        isResting = true
        link.release()
        if let run {
            isRestarting = true
            run.stop()
        }
        onRest?()
    }

    /// The Mac goes to sleep, and the phone needn't wait for it.
    func macSleeps() {
        // Without an end, a film couldn't be opened.
        stopRecording()
        rest()
    }

    /// Windows that nobody sees go on once they're seen.
    func macWoke() { if isWatched { goOn() } }

    private func goOn() {
        guard isResting else { return }
        isResting = false
        link.hold()
        resting?.resume()
        resting = nil
        onRest?()
    }

    /// The window is closing. Its app closes with it, unless it should stay
    /// open on the phone.
    func finish() {
        stopRecording()
        guard let task, let run else { return stop() }
        let display = run.server.displayId
        if content.app != nil, !settings.closesApps || staysOnPhone || display == nil { return stop() }
        self.task = nil
        task.cancel()
        if content.app != nil { phase = .appClosed }
        closing = Task {
            if let display { await closeTasks(on: display) } else { await leaveScreen() }
            run.stop()
            if content == .screen { link.waker.darkenAgain() }
            letGo()
        }
    }

    /// Everything `finish()` started is done.
    func finished() async {
        await closing?.value
        await saving?.value
    }

    /// Android closes a task in its own time. Ending the display before that
    /// would move the app to the phone's screen.
    private func closeTasks(on display: Int) async {
        for attempt in 0..<8 {
            guard let list = try? await link.run("am stack list", timeout: 3).text else { return }
            let tasks = Self.tasks(on: display, in: list)
            // An app without a picture may only be about to open.
            if tasks.isEmpty, hasPicture || attempt > 3 { return }
            if !tasks.isEmpty { _ = try? await link.run(tasks.map { "am stack remove \($0)" }.joined(separator: "; "), timeout: 3) }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// A phone that slept when the window opened goes back to sleep. One that
    /// didn't gets its screen back from the server, in case it was off.
    private func leaveScreen() async {
        guard let report = try? await link.powerReport(), report.isAwake else { return }
        let wake = Date().addingTimeInterval(-report.sinceWake)
        guard starts.contains(where: { (-1...4).contains(wake.timeIntervalSince($0)) }) else { return }
        try? await link.putToSleep()
    }

    // MARK: - A place in an app

    @ObservationIgnored private var destination: AppPlace?

    /// Shows a chat, for example: at once, or when the app is there.
    func go(to place: AppPlace) {
        destination = place
        visitDestination()
    }

    private func visitDestination() {
        guard isLive, let destination, let app = content.app, let display = run?.server.displayId else { return }
        self.destination = nil
        Task {
            do {
                try await link.run(destination.command(in: app.package, on: display))
            } catch {
                DomoLog("[Mirror] \(app.name) didn't open what it was asked for")
            }
        }
    }

    /// After a failure, or an app that closed.
    func startOver() {
        stop()
        phase = .connecting
        start()
    }

    /// Takes up changed settings, or a better connection.
    func restart() {
        guard let run else { return }
        isRestarting = true
        run.stop()
    }

    private func keepRunning() async {
        var failures = 0
        while !Task.isCancelled {
            if isResting {
                phase = hasPicture ? .reconnecting : .connecting
                await withCheckedContinuation { resting = $0 }
                continue
            }
            guard let route = await link.nextRoute() else { return }
            self.route = route
            let options = self.options(for: route)
            used = options
            let began = Date()
            if content.app != nil { link.waker.join(id, isVisible: isWatched) } else { starts = starts.suffix(4) + [began] }
            var reason: String?
            do {
                let client = self.client
                let server = try await Background.run { try ScrcpyServer.start(options, on: route.serial, adb: client) }
                guard !Task.isCancelled, !isResting else {
                    server.stop()
                    continue
                }
                reason = await follow(server)
            } catch {
                reason = error.localizedDescription
            }
            run = nil
            if Task.isCancelled || phase == .appClosed { return }
            if isRestarting {
                isRestarting = false
                failures = 0
                continue
            }

            DomoLog("[Mirror] \(title) stopped: \(reason ?? "connection lost")")
            failures = Date().timeIntervalSince(began) > 15 ? 1 : failures + 1
            // The phone is there but this keeps failing: say so rather than
            // trying forever.
            if failures > 4, link.isOnline {
                phase = .failed(reason ?? "The phone keeps ending the connection.")
                stopRecording()
                letGo()
                task = nil
                return
            }
            phase = hasPicture ? .reconnecting : .connecting
            try? await Task.sleep(for: .milliseconds(min(300 << min(failures - 1, 4), 4000)))
        }
    }

    /// Runs until the server ends, and returns why it did.
    private func follow(_ server: ScrcpyServer) async -> String? {
        let run = MirrorRun(server: server, output: output, patience: patience) { [weak self] event in self?.take(event, from: server) }
        self.run = run
        asked = nil
        keyboard = nil
        run.measures = tuning.showsNumbers
        output.delay = tuning.smoothing / 1000
        if let app = content.app {
            // Only at first. Coming back from a lost connection isn't a start.
            run.send(.startApp(app.package, afresh: tuning.startsAfresh && !hasPicture))
        }
        return await withCheckedContinuation { continuation in
            ending = continuation
            run.start()
        }
    }

    private func take(_ event: MirrorRun.Event, from server: ScrcpyServer) {
        guard run?.server === server else { return }
        switch event {
        case .size(let width, let height, let requested):
            let size = CGSize(width: width, height: height)
            // The video only started over: the window's new size is still to come.
            if !requested, isAwaitingResize, size == pictureSize { return }
            pictureSize = size
            if requested {
                // Another size may have been wanted since.
                let now = displaySize
                isAwaitingResize = asked.map { $0 != now } ?? false
            } else {
                asked = nil
                isAwaitingResize = false
            }
            onPictureSize?(requested)
        case .firstPicture:
            hasPicture = true
            phase = .live
            liveSince = Date()
            plugKeyboard()
            if content == .screen {
                isPhoneScreenOff = false
                if settings.turnsScreenOff { setPhoneScreen(on: false) }
            } else {
                fitDisplay()
                visitDestination()
            }
        case .clipboard(let text):
            putOnMac(text)
        case .numbers(let new):
            numbers = tuning.showsNumbers ? new : nil
        case .fallsBehind:
            guard settings.quality == .automatic, strain < 2 else { return }
            strain += 1
            // With everything chosen by hand there's nothing to lower.
            guard let route, let used, settings.options(isApp: content.app != nil, over: route.network, strain: strain).video != used.video else { return }
            DomoLog("[Mirror] \(title): the connection can't keep up; lowering the quality")
            restart()
        case .ended(let reason):
            ending?.resume(returning: reason)
            ending = nil
        }
    }

    private func options(for route: PhoneRoute) -> ScrcpyOptions {
        var options = settings.options(isApp: content.app != nil, over: route.network, strain: strain)
        if content.app != nil {
            let size = displaySize
            options.display = .window(width: size.width, height: size.height, dpi: dpi)
            // Where that would keep the phone's own screen on, it's the
            // waker's job.
            options.staysActive = !(link.facts?.appsNeedPhoneAwake ?? false)
        }
        return options
    }

    /// Settings changed. Most need a new start, and the others count from now on.
    func takeUpSettings() {
        plugKeyboard()
        run?.measures = tuning.showsNumbers
        if !tuning.showsNumbers { numbers = nil }
        output.delay = tuning.smoothing / 1000
        guard let route, let used, var new = isLive || phase == .reconnecting || phase == .connecting ? options(for: route) : nil else { return }
        // The display has changed its size along with the window.
        if case .window(let width, let height, _) = used.display, case .window(_, _, let dpi) = new.display {
            new.display = .window(width: width, height: height, dpi: dpi)
        }
        if new != used { restart() }
    }

    /// The phone's screen follows to a better connection, such as a cable that
    /// was just plugged in. Apps stay put: moving would start them over.
    private func watchRoute() {
        guard !isWatchingRoute else { return }
        isWatchingRoute = true
        withObservationTracking { _ = link.routes } onChange: { [weak self] in
            Background.main { [weak self] in
                guard let self else { return }
                self.isWatchingRoute = false
                guard self.task != nil else { return }
                if let route = self.route {
                    let isBarred = self.link.plainRoutes.contains(route)
                    if isBarred || self.content == .screen && self.isLive && self.link.route?.isBetter(than: route) == true { self.restart() }
                }
                self.watchRoute()
            }
        }
    }

    // MARK: - An app's display

    @ObservationIgnored private var wanted = CGSize(width: 400, height: 780)
    @ObservationIgnored private var asked: (width: Int, height: Int)?
    @ObservationIgnored private var resize: Task<Void, Never>?
    /// The window has a new size and the picture doesn't yet.
    @ObservationIgnored private(set) var isAwaitingResize = false

    /// The window's room for the picture, in points.
    func fit(_ size: CGSize) {
        guard content.app != nil, size.width > 1, size.height > 1, size != wanted else { return }
        wanted = size
        resizeSoon()
    }

    private func resizeSoon() {
        guard isLive, run != nil, !matchesWindow else { return }
        isAwaitingResize = true
        guard resize == nil else { return }
        // Not for every step while the window is dragged larger.
        resize = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            self?.resize = nil
            self?.fitDisplay()
            // The phone says nothing when it can't make its display that size.
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.isAwaitingResize, self.resize == nil else { return }
            self.isAwaitingResize = false
            self.onPictureSize?(true)
        }
    }

    private var displaySize: (width: Int, height: Int) {
        // Video encoders want even numbers, and most are happier with eights.
        func even(_ points: CGFloat) -> Int { max(160, Int((points * pixelsPerPoint / 8).rounded()) * 8) }
        return (even(wanted.width), even(wanted.height))
    }

    /// The display is as dense as the phone's own screen. Many apps take some of
    /// their sizes from one and some from the other, and lose their proportions
    /// where the two differ. How large an app looks is up to how much of its
    /// display goes into a point of the window.
    private var detail: Double {
        if let density = tuning.density { return density }
        guard let own = link.facts?.density, own > 0 else { return 2 }
        return Double(own) / 160 / zoom
    }

    var pixelsPerPoint: Double { Self.pixelsPerPoint(detail, for: wanted) }

    /// In a very large window an app is drawn larger instead, as encoders take
    /// no more than about this.
    nonisolated static func pixelsPerPoint(_ detail: Double, for window: CGSize) -> Double {
        let long = Double(max(window.width, window.height)), area = Double(window.width * window.height)
        guard area > 0 else { return detail }
        return min(detail, 3840 / long, (3840 * 2160 / area).squareRoot())
    }

    private var dpi: Int { Self.dpi(pixelsPerPoint: detail, zoom: zoom) }
    nonisolated static func dpi(pixelsPerPoint: Double, zoom: Double) -> Int { max(72, Int((160 * pixelsPerPoint * zoom).rounded())) }

    private func fitDisplay() {
        guard isLive else { return }
        let size = displaySize
        if let asked, asked == size { return }
        if asked == nil, matchesWindow { return }
        asked = size
        run?.send(.resizeDisplay(width: UInt16(clamping: size.width), height: UInt16(clamping: size.height)))
    }

    /// Whether the picture has the window's shape, give or take rounding.
    var matchesWindow: Bool {
        abs(pictureSize.width / pixelsPerPoint - wanted.width) <= 10 && abs(pictureSize.height / pixelsPerPoint - wanted.height) <= 10
    }

    func setZoom(_ new: Double) {
        guard let app = content.app else { return }
        let range = MirrorSettings.zoomRange
        let value = (min(max(new, range.lowerBound), range.upperBound) * 20).rounded() / 20
        guard value != zoom else { return }
        zoom = value
        settings.setZoom(value, for: app.package)
        // Otherwise the app gets more or less room, as dense as before.
        guard tuning.density != nil else { return resizeSoon() }
        if case .window(let width, let height, _) = used?.display { used?.display = .window(width: width, height: height, dpi: dpi) }
        guard let display = run?.server.displayId else { return }
        let command = "wm density \(dpi) -d \(display)"
        Task { try? await link.run(command) }
    }

    // MARK: - Input

    func send(_ message: ControlMessage) {
        run?.send(message)
        if content.app != nil { link.waker.noticeInput() }
    }
    func send(_ messages: [ControlMessage]) { messages.forEach(send) }
    func press(_ key: AndroidKey, meta: AndroidMeta = []) { send(ControlMessage.press(key, meta: meta)) }

    func back() {
        send([.backOrScreenOn(.down), .backOrScreenOn(.up)])
        noticeInput()
    }

    /// The phone's power button. From an app's window it's for the phone's own
    /// screen only: the app goes on.
    func pressPower() {
        if content.app == nil { press(.power) } else { link.waker.pressPower() }
    }

    func home() { if content == .screen { press(.home) } }
    func showRecents() { if content == .screen { press(.recents) } }

    /// Types text. What the phone's key map can't produce is pasted instead.
    func type(_ text: String) {
        for part in TypedText.parts(of: text) {
            switch part {
            case .keys(let text): send(ControlMessage.text(text))
            case .enter: press(.enter)
            case .tab: press(.tab)
            case .paste(let text):
                PastedText.shared.remember(text)
                send(.setClipboard(text, paste: true))
            }
        }
    }

    @ObservationIgnored private var askedForCopy: Date?

    func copy(cutting: Bool = false) {
        askedForCopy = Date()
        send(.getClipboard(cutting ? .cut : .copy))
    }

    func paste() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        // Some fields take nothing from the clipboard.
        if tuning.pastesAsKeys { type(text) } else { send(.setClipboard(text, paste: true)) }
    }

    /// The pointer passes over something, which wakes nobody.
    func hover(at point: PicturePoint) { if isLive { run?.send(.mouse(.hover, at: point)) } }

    // MARK: - Single keys

    /// The keys that are down, once the phone has a keyboard of its own.
    @ObservationIgnored private var keyboard: KeyboardReport?
    @ObservationIgnored private var modifiers: UInt8 = 0

    /// Plugs it in or pulls it out, depending on the settings.
    private func plugKeyboard() {
        guard isLive else { return }
        if tuning.keyboard == .hardware, keyboard == nil {
            keyboard = KeyboardReport()
            run?.send(.plugIn(KeyboardReport.id, name: "Domo", description: KeyboardReport.description))
        } else if tuning.keyboard != .hardware, keyboard != nil {
            keyboard = nil
            run?.send(.unplug(KeyboardReport.id))
        }
    }

    /// One of the Mac's keys went down or up, or repeats.
    func pressKey(_ code: UInt16, isDown: Bool, repeats: Int32 = 0, flags: NSEvent.ModifierFlags) {
        guard let usage = KeyUsage.keys[code] else { return }
        changeModifiers(to: flags)
        if var keyboard {
            // Android repeats held keys itself.
            guard repeats == 0 else { return }
            keyboard.set(usage, isDown: isDown)
            report(keyboard)
        } else if let key = KeyUsage.android(usage) {
            send(.key(key, isDown ? .down : .up, repeats: repeats, meta: KeyUsage.meta(modifiers)))
        }
    }

    func changeModifiers(to flags: NSEvent.ModifierFlags) {
        let new = KeyUsage.modifiers(flags)
        guard new != modifiers else { return }
        let changed = new ^ modifiers
        modifiers = new
        if var keyboard {
            keyboard.modifiers = new
            report(keyboard)
        } else {
            for (bit, key) in KeyUsage.modifierKeys where changed & bit != 0 { send(.key(key, new & bit != 0 ? .down : .up, meta: KeyUsage.meta(new))) }
        }
    }

    /// Nobody will tell when the keys that are down come up.
    func releaseKeyboard() {
        changeModifiers(to: [])
        if keyboard?.down.isEmpty == false { report(KeyboardReport()) }
    }

    private func report(_ new: KeyboardReport) {
        guard new != keyboard else { return }
        keyboard = new
        send(.report(new.data, from: KeyboardReport.id))
    }

    private func putOnMac(_ text: String) {
        // Only right after ⌘C: anything else is KDE Connect's clipboard sync's business.
        guard let asked = askedForCopy, Date().timeIntervalSince(asked) < 5, !text.isEmpty else { return }
        askedForCopy = nil
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func setPhoneScreen(on: Bool) {
        send(.setScreenPower(on))
        isPhoneScreenOff = !on
    }

    // MARK: - An app that closes itself

    @ObservationIgnored private var check: Task<Void, Never>?

    /// Apps close in answer to something: Back, or a tap on "Quit". So look a
    /// moment after the last touch, and not all the time.
    func noticeInput() {
        guard content.app != nil, isLive else { return }
        check?.cancel()
        check = Task { [weak self] in
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let self, await self.hasNoApp() else { return }
            }
            self?.closeAfterApp()
        }
    }

    private func hasNoApp() async -> Bool {
        guard let display = run?.server.displayId, let tasks = try? await link.run("am stack list").text else { return false }
        return Self.tasks(on: display, in: tasks).isEmpty
    }

    /// The stacks with an app in them on a display, from Android's list:
    ///
    ///     RootTask id=298 bounds=[0,0][800,1560] displayId=3 userId=0
    ///       taskId=298: com.android.deskclock/com.android.deskclock.DeskClock …
    nonisolated static func tasks(on display: Int, in list: String) -> [Int] {
        var stack: Int?
        var found: [Int] = []
        for line in list.split(whereSeparator: \.isNewline) {
            if let match = line.firstMatch(of: #/(?:RootTask|Stack) id=(\d+).*displayId=(\d+)/#) {
                stack = Int(match.2) == display ? Int(match.1) : nil
            } else if let id = stack, line.contains(#/taskId=\d+: \S+\/\S+/#), !found.contains(id) {
                found.append(id)
            }
        }
        return found
    }

    private func closeAfterApp() {
        guard isLive else { return }
        let ranForAWhile = liveSince.map { Date().timeIntervalSince($0) > 4 } ?? false
        phase = .appClosed
        stopRecording()
        task?.cancel()
        task = nil
        run?.stop()
        letGo()
        if ranForAWhile { onAppClosed?() }
    }

    // MARK: - Recording

    /// Since when the window is being filmed.
    private(set) var recordingSince: Date?
    /// Called once a film is on the disk, or couldn't be saved.
    @ObservationIgnored var onRecorded: ((Recorder.Result) -> Void)?
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var listeners: SoundListeners?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// How many films of all windows aren't on the disk yet.
    private(set) static var unsavedFilms = 0 {
        didSet { MacPower.shared.set(.recording, unsavedFilms > 0) }
    }

    /// Films what the window shows, and the phone's sound if it plays on this
    /// Mac. `nextFile` names a file; there are several if the picture turns.
    func startRecording(with sound: SoundListeners?, nextFile: @escaping @Sendable () -> URL) {
        guard recorder == nil, isLive else { return }
        let recorder = Recorder(hasSound: sound != nil, nextFile: nextFile) { [weak self] in
            Background.main { [weak self] in self?.stopRecording() }
        }
        self.recorder = recorder
        listeners = sound
        Self.unsavedFilms += 1
        recordingSince = Date()
        watchedChanged()
        output.film(with: recorder)
        sound?.add(recorder)
    }

    func stopRecording() {
        guard let recorder else { return }
        output.film(with: nil)
        listeners?.remove(recorder)
        self.recorder = nil
        listeners = nil
        recordingSince = nil
        watchedChanged()
        let earlier = saving
        saving = Task {
            await earlier?.value
            let result = await recorder.finish()
            Self.unsavedFilms -= 1
            onRecorded?(result)
        }
    }

    // MARK: - Screenshot

    /// The phone's screen exactly as it is, or an app's newest picture.
    func screenshot() async -> Data? {
        if content == .screen, let serial = route?.serial {
            let client = self.client
            let png = try? await Background.run { try client.run("screencap -p", on: serial).output }
            if let png, png.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return png }
        }
        guard let image = output.image() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// Something in an app that Android can show, such as a chat.
nonisolated struct AppPlace: Equatable, Sendable {
    var action = "android.intent.action.VIEW"
    let url: String
    var type: String?
    var flags: String?

    /// What Android's settings say about an app. In a task of its own, or an
    /// earlier app's page could come up instead.
    static func details(of app: PhoneApp) -> AppPlace {
        AppPlace(action: "android.settings.APPLICATION_DETAILS_SETTINGS", url: "package:\(app.package)", flags: "0x10008000")
    }

    /// The chat with somebody, by what the app keeps in the phone's contacts.
    static func chat(_ entry: ChatEntry) -> AppPlace { AppPlace(url: "content://com.android.contacts/data/\(entry.row)", type: entry.type) }

    /// Text messages with a number.
    static func texts(with number: String) -> AppPlace {
        AppPlace(action: "android.intent.action.SENDTO", url: "smsto:\(PhoneNumber.dialable(number) ?? number)")
    }

    func command(in package: String, on display: Int) -> String {
        let kind = type.map { " -t \(ADBClient.quote($0))" } ?? ""
        return "am start --display \(display) -p \(package) -a \(action) -d \(ADBClient.quote(url))\(kind)" + (flags.map { " -f \($0)" } ?? "")
    }
}

#if DEBUG
extension MirrorSession {
    /// A still instead of a phone, for screenshots and design work.
    func showDemo(_ picture: CVPixelBuffer?, phase: Phase = .live) {
        self.phase = phase
        route = link.route
        guard let picture else { return }
        pictureSize = CGSize(width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture))
        hasPicture = true
        output.show(picture)
    }

    func showRecording(since date: Date?) { recordingSince = date }
    func showNumbers(_ new: MirrorRun.Numbers?) { numbers = new }
}
#endif

/// How to get text into Android, whose injected keyboard only knows a US layout
/// with accents.
nonisolated enum TypedText {
    nonisolated enum Part: Equatable {
        case keys(String)
        case enter, tab
        case paste(String)
    }

    /// From KeyComposition.java in scrcpy 5.2.
    private static let accented = Set("ÀÈÌÒÙàèìòùǸǹẀẁỲỳÁÉÍÓÚÝáéíóúýĆćĹĺŃńŔŕŚśŹźǴǵḰḱḾḿṔṕẂẃÂÊÎÔÛâêîôûĈĉĜĝĤĥĴĵŜŝŴŵŶŷẐẑÃÑÕãñõĨĩŨũẼẽỸỹÄËÏÖÜäëïöüÿŸḦḧẄẅẌẍẗ")

    static func parts(of text: String) -> [Part] {
        var parts: [Part] = []
        for character in text.precomposedStringWithCanonicalMapping {
            switch character {
            case "\n", "\r", "\r\n": parts.append(.enter)
            case "\t": parts.append(.tab)
            default:
                let isTypable = character.asciiValue.map { (0x20...0x7E).contains($0) } ?? accented.contains(character)
                switch (parts.last, isTypable) {
                case (.keys(let before)?, true): parts[parts.count - 1] = .keys(before + String(character))
                case (.paste(let before)?, false): parts[parts.count - 1] = .paste(before + String(character))
                case (_, true): parts.append(.keys(String(character)))
                case (_, false): parts.append(.paste(String(character)))
                }
            }
        }
        return parts
    }
}

/// Text that was pasted into the phone only to type it. The phone's KDE Connect
/// sees it on the clipboard and sends it over; without this it would replace
/// what the user has on the Mac's clipboard.
nonisolated final class PastedText: @unchecked Sendable {
    static let shared = PastedText()

    private let lock = NSLock()
    private var texts: [(text: String, date: Date)] = []

    func remember(_ text: String) {
        lock.withLock {
            texts.append((text, Date()))
            if texts.count > 20 { texts.removeFirst() }
        }
    }

    func contains(_ text: String) -> Bool {
        lock.withLock { texts.contains { $0.text == text && Date().timeIntervalSince($0.date) < 30 } }
    }
}
