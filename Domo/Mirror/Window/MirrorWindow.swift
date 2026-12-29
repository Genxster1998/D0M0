//
//  MirrorWindow.swift
//  Domo
//
//  A window with the phone's picture in it. The title bar is the Mac's, and the
//  buttons for the phone are at the side. Either can stay, come out when the
//  pointer gets to its edge, or be gone for good.
//

import AppKit
import Observation
import SwiftUI
import UserNotifications

/// What the title bar, the side buttons and the messages over the picture show.
@Observable
final class MirrorWindowModel {
    let session: MirrorSession
    let settings: MirrorSettings
    fileprivate(set) var bar = MirrorLayout.Place.beside
    fileprivate(set) var rail = MirrorLayout.Place.away
    fileprivate(set) var isOnTop = false
    fileprivate(set) var isFullScreen = false
    fileprivate(set) var note: Note?
    var isShowingApps = false {
        didSet { if !isShowingApps { window?.pointerMoved() } }
    }

    @ObservationIgnored fileprivate weak var window: MirrorWindowController?

    struct Note: Equatable {
        var text: String
        var symbol: String
        /// Clicking the note shows these in Finder.
        var files: [URL] = []
        var isBusy = false
    }

    init(session: MirrorSession, settings: MirrorSettings = .shared) {
        self.session = session
        self.settings = settings
        isOnTop = settings.keepsOnTop
    }

    func railLayout(room: CGFloat) -> RailLayout {
        let kind = session.content.kind, look = Appearance.shared
        return RailLayout(MirrorAction.rail(for: kind, showing: settings.buttons[kind] ?? []), button: look.buttonSize.side,
                          spacing: look.buttons.spacing, room: room)
    }

    func perform(_ action: MirrorAction) { window?.perform(action) }
    func keepRail(_ stays: Bool) { settings.railMode = stays ? .pinned : .autoHide }
    func startOver() { window?.session.startOver() }
    func open(_ app: PhoneApp) {
        isShowingApps = false
        MirrorCenter.shared.open(.app(app), on: session.link)
    }

    func show(_ new: Note?) { window?.show(new) }
}

final class MirrorPanel: NSWindow {
    // With the title bar hidden these would only beep, as there are no buttons
    // to press.
    override func performClose(_ sender: Any?) {
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }
    override func performMiniaturize(_ sender: Any?) { miniaturize(sender) }
}

/// The title bar or the side buttons, while they hide: they come out when the
/// pointer gets to their edge, and go away a moment after it left.
private final class EdgePart {
    private(set) var isOut = false
    private var hiding: Task<Void, Never>?
    private let isHeld: () -> Bool
    private let onChange: () -> Void

    /// `isHeld` tells of an open menu, which keeps it out.
    init(isHeld: @escaping () -> Bool, onChange: @escaping () -> Void) {
        self.isHeld = isHeld
        self.onChange = onChange
    }

    func pointerMoved(isAtEdge: Bool, isOver: Bool) {
        if !isOut {
            if isAtEdge { set(out: true) }
        } else if isOver || isHeld() {
            stop()
        } else if hiding == nil {
            hide(after: 0.5)
        }
    }

    func set(out: Bool) {
        guard isOut != out else { return }
        isOut = out
        onChange()
    }

    func hide(after seconds: Double) {
        stop()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            hiding = nil
            guard !isHeld() else { return hide(after: 0.5) }
            set(out: false)
        }
    }

    func stop() {
        hiding?.cancel()
        hiding = nil
    }
}

final class MirrorWindowController: NSObject, NSWindowDelegate, PlacedWindow {
    let session: MirrorSession
    let model: MirrorWindowModel
    let window: MirrorPanel
    private let settings: MirrorSettings
    private let picture: PictureView
    let stage: MirrorStage
    private var noting: Task<Void, Never>?
    /// Where Domo put the window last.
    private var place = CGRect.zero
    /// How many times it's on its way there.
    private var slides = 0
    var onClose: ((MirrorWindowController) -> Void)?

    private lazy var bar = EdgePart(isHeld: { RunLoop.main.currentMode == .eventTracking }, onChange: { [weak self] in self?.arrange(animated: true) })
    private lazy var rail = EdgePart(isHeld: { [weak self] in self?.model.isShowingApps == true || RunLoop.main.currentMode == .eventTracking },
                                     onChange: { [weak self] in self?.arrange(animated: true) })

    init(session: MirrorSession, frame: CGRect, settings: MirrorSettings = .shared) {
        self.session = session
        self.settings = settings
        model = MirrorWindowModel(session: session, settings: settings)
        picture = PictureView(session: session)
        stage = MirrorStage(picture: picture, model: model)
        window = MirrorPanel(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        super.init()

        model.window = self
        window.contentView = stage
        window.delegate = self
        window.title = session.title
        // The bar in the stage shows it.
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = CGSize(width: 200, height: 240)
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.level = model.isOnTop ? .floating : .normal
        window.tabbingMode = .disallowed
        window.setFrame(frame, display: false)
        place = frame

        stage.onPointer = { [weak self] in self?.pointerMoved() }
        picture.onFiles = { [weak self] in self?.take($0) }
        picture.onShortcut = { [weak self] in self?.handle($0) ?? false }
        session.onPictureSize = { [weak self] in self?.pictureChanged(wasRequested: $0) }
        session.onAppClosed = { [weak self] in self?.window.close() }
        session.onRecorded = { [weak self, title = session.title] in
            if let self, self.window.isVisible { self.show(MirrorWindowController.note(about: $0)) } else { MirrorWindowController.announce($0, of: title) }
        }
        // Windows don't count as covered while the Mac's own screens are off.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        dress()
        arrange(animated: false)
        watchSettings()
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(picture)
        session.start()
        // Show where things hide, once per window.
        if settings.railMode == .autoHide {
            rail.set(out: true)
            rail.hide(after: 2.2)
        }
        if settings.barMode == .autoHide {
            bar.set(out: true)
            bar.hide(after: 2.2)
        }
    }

    #if DEBUG
    /// For screenshots: the window as it is, without a phone behind it.
    func showDemo(railOut: Bool = false, barOut: Bool = false, note: MirrorWindowModel.Note? = nil) {
        window.makeKeyAndOrderFront(nil)
        rail.set(out: railOut)
        bar.set(out: barOut)
        model.note = note
        arrange(animated: false)
    }
    #endif

    // MARK: - Place

    var frame: CGRect { window.frame }

    var isWherePut: Bool {
        let frame = window.frame
        return abs(frame.minX - place.minX) < 2 && abs(frame.minY - place.minY) < 2 && abs(frame.width - place.width) < 2 && abs(frame.height - place.height) < 2
    }

    var takesRoom: Bool {
        (window.isVisible || NSApp.isHidden) && !window.isMiniaturized && !model.isFullScreen && (window.isOnActiveSpace || NSApp.isHidden)
    }

    /// The window's size with its picture at `scale`.
    func size(at scale: CGFloat) -> CGSize {
        let room = stage.plan.room, frame = window.frame
        return CGSize(width: ((frame.width - room.width) * scale).rounded() + room.width, height: ((frame.height - room.height) * scale).rounded() + room.height)
    }

    func put(at frame: CGRect, animated: Bool) {
        place = frame
        guard animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return window.setFrame(frame, display: true) }
        slides += 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.slides -= 1 }
        }
    }

    /// The same for changes that follow from others, such as the phone being
    /// turned. A place that somebody chose stays one.
    private func change(to frame: CGRect) {
        let wasPut = isWherePut
        if wasPut { place = frame }
        window.setFrame(frame, display: true)
        if wasPut { place = window.frame }
    }

    // MARK: - Size

    private func pictureChanged(wasRequested: Bool) {
        defer {
            stage.needsLayout = true
            stage.layoutSubtreeIfNeeded()
            picture.placePicture()
        }
        guard !wasRequested, !model.isFullScreen, session.pictureSize.width > 0 else { return }
        if session.content == .screen { fitScreen() } else if session.hasPicture, !session.matchesWindow { fitApp() }
    }

    /// Gives the window the shape of the phone's screen, keeping its longer side.
    private func fitScreen() {
        let size = session.pictureSize, room = stage.plan.room
        let current = CGSize(width: window.frame.width - room.width, height: window.frame.height - room.height)
        let ratio = size.width / size.height
        guard abs(current.width / current.height - ratio) > 0.01 else { return }
        let long = max(current.width, current.height)
        setPicture(ratio > 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: long * ratio, height: long))
    }

    /// An app turned its display, for a video say: follow it.
    private func fitApp() {
        setPicture(CGSize(width: session.pictureSize.width / session.pixelsPerPoint, height: session.pictureSize.height / session.pixelsPerPoint))
    }

    /// Resizes around the window's centre, within its screen. A window that
    /// Domo put somewhere stays clear of the others too.
    private func setPicture(_ size: CGSize) {
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let room = stage.plan.room
        let scale = min(1, (screen.width - room.width) / size.width, (screen.height - room.height) / size.height)
        let new = CGSize(width: (size.width * scale).rounded() + room.width, height: (size.height * scale).rounded() + room.height)
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        let others = MirrorCenter.shared.frames(besides: self)
        // One in front of the main window needn't go elsewhere because of it.
        let more = MirrorCenter.shared.ownFrames.filter { !$0.intersects(window.frame) }
        let free = isWherePut ? MirrorPlacement.spot(for: new, near: center, beside: others + more, in: screen)
            ?? MirrorPlacement.spot(for: new, near: center, beside: others, in: screen) : nil
        change(to: free ?? Self.within(screen, CGRect(x: center.x - new.width / 2, y: center.y - new.height / 2, width: new.width, height: new.height)))
    }

    private static func within(_ screen: CGRect, _ frame: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = max(min(frame.minX, screen.maxX - frame.width), screen.minX).rounded()
        frame.origin.y = max(min(frame.minY, screen.maxY - frame.height), screen.minY).rounded()
        return frame
    }

    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        guard session.content == .screen, !model.isFullScreen, session.pictureSize.width > 0 else { return size }
        let ratio = session.pictureSize.width / session.pictureSize.height
        let current = window.frame.size, room = stage.plan.room
        // Follow the side that is being dragged.
        if abs(size.width - current.width) > abs(size.height - current.height) {
            return CGSize(width: size.width, height: ((size.width - room.width) / ratio).rounded() + room.height)
        }
        return CGSize(width: ((size.height - room.height) * ratio).rounded() + room.width, height: size.height)
    }

    /// What zooming makes of the window: as tall as the screen, and as wide as
    /// the phone's picture wants it then.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame screen: NSRect) -> NSRect {
        var frame = window.frame
        frame.size = windowWillResize(window, to: CGSize(width: frame.width, height: screen.height))
        return Self.within(screen, frame)
    }

    /// Only a place and a size that somebody chose are worth remembering.
    private func saveFrame() {
        guard !model.isFullScreen, window.isVisible, slides == 0, !isWherePut else { return }
        settings.setFrame(window.frame, for: session.content.key)
    }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }
    func windowDidResignKey(_ notification: Notification) { picture.releaseKeys() }

    // In full screen, the Mac shows the title bar along with its menu bar.
    func windowWillEnterFullScreen(_ notification: Notification) {
        showMacsButtons(true, animated: false)
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        model.isFullScreen = true
        arrange(animated: false)
    }

    func windowDidExitFullScreen(_ notification: Notification) { leftFullScreen() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { leftFullScreen() }

    private func leftFullScreen() {
        model.isFullScreen = false
        window.titleVisibility = .hidden
        dress()
        arrange(animated: false)
    }

    func windowWillClose(_ notification: Notification) {
        rail.stop()
        bar.stop()
        noting?.cancel()
        session.finish()
        onClose?(self)
    }

    // MARK: - Out of sight

    private var areScreensAsleep = false

    @objc private func screensSlept() {
        areScreensAsleep = true
        visibilityChanged()
    }

    @objc private func screensWoke() {
        areScreensAsleep = false
        visibilityChanged()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { visibilityChanged() }

    private func visibilityChanged() {
        session.isVisible = window.occlusionState.contains(.visible) && !areScreensAsleep
    }

    // MARK: - Title bar and side buttons

    /// Every open window follows the settings.
    private func watchSettings() {
        withObservationTracking {
            _ = (settings.barMode, settings.railMode, settings.railSide, settings.buttons)
            _ = (Appearance.shared.backdrop, Appearance.shared.buttons, Appearance.shared.buttonSize)
        } onChange: { [weak self] in
            Background.main { [weak self] in
                self?.settingsChanged()
                self?.watchSettings()
            }
        }
    }

    private func settingsChanged() {
        let before = stage.plan.room
        dress()
        arrange(animated: false)
        // The picture keeps its size; the window makes room for what's new.
        let wider = stage.plan.room.width - before.width, taller = stage.plan.room.height - before.height
        if wider != 0 || taller != 0, !model.isFullScreen, let screen = window.screen {
            var frame = window.frame
            frame.size.width += wider
            frame.size.height += taller
            if settings.railSide == .left { frame.origin.x -= wider }
            change(to: Self.within(screen.visibleFrame, frame))
        }
        pointerMoved()
    }

    private func dress() {
        let style = Appearance.shared.backdrop
        stage.wear(style)
        if !model.isFullScreen { window.wear(style) }
    }

    private func arrange(animated: Bool) {
        model.bar = switch settings.barMode {
        case _ where model.isFullScreen: .away
        case .pinned: .beside
        case .autoHide: bar.isOut ? .over : .away
        case .hidden: .away
        }
        model.rail = switch settings.railMode {
        case .pinned where !model.isFullScreen: .beside
        case .pinned, .autoHide: rail.isOut ? .over : .away
        case .hidden: .away
        }
        stage.place(bar: model.bar, rail: model.rail, side: settings.railSide, animated: animated)
        showMacsButtons(model.bar != .away || model.isFullScreen, animated: animated)
    }

    /// The Mac's own title bar holds nothing but its three buttons. Without
    /// it, clicks at the top of the window go to the picture.
    private func showMacsButtons(_ isShown: Bool, animated: Bool) {
        guard let title = window.standardWindowButton(.closeButton)?.superview?.superview else { return }
        let wasHidden = title.isHidden
        title.isHidden = !isShown
        guard isShown, wasHidden, animated else { return }
        title.alphaValue = 0
        title.animator().alphaValue = 1
    }

    fileprivate func pointerMoved() {
        guard window.isVisible else { return }
        let point = stage.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let isInside = stage.bounds.contains(point), isFree = NSEvent.pressedMouseButtons == 0
        if settings.barMode == .autoHide, !model.isFullScreen {
            let distance = stage.bounds.height - point.y
            bar.pointerMoved(isAtEdge: isInside && isFree && distance <= MirrorMetrics.edge, isOver: isInside && distance <= MirrorMetrics.barHeight + 6)
        }
        if settings.railMode == .autoHide || settings.railMode == .pinned && model.isFullScreen {
            let distance = settings.railSide == .left ? point.x : stage.bounds.width - point.x
            rail.pointerMoved(isAtEdge: isInside && isFree && distance <= MirrorMetrics.edge,
                              isOver: isInside && distance <= stage.plan.railSize.width + MirrorMetrics.margin + 6)
        }
        if session.tuning.sendsPointer, stage.isOverPicture(point) { picture.hover(at: window.mouseLocationOutsideOfEventStream) }
    }

    // MARK: - Actions

    private func handle(_ event: NSEvent) -> Bool {
        guard let typed = event.charactersIgnoringModifiers?.lowercased().first else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let isShifted = modifiers == [.command, .shift]
        guard isShifted || modifiers == .command else { return false }
        // "+" is Shift-= on many keyboards.
        let key: Character = typed == "=" ? "+" : typed
        if let action = MirrorAction.allCases.first(where: { action in
            guard action.applies(to: session.content.kind), let shortcut = action.shortcut, shortcut.key == key else { return false }
            return shortcut.shifted == isShifted || key == "+"
        }) {
            perform(action)
            return true
        }
        switch (key, isShifted) {
        case ("w", false): window.performClose(nil)
        case ("m", false): window.miniaturize(nil)
        case ("s", true): settings.toggleRail()
        default: return false
        }
        return true
    }

    func perform(_ action: MirrorAction) {
        switch action {
        case .back: session.back()
        case .home: session.home()
        case .recents: session.showRecents()
        case .volumeUp: session.press(.volumeUp)
        case .volumeDown: session.press(.volumeDown)
        case .rotate: session.send(.rotate)
        case .copyScreenshot: takeScreenshot(copying: true)
        case .saveScreenshot: takeScreenshot(copying: false)
        case .record: if session.recordingSince == nil { record() } else { session.stopRecording() }
        case .notifications: session.send(.expandNotifications)
        case .quickSettings: session.send(.expandSettings)
        case .screenOff: session.setPhoneScreen(on: session.isPhoneScreenOff)
        case .power: session.pressPower()
        case .apps:
            if settings.railMode == .hidden {
                DomoWindows.openMain(at: .screen)
            } else {
                rail.set(out: true)
                model.isShowingApps.toggle()
            }
        case .scan: ScanCenter.shared.open(.document, on: session.link)
        case .sendFiles: take(FilePicker.chooseFiles(sendingTo: session.link.name))
        case .onTop:
            model.isOnTop.toggle()
            window.level = model.isOnTop ? .floating : .normal
        case .zoomIn: session.setZoom(session.zoom + 0.1)
        case .zoomOut: session.setZoom(session.zoom - 0.1)
        case .actualSize: session.setZoom(MirrorSettings.defaultZoom)
        case .toPhone:
            session.staysOnPhone = true
            window.close()
        case .startOver: session.startOver()
        }
        // The phone should get the next key, not the button.
        if action != .apps { window.makeFirstResponder(picture) }
    }

    func show(_ note: MirrorWindowModel.Note?) {
        noting?.cancel()
        model.note = note
        guard let note, !note.isBusy else { return }
        noting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            if !Task.isCancelled { self?.model.note = nil }
        }
    }

    private func takeScreenshot(copying: Bool) {
        Task {
            guard let png = await session.screenshot() else { return }
            if copying {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
                // Some apps only take this one.
                if let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation { NSPasteboard.general.setData(tiff, forType: .tiff) }
                show(.init(text: "Copied", symbol: "checkmark"))
                return
            }
            let folder = settings.screenshotFolder
            let file = MirrorSettings.newFile(for: session.title, type: "png", in: folder)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try png.write(to: file)
                show(.init(text: "Saved to \(folder.lastPathComponent)", symbol: "checkmark", files: [file]))
            } catch {
                show(.init(text: "The screenshot couldn't be saved in \(folder.lastPathComponent)", symbol: "exclamationmark.triangle"))
            }
        }
    }

    private func record() {
        let folder = settings.recordingFolder, title = session.title
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return show(.init(text: "Recordings can't be saved in \(folder.lastPathComponent)", symbol: "exclamationmark.triangle"))
        }
        let sound = settings.sound == .phone ? nil : MirrorCenter.shared.sound(of: session.link).listeners
        session.startRecording(with: sound) { MirrorSettings.newFile(for: title, type: "mp4", in: folder) }
    }

    private static func note(about film: Recorder.Result) -> MirrorWindowModel.Note {
        if let problem = film.problem { return .init(text: "The recording stopped: \(problem)", symbol: "exclamationmark.triangle", files: film.files) }
        let folder = film.files.first?.deletingLastPathComponent().lastPathComponent ?? ""
        return .init(text: film.files.count > 1 ? "\(film.files.count) recordings saved to \(folder)" : "Recording saved to \(folder)",
                     symbol: "checkmark", files: film.files)
    }

    /// For when there's no window any more to say it in.
    private static func announce(_ film: Recorder.Result, of title: String) {
        let content = UNMutableNotificationContent()
        content.title = film.problem == nil ? "Recording Saved" : "Recording Stopped"
        content.body = film.problem.map { "\(title): \($0)" } ?? film.files.map(\.lastPathComponent).joined(separator: "\n")
        content.userInfo = ["filePath": film.files.first?.path ?? ""]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Files dropped on the window, or chosen for sending.
    private func take(_ files: [URL]) {
        guard !files.isEmpty else { return }
        PhoneFileDrop.take(files, in: session) { [weak self] in self?.show($0) }
    }
}
