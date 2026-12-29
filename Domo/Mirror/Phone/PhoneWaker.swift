//
//  PhoneWaker.swift
//  Domo
//
//  Keeps a phone awake for its apps in this Mac's windows, with its own screen
//  dark. On many versions of Android the display made for an app is only on, or
//  only takes touches, while the phone is awake, and a phone in a pocket isn't.
//

import Foundation
import Observation

/// What Android says about being awake.
nonisolated struct PowerReport: Equatable, Sendable {
    var isAwake = false
    /// When it last woke up, on the phone's own clock. As long as this stays
    /// the same, nobody else has woken it.
    var wake = 0
    /// Seconds since then, and since it last went to sleep.
    var sinceWake = TimeInterval.infinity
    var sinceSleep = TimeInterval.infinity
    /// Somebody pressed its power button; it didn't doze off by itself.
    var wasTurnedOff = false

    static let command = "dumpsys power 2>/dev/null | grep -E '^ *(mWakefulness|mLastWakeTime|mLastSleepTime|mLastSleepReason)='"

    ///     mWakefulness=Dozing
    ///     mLastWakeTime=10207871 (5750421 ms ago)
    ///     mLastSleepTime=15466508 (491784 ms ago)
    ///     mLastSleepReason=power_button
    static func parse(_ text: String) -> PowerReport? {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            // Further down, the report uses some of the names for other things.
            guard values[name] == nil else { continue }
            values[name] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        guard let state = values["mWakefulness"] else { return nil }

        func moment(_ name: String) -> (time: Int, ago: TimeInterval)? {
            guard let match = values[name]?.firstMatch(of: #/^(\d+)(?: \((\d+) ms ago\))?/#), let time = Int(match.1) else { return nil }
            let ago = match.2.flatMap { Double($0) } ?? 0
            return (time, ago / 1000)
        }
        var report = PowerReport()
        // A screen saver counts too: the power button would end it.
        report.isAwake = state == "Awake" || state == "Dreaming"
        if let wake = moment("mLastWakeTime") { (report.wake, report.sinceWake) = (wake.time, wake.ago) }
        if let sleep = moment("mLastSleepTime") { report.sinceSleep = sleep.ago }
        report.wasTurnedOff = values["mLastSleepReason"] == "power_button"
        return report
    }
}

@Observable
final class PhoneWaker {
    /// The phone went to sleep, and its apps stand still.
    private(set) var isAsleep = false

    /// Seconds for the phone's owner to press the power button again. A phone
    /// that is awake in the dark goes to sleep at the first press, and only
    /// lights up at the second.
    @ObservationIgnored var patience = 5.0
    /// Seconds the phone is kept awake after its last window was closed or covered.
    @ObservationIgnored var grace = 10.0

    @ObservationIgnored private unowned let link: PhoneLink
    @ObservationIgnored private let client: ADBClient
    /// The windows with an app in them, and whether anybody can see them.
    @ObservationIgnored private var windows: [UUID: Bool] = [:]
    @ObservationIgnored private var lastNeeded = Date.distantPast
    @ObservationIgnored private var lastInput = Date.distantPast

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// Has the phone looked after now rather than in a while.
    @ObservationIgnored private var trigger: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var events: ScreenEvents?

    @ObservationIgnored private var helper: WakeHelper?
    /// Which of the phone's wakes was this Mac's doing.
    @ObservationIgnored private var ownWake: Int?
    @ObservationIgnored private var darkensUntil = Date.distantPast
    @ObservationIgnored private var attempts = 0
    @ObservationIgnored private var lastAttempt = Date.distantPast

    init(link: PhoneLink, client: ADBClient) {
        self.link = link
        self.client = client
    }

    /// The phone is awake because of this Mac, behind a dark screen.
    var isHolding: Bool { helper != nil }

    // MARK: - Windows

    /// A window is about to show one of the phone's apps.
    func join(_ window: UUID, isVisible: Bool) {
        guard link.facts?.appsNeedPhoneAwake == true, windows[window] == nil else { return }
        windows[window] = isVisible
        windowsChanged()
    }

    func setVisible(_ isVisible: Bool, _ window: UUID) {
        guard let before = windows[window], before != isVisible else { return }
        windows[window] = isVisible
        windowsChanged()
    }

    func leave(_ window: UUID) {
        if windows.removeValue(forKey: window) != nil { windowsChanged() }
    }

    /// Someone clicks or types in one of the windows, and shouldn't have to wait.
    func noticeInput() {
        lastInput = Date()
        if isAsleep { trigger?.yield() }
    }

    /// Domo quits, so there is no use in waiting for another window.
    func finish() async {
        windows = [:]
        grace = 0
        trigger?.yield()
        await task?.value
    }

    private var isNeeded: Bool { windows.values.contains(true) }

    private func windowsChanged() {
        lastNeeded = Date()
        if isNeeded {
            lastInput = Date()
            start()
        }
        trigger?.yield()
    }

    // MARK: - Watching over the phone

    private func start() {
        guard task == nil else { return }
        let (signals, trigger) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.trigger = trigger
        // Keeps the link itself around too, until this is done with it.
        let link = self.link
        link.hold()
        task = Task {
            for await _ in signals {
                guard let pause = await look() else { break }
                timer?.cancel()
                timer = Task {
                    try? await Task.sleep(for: .seconds(pause))
                    if !Task.isCancelled { trigger.yield() }
                }
            }
            timer?.cancel()
            events?.stop()
            events = nil
            self.trigger = nil
            task = nil
            link.release()
            // A window may have opened just now.
            if isNeeded { start() }
        }
        trigger.yield()
    }

    /// Returns when to look again, or nil when the phone is on its own from now on.
    private func look() async -> Double? {
        let unused = isNeeded ? 0 : Date().timeIntervalSince(lastNeeded)
        guard isNeeded || unused < grace else {
            await letGo()
            return nil
        }
        let pause = await tend()
        return isNeeded ? pause : min(pause, max(grace - unused, 0.1))
    }

    private func tend() async -> Double {
        guard let route = link.route else {
            // Out of reach. Without its helper it dozes off by itself.
            dropHelper()
            events?.stop()
            events = nil
            return 1
        }
        listen(on: route)
        guard let report = try? await link.powerReport() else { return 2 }
        guard report.isAwake else { return await wake(on: route, after: report) }

        attempts = 0
        if isAsleep { isAsleep = false }
        guard let helper else {
            // Its owner uses it, and may do so in peace. Or it's still in the
            // dark from before, and nobody has touched it.
            guard ownWake == report.wake else {
                ownWake = nil
                return 8
            }
            await hold(on: route)
            return 1
        }
        guard report.wake == ownWake ?? report.wake else {
            DomoLog("[Mirror] \(link.name) was picked up")
            dropHelper()
            ownWake = nil
            return 8
        }
        ownWake = report.wake
        if helper.hasEnded {
            await hold(on: route)
            return 1
        }
        guard Date() < darkensUntil else { return 8 }
        // Screens take a moment to turn on, and may do so after they were
        // told to stay dark.
        helper.darken()
        return 1
    }

    private func wake(on route: PhoneRoute, after report: PowerReport) async -> Double {
        dropHelper()
        ownWake = nil
        if !isAsleep { isAsleep = true }
        let left = patience - report.sinceSleep
        if report.wasTurnedOff, left > 0, lastInput < Date().addingTimeInterval(-report.sinceSleep) { return left + 0.05 }
        // If it won't wake up, there's no point in trying all the time.
        guard attempts < 3 || Date().timeIntervalSince(lastAttempt) > 30 else { return 8 }
        await hold(on: route)
        return 0.5
    }

    /// Wakes the phone if need be, and keeps it awake in the dark.
    private func hold(on route: PhoneRoute) async {
        // The last window may be closed already.
        guard isNeeded else { return }
        attempts += 1
        lastAttempt = Date()
        var options = ScrcpyOptions()
        options.video = nil
        options.wakesPhone = true
        // If the connection is lost, the screen stays dark until the phone
        // goes to sleep, rather than lighting up in a pocket.
        options.cleansUp = false
        let request = options, client = self.client
        do {
            let server = try await Background.run { try ScrcpyServer.start(request, on: route.serial, adb: client) }
            dropHelper()
            let new = WakeHelper(server)
            new.darken()
            helper = new
            darkensUntil = Date().addingTimeInterval(2.5)
        } catch {
            DomoLog("[Mirror] \(link.name) couldn't be woken: \(error.localizedDescription)")
        }
    }

    /// Nobody looks at the phone's apps any more. When they are closed it goes
    /// back to sleep now, and otherwise when its own time is up.
    private func letGo() async {
        if windows.isEmpty, helper != nil || ownWake != nil, link.isOnline,
           let report = try? await link.powerReport(), report.isAwake, report.wake == ownWake ?? report.wake {
            try? await link.putToSleep()
        }
        dropHelper()
        if windows.isEmpty { ownWake = nil }
        if isAsleep { isAsleep = false }
    }

    private func dropHelper() {
        helper?.stop()
        helper = nil
    }

    /// The phone says when its screen goes on or off. One that keeps no such
    /// log is only asked now and then.
    private func listen(on route: PhoneRoute) {
        if let events, events.serial == route.serial, !events.hasEnded || Date().timeIntervalSince(events.start) < 30 { return }
        events?.stop()
        let trigger = self.trigger
        events = ScreenEvents(serial: route.serial, client: client) { trigger?.yield() }
    }

    // MARK: - Its own screen

    /// A call comes in, and the phone should show it as if it had been asleep.
    func lightUp() {
        guard let helper else { return }
        self.helper = nil
        ownWake = nil
        helper.light()
        Task {
            try? await Task.sleep(for: .seconds(1))
            helper.stop()
        }
    }

    /// Somebody pressed the power button in an app's window. The phone's own
    /// screen lights up, or goes dark while its apps go on.
    func pressPower() {
        guard link.facts?.appsNeedPhoneAwake == true else {
            // Apps don't mind when this phone sleeps.
            let link = self.link
            Task { try? await link.run("input keyevent 26", timeout: 3) }
            return
        }
        if helper != nil { return lightUp() }
        Task {
            guard let report = try? await link.powerReport(), report.isAwake else { return noticeInput() }
            // Held like a phone that this Mac woke up, in the dark.
            ownWake = report.wake
            trigger?.yield()
        }
    }

    /// A window with the phone's screen closed, and may have turned it on.
    func darkenAgain() {
        guard helper != nil else { return }
        darkensUntil = Date().addingTimeInterval(3)
        trigger?.yield()
    }
}

/// scrcpy's helper without pictures or sound. It tells Android every few
/// seconds that somebody is there, and can switch the screen off without
/// Android noticing.
nonisolated private final class WakeHelper: Sendable {
    private let server: ScrcpyServer
    private let channel: ControlChannel

    init(_ server: ScrcpyServer) {
        self.server = server
        channel = ControlChannel(server.control) { _ in }
    }

    var hasEnded: Bool { server.hasEnded }
    func darken() { channel.send(.setScreenPower(false)) }
    func light() { channel.send(.setScreenPower(true)) }

    func stop() {
        channel.close()
        server.stop()
    }
}

/// Follows the lines about the screen in the phone's event log.
nonisolated private final class ScreenEvents: @unchecked Sendable {
    let serial: String
    let start = Date()
    private let client: ADBClient
    private let lock = NSLock()
    private var shell: ShellStream?
    private var isStopped = false
    private var isOver = false

    init(serial: String, client: ADBClient, onEvent: @escaping @Sendable () -> Void) {
        self.serial = serial
        self.client = client
        Background.thread("phone.screen") { [self] in
            follow(onEvent)
            lock.withLock { isOver = true }
        }
    }

    var hasEnded: Bool { lock.withLock { isOver } }

    private func follow(_ onEvent: () -> Void) {
        guard let socket = try? client.open("shell,v2,raw:exec logcat -b events -v raw -T 1 -s screen_toggled", on: serial) else { return }
        let shell = ShellStream(socket)
        let goesOn = lock.withLock { () -> Bool in
            self.shell = shell
            return !isStopped
        }
        guard goesOn else { return shell.close() }
        while let packet = try? shell.next() {
            if case .output = packet { onEvent() }
        }
    }

    func stop() {
        lock.withLock {
            isStopped = true
            shell?.close()
        }
    }
}
