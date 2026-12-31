//
//  ScanWindow.swift
//  Domo
//
//  The window that scans with a phone's camera, one for each phone. What was
//  scanned stays when it's closed, until Domo quits.
//

import AppKit
import Observation
import QuartzCore
import SwiftUI

final class ScanWindow: NSWindow {
    /// True for a key that did something.
    var onKey: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        attachedSheet == nil && onKey?(event) == true || super.performKeyEquivalent(with: event)
    }

    /// There's nothing to type into, so plain keys do things too.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

/// All that's in the window. SwiftUI's own view can't be the window's, as it
/// would change the window's size, which is up to the user.
private final class ScanHost: NSView {
    private let content: NSView

    init(model: ScanModel) {
        let view = NSHostingView(rootView: ScanView(model: model).domoMotionPreference())
        view.sizingOptions = []
        view.safeAreaRegions = []
        content = view
        super.init(frame: .zero)
        addSubview(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        content.frame = bounds
    }
}

final class ScanWindowController: NSObject, NSWindowDelegate, PlacedWindow {
    let model: ScanModel
    let window: ScanWindow
    /// Where Domo put the window last.
    private var place = CGRect.zero
    private var areScreensAsleep = false
    private var resting: Task<Void, Never>?

    private static let smallest = CGSize(width: 620, height: 420), frameKey = "scan"

    init(model: ScanModel) {
        self.model = model
        let size = MirrorSettings.shared.frame(for: ScanWindowController.frameKey)?.size ?? CGSize(width: 860, height: 640)
        window = ScanWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: false)
        super.init()
        window.delegate = self
        window.title = "Scan with \(model.link.name)"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = Self.smallest
        window.collectionBehavior = [.managed, .fullScreenNone]
        window.tabbingMode = .disallowed
        window.onKey = { [weak self] in self?.handle($0) ?? false }
        model.window = window
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    func show() {
        resting?.cancel()
        if !(window.contentView is ScanHost) { window.contentView = ScanHost(model: model) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        model.open()
        visibilityChanged()
    }

    // MARK: - Place

    var frame: CGRect { window.frame }

    /// Ones it may have when it opens: rather a bit smaller than on top of
    /// something else.
    var sizes: [CGSize] {
        stride(from: 1, through: 0.7, by: -0.1).map { scale in
            CGSize(width: max((frame.width * scale).rounded(), Self.smallest.width), height: max((frame.height * scale).rounded(), Self.smallest.height))
        }
    }

    var isWherePut: Bool {
        abs(frame.minX - place.minX) < 2 && abs(frame.minY - place.minY) < 2 && abs(frame.width - place.width) < 2 && abs(frame.height - place.height) < 2
    }

    var takesRoom: Bool { (window.isVisible || NSApp.isHidden && model.isOpen) && !window.isMiniaturized && (window.isOnActiveSpace || NSApp.isHidden) }

    func put(at frame: CGRect, animated: Bool) {
        place = frame
        guard animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return window.setFrame(frame, display: true) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) { MirrorSettings.shared.setFrame(window.frame, for: Self.frameKey) }

    // MARK: - Out of sight

    @objc private func screensSlept() {
        areScreensAsleep = true
        visibilityChanged()
    }

    @objc private func screensWoke() {
        areScreensAsleep = false
        visibilityChanged()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { visibilityChanged() }

    private func visibilityChanged() { model.isVisible = window.isVisible && window.occlusionState.contains(.visible) && !areScreensAsleep }

    func windowWillClose(_ notification: Notification) {
        model.close()
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(WindowRest.delay), tolerance: .seconds(20))
            guard !Task.isCancelled, let self, !self.window.isVisible, !self.window.isMiniaturized else { return }
            self.window.contentView = NSView()
        }
    }

    // MARK: - Keys

    private func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, let key = Self.key(for: event) else { return false }
        // Holding the shutter down shouldn't take ten pictures.
        if event.isARepeat, ![.previous, .next, .zoomIn, .zoomOut].contains(key) { return true }
        return model.press(key)
    }

    static func key(for event: NSEvent) -> ScanKey? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control]), typed = event.charactersIgnoringModifiers?.lowercased()
        if modifiers.contains(.command) {
            // "+" is Shift-= on many keyboards.
            if modifiers.subtracting([.command, .shift]).isEmpty, typed == "+" || typed == "=" { return .zoomIn }
            guard modifiers == .command else { return nil }
            return switch typed {
            case "s": .save
            case "c": .copy
            case "n": .new
            case "z": .undo
            case "r": .turn
            case "-": .zoomOut
            default: nil
            }
        }
        guard modifiers.isEmpty else { return nil }
        return switch event.keyCode {
        case 36, 49, 76: .shoot
        case 53: .escape
        case 51, 117: .delete
        case 123, 126: .previous
        case 124, 125: .next
        default: nil
        }
    }
}

@Observable
final class ScanCenter {
    static let shared = ScanCenter()

    /// Closed ones too, as long as Domo runs.
    private(set) var windows: [ScanWindowController] = []

    /// Goes to the phone's scan window, or opens one.
    func open(_ mode: ScanMode, on link: PhoneLink) {
        MenuPanel.close()
        DomoService.shared.shizukuPlugin.askIfNeeded(for: link)
        let controller: ScanWindowController
        if let known = windows.first(where: { $0.model.link === link }) {
            controller = known
        } else {
            controller = ScanWindowController(model: ScanModel(camera: ScanCamera(link: link, client: PhoneLinkCenter.shared.client)))
            windows.append(controller)
        }
        controller.model.mode = mode
        // With luck, that's done before the first page is.
        Task { try? await Background.run { PageReader.prepare() } }
        if !controller.window.isVisible, !controller.window.isMiniaturized {
            controller.put(at: MirrorCenter.shared.place(for: controller.sizes), animated: false)
        }
        AppPresence.shared.windowOpens()
        NSApp.activate()
        controller.show()
    }

    func closeAll() { windows.forEach { $0.window.close() } }

    // MARK: - Around it

    func macSleeps() { windows.forEach { $0.model.isMacAsleep = true } }
    func macWoke() { windows.forEach { $0.model.isMacAsleep = false } }

    /// Scans that would be gone.
    var unsaved: [ScanModel] { windows.map(\.model).filter(\.hasUnsaved) }
}
