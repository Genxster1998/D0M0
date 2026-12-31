//
//  MirrorCenter.swift
//  Domo
//
//  Every open mirror window, and what they share: a phone's apps and its sound.
//

import AppKit
import Observation

/// A window that others stay clear of: a phone's, or one that scans with it.
protocol PlacedWindow: AnyObject {
    var frame: CGRect { get }
    /// Nobody moved it or changed its size since Domo put it there.
    var isWherePut: Bool { get }
    var takesRoom: Bool { get }
    func put(at frame: CGRect, animated: Bool)
}

@Observable
final class MirrorCenter {
    static let shared = MirrorCenter()

    private(set) var windows: [MirrorWindowController] = []

    @ObservationIgnored private let settings = MirrorSettings.shared
    // By link, as a phone that was forgotten gets another one when it's back.
    @ObservationIgnored private var catalogs: [ObjectIdentifier: AppCatalog] = [:]
    @ObservationIgnored private var directories: [ObjectIdentifier: PhoneDirectory] = [:]
    @ObservationIgnored private var sounds: [ObjectIdentifier: PhoneSound] = [:]
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// Follows adb's phones, while mirroring is on.
    func start() {
        if settings.isEnabled { PhoneLinkCenter.shared.start() }
        SyncRecovery.shared.start()
        MacPower.shared.start()
        DockIcons.shared.start()
        watchEnabled()
        watchSettings()
    }

    private func watchEnabled() {
        withObservationTracking { _ = settings.isEnabled } onChange: { [weak self] in
            Background.main { [weak self] in
                guard let self else { return }
                if self.settings.isEnabled {
                    PhoneLinkCenter.shared.start()
                } else {
                    self.closeAll()
                    ScanCenter.shared.closeAll()
                    PhoneLinkCenter.shared.stop()
                }
                self.watchEnabled()
            }
        }
    }

    // MARK: - Windows

    func window(showing content: MirrorSession.Content, on link: PhoneLink) -> MirrorWindowController? {
        windows.first { $0.session.link === link && $0.session.content.key == content.key }
    }

    /// Goes to the window that shows it, or opens one. An app may be asked to
    /// go somewhere in it, such as to a chat.
    func open(_ content: MirrorSession.Content, on link: PhoneLink, at place: AppPlace? = nil) {
        MenuPanel.close()
        DomoService.shared.shizukuPlugin.askIfNeeded(for: link)
        if let app = content.app { catalog(for: link).markOpened(app) }
        if let open = window(showing: content, on: link) {
            show(open)
            if let place { open.session.go(to: place) }
            return
        }

        let session = MirrorSession(link: link, content: content, client: PhoneLinkCenter.shared.client, settings: settings)
        let controller = MirrorWindowController(session: session, frame: newFrame(for: content, on: link), settings: settings)
        controller.onClose = { [weak self] closed in
            guard let self else { return }
            windows.removeAll { $0 === closed }
            DockIcons.shared.windowClosed(closed)
            stayAwake()
            updateSound(of: link)
        }
        session.mayRest = { [weak self] in self?.sounds[ObjectIdentifier(link)]?.isHeard != true }
        session.onRest = { [weak self] in self?.updateSound(of: link) }
        if let place { session.go(to: place) }
        windows.append(controller)
        stayAwake()
        AppPresence.shared.windowOpens()
        NSApp.activate()
        controller.show()
        DockIcons.shared.windowOpened(controller)
        updateSound(of: link)
    }

    /// The app that a notification is from. False if there's no window to be
    /// had: for a phone out of reach, or for what isn't an app to open.
    func open(package: String?, of deviceId: String) -> Bool {
        guard settings.isEnabled, let package, !package.isEmpty, let link = PhoneLinkCenter.shared.link(for: deviceId), link.isWithinReach else { return false }
        let catalog = catalog(for: link), app = catalog.app(package)
        // Before the phone has told its apps, any may be one.
        guard app != nil || catalog.apps.isEmpty else { return false }
        open(.app(app ?? PhoneApp(package: package, activity: "", name: PhoneApp.guessedName(for: package))), on: link)
        return true
    }

    /// An app's page in the phone's settings, in a window.
    func openSettings(of app: PhoneApp, on link: PhoneLink) {
        let settings = catalog(for: link).app(Self.settingsPackage) ?? PhoneApp(package: Self.settingsPackage, activity: "", name: "Settings")
        open(.app(settings), on: link, at: .details(of: app))
    }

    private static let settingsPackage = "com.android.settings"

    /// Brings a window to the front, and what's in it back to life.
    func show(_ controller: MirrorWindowController) {
        switch controller.session.phase {
        case .appClosed, .failed: controller.session.startOver()
        default: break
        }
        NSApp.activate()
        if controller.window.isMiniaturized { controller.window.deminiaturize(nil) }
        controller.window.makeKeyAndOrderFront(nil)
    }

    func closeAll() { windows.forEach { $0.window.close() } }

    /// Domo quits: closes the phone's apps along with their windows, and
    /// puts a phone that was only awake for them back to sleep.
    func closeForQuitting() async {
        let sessions = windows.map(\.session)
        closeAll()
        for session in sessions { await session.finished() }
        var links: [PhoneLink] = []
        for link in sessions.map(\.link) where !links.contains(where: { $0 === link }) { links.append(link) }
        for link in links { await link.waker.finish() }
    }

    /// Side by side around the middle of the screen, in the order they were
    /// opened, and smaller if they don't fit otherwise.
    func arrange() {
        guard let room = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let shown = windows.filter { !$0.model.isFullScreen }
        shown.forEach { if $0.window.isMiniaturized { $0.window.deminiaturize(nil) } }
        let frames = MirrorPlacement.rows(in: room) { scale in shown.map { $0.size(at: scale) } }
        for (controller, frame) in zip(shown, frames) { controller.put(at: frame, animated: true) }
    }

    /// Every window that takes up room.
    private var neighbours: [any PlacedWindow] {
        let phones: [any PlacedWindow] = windows, scans: [any PlacedWindow] = ScanCenter.shared.windows
        return (phones + scans).filter { $0.takesRoom }
    }

    /// What a window has to stay clear of.
    func frames(besides controller: MirrorWindowController) -> [CGRect] {
        neighbours.filter { $0 !== controller }.map { $0.frame }
    }

    /// Domo's own windows, the main one and Settings. It's good to see them
    /// next to a phone, but they are large.
    var ownFrames: [CGRect] {
        let phones: [NSWindow] = windows.map { $0.window }, scans: [NSWindow] = ScanCenter.shared.windows.map { $0.window }
        return NSApp.windows.filter { window in
            AppPresence.counts(window) && window.isVisible && !window.isMiniaturized && window.isOnActiveSpace && !window.styleMask.contains(.fullScreen)
                && !(phones + scans).contains { $0 === window }
        }.map(\.frame)
    }

    // MARK: - Energy

    /// The phone ends the connection when it doesn't hear from this Mac, so
    /// macOS mustn't slow the app down behind other windows.
    private func stayAwake() {
        if windows.isEmpty {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            watching?.cancel()
            watching = nil
            MacPower.shared.set(.display, false)
        } else if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "A phone is in a window")
            watching = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tendDisplay()
                    try? await Task.sleep(for: .seconds(5), tolerance: .seconds(2))
                }
            }
        }
    }

    /// Whoever watches a film on the phone touches neither the phone nor the Mac.
    private func tendDisplay() {
        let seen = windows.map(\.session).filter { $0.isVisible && $0.isLive }
        let isNeeded = switch settings.displayWatch {
        case .never: false
        case .playing: seen.contains { sounds[ObjectIdentifier($0.link)]?.isHeard == true }
        case .always: !seen.isEmpty
        }
        MacPower.shared.set(.display, isNeeded)
    }

    func macSleeps() { windows.forEach { $0.session.macSleeps() } }
    func macWoke() { windows.forEach { $0.session.macWoke() } }

    // MARK: - Places

    /// What the Mac's screens have room for, the one in use first.
    private var rooms: [CGRect] {
        let screens = NSScreen.screens, main = NSScreen.main ?? screens.first
        let rooms = ([main].compactMap { $0 } + screens.filter { $0 !== main }).map(\.visibleFrame)
        return rooms.isEmpty ? [CGRect(x: 0, y: 0, width: 1440, height: 860)] : rooms
    }

    /// Where one more window goes: in the middle, or as near to it as it gets.
    /// Others may have to move for that. `sizes` are the ones it may have, the
    /// best one first.
    func place(for sizes: [CGSize]) -> CGRect {
        let others = neighbours
        let plan = MirrorPlacement.plan(for: sizes, beside: others.map { .init(frame: $0.frame, isFixed: !$0.isWherePut) }, sparing: ownFrames, in: rooms)
        for (index, frame) in plan.moves { others[index].put(at: frame, animated: true) }
        return plan.frame
    }

    private func newFrame(for content: MirrorSession.Content, on link: PhoneLink) -> CGRect {
        let rooms = rooms, room = rooms[0]
        // What the title bar and the side buttons take, if they stay.
        let extra = CGSize(width: settings.railMode == .pinned ? Appearance.shared.buttonSize.side + 2 * RailLayout.padding : 0,
                           height: settings.barMode == .pinned ? MirrorMetrics.barHeight : 0)
        let saved = settings.frame(for: content.key)
        var picture: CGSize
        if content == .screen {
            // Phones start upright, whatever the window's shape was last time.
            var ratio = 9.0 / 20
            if let facts = link.facts, facts.width > 0, facts.height > 0 { ratio = Double(min(facts.width, facts.height)) / Double(max(facts.width, facts.height)) }
            let long = saved.map { max($0.width - extra.width, $0.height - extra.height) } ?? min(room.height * 0.9, 840)
            let height = min(long, room.height - extra.height)
            picture = CGSize(width: height * ratio, height: height)
        } else {
            // At first an app has as much room as on the phone's own screen,
            // which some count on.
            var own = CGSize(width: 411, height: 914)
            if let facts = link.facts, facts.width > 0, facts.height > 0, facts.density > 0 {
                own = CGSize(width: Double(facts.width * 160) / Double(facts.density), height: Double(facts.height * 160) / Double(facts.density))
            }
            let zoom = content.app.map { settings.zoom(for: $0.package) } ?? 1
            picture = saved.map { CGSize(width: $0.width - extra.width, height: $0.height - extra.height) }
                ?? CGSize(width: (own.width * zoom).rounded(), height: min((own.height * zoom).rounded(), room.height * 0.9 - extra.height))
            picture.width = min(picture.width, room.width - extra.width)
            picture.height = min(picture.height, room.height - extra.height)
        }
        func size(_ scale: CGFloat) -> CGSize {
            CGSize(width: (picture.width * scale).rounded() + extra.width, height: (picture.height * scale).rounded() + extra.height)
        }

        if settings.keepsPlaces, let saved {
            let frame = CGRect(origin: CGPoint(x: saved.minX, y: saved.maxY - size(1).height), size: size(1))
            let isOnScreen = rooms.contains { $0.intersection(frame).width > 80 && $0.intersection(frame).height > 80 }
            if isOnScreen, !neighbours.contains(where: { $0.frame.intersects(frame) }) { return frame }
        }
        return place(for: stride(from: 1, through: 0.6, by: -0.05).map { size($0) })
    }

    // MARK: - Shared by a phone's windows

    func catalog(for link: PhoneLink) -> AppCatalog {
        if let catalog = catalogs[ObjectIdentifier(link)] { return catalog }
        let catalog = AppCatalog(link: link, client: PhoneLinkCenter.shared.client)
        catalogs[ObjectIdentifier(link)] = catalog
        return catalog
    }

    func directory(for link: PhoneLink) -> PhoneDirectory {
        if let directory = directories[ObjectIdentifier(link)] { return directory }
        let directory = PhoneDirectory(link: link)
        directories[ObjectIdentifier(link)] = directory
        return directory
    }

    func sound(of link: PhoneLink) -> PhoneSound {
        if let sound = sounds[ObjectIdentifier(link)] { return sound }
        let sound = PhoneSound(link: link, client: PhoneLinkCenter.shared.client, settings: settings)
        sounds[ObjectIdentifier(link)] = sound
        return sound
    }

    private func updateSound(of link: PhoneLink) {
        sound(of: link).update(isNeeded: windows.contains { $0.session.link === link && !$0.session.isResting })
    }

    private func watchSettings() {
        withObservationTracking {
            _ = (settings.quality, settings.sound, settings.tuning, MacPower.shared.strain)
        } onChange: { [weak self] in
            Background.main { [weak self] in
                self?.settingsChanged()
                self?.watchSettings()
            }
        }
    }

    /// Whoever drags a slider or types a number isn't done with the first step.
    private func settingsChanged() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            sounds.values.forEach { $0.takeUpSettings() }
            windows.forEach { $0.session.takeUpSettings() }
        }
    }
}
