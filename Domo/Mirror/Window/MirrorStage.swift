//
//  MirrorStage.swift
//  Domo
//
//  Lays out a phone window: the picture, and the title bar and side buttons
//  either next to it or, when they hide, over it.
//

import AppKit
import SwiftUI

enum MirrorMetrics {
    /// As tall as the Mac's own title bars, whose buttons are in it.
    static let barHeight: CGFloat = {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window.frame.height - window.contentLayoutRect.height
    }()
    /// How close to its edge the pointer has to get for something that hides.
    static let edge: CGFloat = 10
    /// Between the panel with the side buttons and the window's edge.
    static let margin: CGFloat = 6
}

/// Where things go in a phone window, in its own coordinates (y goes up).
struct MirrorLayout: Equatable {
    enum Place {
        /// Next to the picture, which has less room then.
        case beside
        /// Over the picture, until the pointer leaves.
        case over
        case away
    }

    var size = CGSize.zero
    var bar = Place.beside
    var rail = Place.away
    var side = RailSide.right
    /// Of the side buttons with the space around them.
    var railSize = CGSize.zero

    /// What the window needs on top of the picture's size.
    var room: CGSize { CGSize(width: rail == .beside ? railSize.width : 0, height: bar == .beside ? MirrorMetrics.barHeight : 0) }

    var picture: CGRect {
        CGRect(x: rail == .beside && side == .left ? railSize.width : 0, y: 0,
               width: max(size.width - room.width, 0), height: max(size.height - room.height, 0))
    }

    /// Slides down from the window's top.
    var barFrame: CGRect {
        let height = MirrorMetrics.barHeight
        return CGRect(x: 0, y: bar == .away ? size.height : size.height - height, width: size.width, height: height)
    }

    /// Next to the picture it's as tall as that. Over it, it's a panel in the
    /// middle of its side, no taller than it needs to be.
    var railFrame: CGRect {
        let inset = switch rail {
        case .beside: CGFloat(0)
        case .over: MirrorMetrics.margin
        case .away: -railSize.width - MirrorMetrics.margin
        }
        let height = rail == .beside ? picture.height : railSize.height
        return CGRect(x: side == .left ? inset : size.width - railSize.width - inset, y: ((picture.height - height) / 2).rounded(),
                      width: railSize.width, height: height)
    }
}

/// The side buttons that fit into a window, and how much space they take.
struct RailLayout: Equatable {
    /// Around a line between two groups, and around all of the buttons.
    static let gap: CGFloat = 9
    static let padding: CGFloat = 5

    let groups: [[MirrorAction]]
    let button: CGFloat
    /// Between the buttons of a group.
    let spacing: CGFloat

    init(_ actions: [[MirrorAction]], button: CGFloat, spacing: CGFloat = 0, room: CGFloat) {
        // The menu with everything is always there, as a group of its own.
        groups = MirrorAction.fitting(actions, height: room - 2 * Self.padding - button - Self.gap, button: button, spacing: spacing, gap: Self.gap)
        self.button = button
        self.spacing = spacing
    }

    var size: CGSize {
        CGSize(width: button + 2 * Self.padding,
               height: MirrorAction.height(of: groups + [[.startOver]], button: button, spacing: spacing, gap: Self.gap) + 2 * Self.padding)
    }
}

final class MirrorStage: NSView {
    private let model: MirrorWindowModel
    private let backdrop = BackdropView()
    private let picture: PictureView
    private let cover: CoverHost
    private let bar: BarHost
    private let rail: RailHost
    private(set) var plan = MirrorLayout()
    /// Whatever is sliding in or out isn't to be put in its place meanwhile.
    private var slides = 0
    var onPointer: (() -> Void)?

    init(picture: PictureView, model: MirrorWindowModel) {
        self.picture = picture
        self.model = model
        bar = BarHost(rootView: MirrorTitleBar(model: model))
        rail = RailHost(rootView: MirrorRail(model: model))
        cover = CoverHost(rootView: MirrorCover(model: model))
        cover.model = model
        super.init(frame: .zero)
        wantsLayer = true
        // The window's size is the user's, never the content's.
        bar.sizingOptions = []
        rail.sizingOptions = []
        cover.sizingOptions = []
        bar.safeAreaRegions = []
        rail.safeAreaRegions = []
        cover.safeAreaRegions = []
        for view in [backdrop, picture, cover, rail, bar] { addSubview(view) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseMoved(with event: NSEvent) { onPointer?() }
    override func mouseEntered(with event: NSEvent) { onPointer?() }
    override func mouseExited(with event: NSEvent) { onPointer?() }

    func wear(_ style: BackdropStyle) { backdrop.wear(style) }

    /// Whether there's nothing but the picture at a point.
    func isOverPicture(_ point: CGPoint) -> Bool {
        picture.frame.contains(point) && ![bar, rail].contains { !$0.isHidden && $0.frame.contains(point) }
    }

    // MARK: - Places

    /// Puts the title bar and the side buttons where they belong from now on.
    func place(bar: MirrorLayout.Place, rail: MirrorLayout.Place, side: RailSide, animated: Bool) {
        let before = plan
        plan.bar = bar
        plan.rail = rail
        plan.side = side
        measure()
        let isAnimated = animated && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isAnimated, before.bar != bar { slide(self.bar, to: plan.barFrame, isOut: bar != .away) }
        if isAnimated, before.rail != rail { slide(self.rail, to: plan.railFrame, isOut: rail != .away) }
        if slides == 0 { settle() }
        if before.picture != plan.picture { needsLayout = true }
    }

    private func slide(_ view: NSView, to frame: CGRect, isOut: Bool) {
        slides += 1
        view.isHidden = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isOut ? 0.16 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: isOut ? .easeOut : .easeIn)
            view.animator().frame = frame
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.slides -= 1
                if self.slides == 0 { self.settle() }
            }
        }
    }

    private func settle() {
        bar.frame = plan.barFrame
        rail.frame = plan.railFrame
        bar.isHidden = plan.bar == .away
        rail.isHidden = plan.rail == .away
    }

    private func measure() {
        plan.size = bounds.size
        let room = plan.picture.height - (plan.rail == .beside ? 0 : 2 * MirrorMetrics.margin)
        plan.railSize = model.railLayout(room: room).size
    }

    override func layout() {
        super.layout()
        measure()
        backdrop.frame = bounds
        picture.frame = plan.picture
        cover.frame = plan.picture
        if slides == 0 { settle() }
    }
}

/// The buttons work with the first click, also in a window that isn't in front.
final class RailHost: NSHostingView<MirrorRail> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class BarHost: NSHostingView<MirrorTitleBar> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Lets clicks through to the picture except where there is something to click.
final class CoverHost: NSHostingView<MirrorCover> {
    weak var model: MirrorWindowModel?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let model else { return nil }
        let place = convert(point, from: superview)
        // Notes with a file to show sit at the bottom, and what tells of a
        // recording at the top.
        let isOnNote = model.note?.files.isEmpty == false && place.y > bounds.height - 80
        let isOnMark = model.session.recordingSince != nil && model.bar != .beside && place.y < 36
            && (model.settings.railSide == .left ? bounds.width - place.x : place.x) < 90
        let isCovering = switch model.session.phase {
        case .live, .reconnecting: false
        case .connecting, .appClosed, .failed: true
        }
        return isOnNote || isOnMark || isCovering ? super.hitTest(point) : nil
    }
}
