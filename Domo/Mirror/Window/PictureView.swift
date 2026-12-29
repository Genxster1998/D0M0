//
//  PictureView.swift
//  Domo
//
//  Shows the phone's picture, and turns what the mouse, trackpad and keyboard
//  do on it into touches and keys on the phone.
//

import AppKit
import QuartzCore

final class PictureView: NSView, NSTextInputClient {
    private let session: MirrorSession
    var onFiles: (([URL]) -> Void)?
    /// ⌘ shortcuts that belong to the window rather than the phone.
    var onShortcut: ((NSEvent) -> Bool)?

    private var isTouching = false
    private var pinch: (center: CGPoint, spread: CGFloat)?
    private var pressed: [UInt16: (stroke: KeyMap.Stroke, repeats: Int32)] = [:]
    /// Keys that go to the phone as such and are down, and how often they
    /// repeated so far.
    private var held: [UInt16: Int32] = [:]
    /// Buttons of the mouse that are down on the phone too.
    private var clicking: [Int: ControlMessage.MouseButton] = [:]
    /// Text an input method is still composing.
    private var marked = ""
    private var lastTouch = CGPoint.zero

    init(session: MirrorSession) {
        self.session = session
        super.init(frame: .zero)
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        root.addSublayer(session.output.layer)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(session.title) on the phone")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// AppKit asks this for what of a view under the title bar isn't there to
    /// move the window. With the title bar hidden, all of it is the phone's.
    @objc(_opaqueRectForWindowMoveWhenInTitlebar) private func rectForClicksInTitleBar() -> NSRect { bounds }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Layout

    override func layout() {
        super.layout()
        session.fit(bounds.size)
        placePicture()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    func placePicture() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        session.output.layer.frame = pictureFrame
        CATransaction.commit()
    }

    var pictureFrame: CGRect {
        let picture = session.pictureSize
        guard picture.width > 0, picture.height > 0 else { return bounds }
        if session.content.app != nil {
            let natural = CGSize(width: picture.width / session.pixelsPerPoint, height: picture.height / session.pixelsPerPoint)
            // Encoders round sizes; nobody sees a few points of stretching.
            if abs(natural.width - bounds.width) <= 12, abs(natural.height - bounds.height) <= 12 { return bounds }
            // Being resized: stay put at the top left until a picture fits.
            if session.isAwaitingResize {
                return CGRect(x: 0, y: bounds.height - natural.height, width: natural.width, height: natural.height)
            }
        }
        let scale = min(bounds.width / picture.width, bounds.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    /// Mac points per unit of Android's (dp).
    private var pointsPerUnit: CGFloat {
        guard session.content == .screen, let facts = session.link.facts, facts.density > 0, facts.height > 0 else { return session.zoom }
        let units = CGFloat(max(facts.width, facts.height)) / (CGFloat(facts.density) / 160)
        return max(pictureFrame.width, pictureFrame.height) / units
    }

    // MARK: - Mouse

    private func location(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Where a point in the view is on the picture.
    private func picturePoint(_ point: CGPoint, clamped: Bool = true) -> PicturePoint? {
        let frame = pictureFrame, size = session.pictureSize
        guard size.width > 0, frame.width > 0, frame.height > 0, clamped || frame.contains(point) else { return nil }
        let x = (point.x - frame.minX) / frame.width * size.width
        let y = (frame.maxY - point.y) / frame.height * size.height
        return PicturePoint(x: Int32(min(max(x, 0), size.width - 1)), y: Int32(min(max(y, 0), size.height - 1)),
                            width: UInt16(clamping: Int(size.width)), height: UInt16(clamping: Int(size.height)))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // ⌘-drag moves the window from anywhere, also while its title bar hides.
        if event.modifierFlags.contains(.command) {
            window?.performDrag(with: event)
            return
        }
        lastTouch = location(of: event)
        guard session.isLive, let point = picturePoint(lastTouch, clamped: false) else { return }
        isTouching = true
        session.send(.touch(.down, at: point))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTouching, let point = picturePoint(location(of: event)) else { return }
        session.send(.touch(.move, at: point))
    }

    override func mouseUp(with event: NSEvent) {
        guard isTouching, let point = picturePoint(location(of: event)) else { return }
        isTouching = false
        session.send(.touch(.up, at: point))
        session.noticeInput()
    }

    // The other buttons do what Settings › Screen › Control says.

    override func rightMouseDown(with event: NSEvent) { press(session.tuning.rightClick, .right, with: event) }
    override func rightMouseDragged(with event: NSEvent) { drag(event) }
    override func rightMouseUp(with event: NSEvent) { release(event) }

    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 2: press(session.tuning.middleClick, .middle, with: event)
        case 3: press(session.tuning.fourthClick, .back, with: event)
        case 4: press(session.tuning.fifthClick, .forward, with: event)
        default: super.otherMouseDown(with: event)
        }
    }

    override func otherMouseDragged(with event: NSEvent) { drag(event) }
    override func otherMouseUp(with event: NSEvent) { release(event) }

    private func press(_ action: ClickAction, _ button: ControlMessage.MouseButton, with event: NSEvent) {
        switch action {
        case .back: session.back()
        case .home: session.home()
        case .recents: session.showRecents()
        case .notifications: if session.content == .screen { session.send(.expandNotifications) }
        case .click:
            guard session.isLive, let point = picturePoint(location(of: event), clamped: false) else { return }
            clicking[event.buttonNumber] = button
            session.send(.mouse(.down, button, at: point))
        case .nothing: break
        }
    }

    private func drag(_ event: NSEvent) {
        guard let button = clicking[event.buttonNumber], let point = picturePoint(location(of: event)) else { return }
        session.send(.mouse(.move, button, at: point))
    }

    private func release(_ event: NSEvent) {
        guard let button = clicking.removeValue(forKey: event.buttonNumber), let point = picturePoint(location(of: event)) else { return }
        session.send(.mouse(.up, button, at: point))
        session.noticeInput()
    }

    /// The pointer moved over the picture, to a point of the window.
    func hover(at point: CGPoint) {
        guard session.tuning.sendsPointer, NSEvent.pressedMouseButtons == 0, let point = picturePoint(convert(point, from: nil), clamped: false) else { return }
        session.hover(at: point)
    }

    override func scrollWheel(with event: NSEvent) {
        guard session.isLive, let point = picturePoint(location(of: event)) else { return }
        // Android moves 64 units for one notch of a wheel. A trackpad reports
        // points, so what's under the pointer follows the fingers.
        let notch = (event.hasPreciseScrollingDeltas ? 64 * pointsPerUnit : 1) / session.tuning.scrollSpeed
        let horizontal = event.scrollingDeltaX / notch, vertical = event.scrollingDeltaY / notch
        guard horizontal != 0 || vertical != 0 else { return }
        session.send(.scroll(at: point, horizontal: -horizontal, vertical: vertical))
    }

    /// A pinch on the trackpad becomes two fingers around the pointer.
    override func magnify(with event: NSEvent) {
        switch event.phase {
        case .began:
            pinch = (location(of: event), 60)
            moveFingers(.down)
        case .changed:
            guard let current = pinch else { return }
            let limit = max(bounds.width, bounds.height)
            pinch = (current.center, min(max(current.spread * (1 + event.magnification), 12), limit))
            moveFingers(.move)
        case .ended, .cancelled:
            moveFingers(.up)
            pinch = nil
        default: break
        }
    }

    private func moveFingers(_ touch: ControlMessage.Touch) {
        guard session.isLive, let pinch else { return }
        let offset = pinch.spread * 0.7
        let first = CGPoint(x: pinch.center.x - offset, y: pinch.center.y - offset)
        let second = CGPoint(x: pinch.center.x + offset, y: pinch.center.y + offset)
        if let point = picturePoint(first) { session.send(.touch(touch, finger: ControlMessage.firstFinger, at: point)) }
        if let point = picturePoint(second) { session.send(.touch(touch, finger: ControlMessage.secondFinger, at: point)) }
    }

    // MARK: - Keyboard

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers.contains(.command) else { return super.performKeyEquivalent(with: event) }
        if onShortcut?(event) == true { return true }
        if modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": session.copy(); return true
            case "x": session.copy(cutting: true); return true
            case "v": session.paste(); return true
            case "a", "z", "f", "b", "i", "u":
                // The same letter with Ctrl means the same thing on Android.
                if let key = event.charactersIgnoringModifiers?.first.flatMap(AndroidKey.letter) { session.press(key, meta: .control) }
                return true
            default: break
            }
        }
        if let stroke = KeyMap.stroke(keyCode: event.keyCode, modifiers: modifiers, characters: nil) {
            session.press(stroke.key, meta: stroke.meta)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Whether typing is keys going up and down for the phone, rather than text.
    private var sendsKeys: Bool { session.tuning.keyboard != .text }

    override func flagsChanged(with event: NSEvent) {
        guard sendsKeys else { return super.flagsChanged(with: event) }
        session.changeModifiers(to: event.modifierFlags)
        // The Mac only tells that the light went on or off.
        if event.keyCode == 57 {
            session.pressKey(event.keyCode, isDown: true, flags: event.modifierFlags)
            session.pressKey(event.keyCode, isDown: false, flags: event.modifierFlags)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.isARepeat, !session.tuning.repeatsKeys { return }
        if sendsKeys {
            let repeats = event.isARepeat ? (held[event.keyCode] ?? 0) + 1 : 0
            held[event.keyCode] = repeats
            return session.pressKey(event.keyCode, isDown: true, repeats: repeats, flags: event.modifierFlags)
        }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if marked.isEmpty {
            // Escape is the Mac's way back. With Shift it's the real key.
            if event.keyCode == KeyMap.escapeCode, !modifiers.contains(.shift) {
                if !event.isARepeat { session.back() }
                return
            }
            if let stroke = KeyMap.stroke(keyCode: event.keyCode, modifiers: modifiers, characters: event.charactersIgnoringModifiers) {
                let repeats = event.isARepeat ? (pressed[event.keyCode]?.repeats ?? 0) + 1 : 0
                pressed[event.keyCode] = (stroke, repeats)
                session.send(.key(stroke.key, .down, repeats: repeats, meta: stroke.meta))
                return
            }
            // A held key repeats, rather than offering accents.
            if event.isARepeat {
                if let text = event.characters { session.type(text) }
                return
            }
        }
        interpretKeyEvents([event])
    }

    override func keyUp(with event: NSEvent) {
        if held.removeValue(forKey: event.keyCode) != nil {
            session.pressKey(event.keyCode, isDown: false, flags: event.modifierFlags)
            return session.noticeInput()
        }
        guard let key = pressed.removeValue(forKey: event.keyCode) else { return }
        session.send(.key(key.stroke.key, .up, meta: key.stroke.meta))
        session.noticeInput()
    }

    /// The window lost the keyboard; nothing will tell when these keys come up.
    func releaseKeys() {
        for key in pressed.values { session.send(.key(key.stroke.key, .up, meta: key.stroke.meta)) }
        pressed = [:]
        for code in held.keys { session.pressKey(code, isDown: false, flags: []) }
        held = [:]
        session.releaseKeyboard()
    }

    override func doCommand(by selector: Selector) {}

    func insertText(_ string: Any, replacementRange: NSRange) {
        marked = ""
        session.type((string as? NSAttributedString)?.string ?? string as? String ?? "")
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }

    func unmarkText() { marked = "" }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func selectedRange() -> NSRange { NSRange(location: marked.utf16.count, length: 0) }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    /// Where an input method shows its suggestions: at the last touch, which is
    /// most likely the text field.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let spot = convert(CGRect(x: lastTouch.x, y: lastTouch.y - 10, width: 1, height: 20), to: nil)
        return window?.convertToScreen(spot) ?? spot
    }

    // MARK: - Files

    private func files(in info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { files(in: sender).isEmpty ? [] : .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = self.files(in: sender)
        guard !files.isEmpty else { return false }
        onFiles?(files)
        return true
    }
}
