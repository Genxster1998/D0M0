//
//  ScanView.swift
//  Domo
//
//  What's in the scan window: a title bar that also tells documents from
//  photos, the pages at the left once there are some, and on the stage the
//  camera's picture or the page that was chosen.
//

import AppKit
import QuartzCore
import SwiftUI

struct ScanView: View {
    let model: ScanModel

    var body: some View {
        VStack(spacing: 0) {
            ScanBar(model: model)
                .frame(height: MirrorMetrics.barHeight)
            HStack(spacing: 0) {
                if model.hasPages {
                    PageStrip(model: model)
                        .frame(width: PageStrip.width)
                        .transition(.move(edge: .leading))
                    Divider()
                }
                ScanStage(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .animation(.easeOut(duration: 0.18), value: model.hasPages)
        }
        .windowLook()
        .onContinuousHover { _ in model.touch() }
    }
}

// MARK: - Title bar

private struct ScanBar: View {
    let model: ScanModel

    var body: some View {
        @Bindable var model = model
        ZStack {
            WindowHandle()
            Picker("Take", selection: $model.mode) {
                ForEach(ScanMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                RouteMark(route: model.camera.route, latency: model.link.latency, isLive: model.camera.isLive)
                more
            }
            .padding(.trailing, 5)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1).opacity(0.6) }
    }

    private var more: some View {
        Menu {
            ScanMenu(model: model, settings: model.settings)
        } label: {
            IconFace(symbol: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverLabel("More")
        .accessibilityLabel("More")
    }
}

/// What the whole scan can do, and how it's done.
private struct ScanMenu: View {
    let model: ScanModel
    @Bindable var settings: ScanSettings

    var body: some View {
        Section {
            Button("Save", systemImage: "square.and.arrow.down") { _ = model.press(.save) }
                .disabled(!model.hasUnsaved)
            Button("Save As…", systemImage: "folder") { model.saveAs() }
            Button("Copy", systemImage: "doc.on.doc") { model.copy() }
            Button("Copy Text", systemImage: "text.viewfinder") { model.copyText() }
            Button("New Scan", systemImage: "plus") { model.startNew() }
        }
        .disabled(!model.hasPages)
        Section {
            Picker("New Pages", systemImage: "wand.and.stars", selection: $settings.look) {
                ForEach(PageLook.allCases) { look in
                    Label(look.title, systemImage: look.symbol).tag(look)
                }
            }
            Toggle("Take Pages That Lie Still", isOn: $settings.isAutomatic)
        }
        Section {
            Toggle("Phone's Volume Buttons Take Pictures", isOn: $settings.hearsButtons)
            Toggle("Phone Buzzes for Every Picture", isOn: $settings.buzzes)
            Toggle("Shutter Sound", isOn: $settings.clicks)
        }
    }
}

// MARK: - Stage

private struct ScanStage: View {
    let model: ScanModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Stays where it is, as its layer doesn't like to be moved.
                CameraStage(model: model)
                    .opacity(model.selection == nil ? 1 : 0)
                    .allowsHitTesting(model.selection == nil)
                if model.crop != nil {
                    CropStage(model: model)
                } else if let page = model.selected {
                    PageStage(model: model, page: page)
                        .id(page.id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { hint }
            .overlay(alignment: .bottom) { note }
            tools
                .padding(.bottom, 10)
        }
        .background(Color(white: Appearance.shared.isBlack ? 0 : 0.09))
        // Dark in light windows too, as the picture is what matters.
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.15), value: model.note)
        .animation(.easeOut(duration: 0.15), value: model.hint)
    }

    @ViewBuilder
    private var hint: some View {
        if let hint = model.hint {
            NoteLabel(text: hint, symbol: model.watch.isDone ? "checkmark" : "viewfinder")
                .padding(.top, 8)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var note: some View {
        if let note = model.note {
            Button {
                if !note.files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(note.files) }
            } label: {
                NoteLabel(text: note.text, symbol: note.isBusy ? nil : note.symbol)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 8)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var tools: some View {
        if model.crop != nil {
            CropTools(model: model)
        } else if let page = model.selected {
            PageTools(model: model, page: page)
        } else {
            CameraTools(model: model, settings: model.settings)
        }
    }
}

/// The largest frame of a shape that fits.
func fitted(_ shape: CGFloat, into room: CGSize) -> CGSize {
    guard shape > 0, room.width > 0, room.height > 0 else { return room }
    return room.width / room.height > shape ? CGSize(width: room.height * shape, height: room.height) : CGSize(width: room.width, height: room.width / shape)
}

// MARK: - Camera

private struct CameraStage: View {
    let model: ScanModel

    var body: some View {
        let size = model.pictureSize
        ZStack {
            GeometryReader { geometry in
                let frame = fitted(size.height > 0 ? size.width / size.height : 0, into: geometry.size)
                picture
                    .frame(width: frame.width, height: frame.height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            .padding(10)
            cover
        }
    }

    private var picture: some View {
        CameraPicture(output: model.camera.output, turns: model.turns)
            .overlay {
                if model.mode == .document, let corners = model.watch.corners { PageOutline(corners: corners, isDone: model.watch.isDone) }
            }
            .overlay { Flash(count: model.flashes) }
            .clipShape(.rect(cornerRadius: GlassMetrics.innerRadius))
            .opacity(model.camera.isLive ? 1 : 0.35)
            .accessibilityLabel("What the phone's camera sees")
    }

    /// Why there's no picture, or none that moves.
    @ViewBuilder
    private var cover: some View {
        if model.isPaused {
            message("Paused, as nothing happened for a while", symbol: "pause.circle", button: "Go On")
        } else {
            switch model.camera.phase {
            case .live: EmptyView()
            case .off, .starting: message("Starting the camera…")
            case .waiting: message(waiting)
            case .failed(let reason): message(reason, symbol: "camera.badge.ellipsis", button: "Try Again")
            }
        }
    }

    private var waiting: String {
        let link = model.link
        return link.isOnline ? "Starting the camera again…" : DomoService.shared.shizukuPlugin.request(for: link) ?? PhoneLinkCenter.shared.obstacle ?? link.problem ?? "Looking for \(link.name)…"
    }

    private func message(_ text: String, symbol: String? = nil, button: String? = nil) -> some View {
        let content = VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().controlSize(.small)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: model.goOn)
                    .mainButton()
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 7)
        return Group {
            // The last picture is still there.
            if model.pictureSize.height > 0 { content.modifier(NoteBox()) } else { content }
        }
        .padding(.horizontal, 24)
    }
}

/// The camera's pictures, turned upright.
private struct CameraPicture: NSViewRepresentable {
    let output: PictureOutput
    let turns: Int

    func makeNSView(context: Context) -> Host { Host(output: output) }
    func updateNSView(_ view: Host, context: Context) { view.turns = turns }

    final class Host: NSView {
        private let output: PictureOutput
        var turns = 0 { didSet { if turns != oldValue { needsLayout = true } } }

        init(output: PictureOutput) {
            self.output = output
            super.init(frame: .zero)
            let root = CALayer()
            root.masksToBounds = true
            root.backgroundColor = NSColor.black.cgColor
            layer = root
            wantsLayer = true
            root.addSublayer(output.layer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { output.refresh() }
        }

        override func layout() {
            super.layout()
            let picture = output.layer, isOnItsSide = turns % 2 != 0
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.setAffineTransform(.identity)
            picture.bounds = CGRect(origin: .zero, size: isOnItsSide ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
            picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
            // Quarters are counted clockwise here, and Core Animation counts
            // the other way.
            picture.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2 * CGFloat(turns)))
            CATransaction.commit()
        }
    }
}

/// The edge of a page, in the space of a picture.
nonisolated struct PageShape: Shape {
    var corners: PageCorners
    /// Everything but the page.
    var isInverted = false

    var animatableData: AnimatablePair<AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>, AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>> {
        get {
            AnimatablePair(AnimatablePair(corners.topLeft.animatableData, corners.topRight.animatableData),
                           AnimatablePair(corners.bottomRight.animatableData, corners.bottomLeft.animatableData))
        }
        set {
            corners.topLeft.animatableData = newValue.first.first
            corners.topRight.animatableData = newValue.first.second
            corners.bottomRight.animatableData = newValue.second.first
            corners.bottomLeft.animatableData = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isInverted { path.addRect(rect) }
        path.addLines(corners.points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        path.closeSubpath()
        return path
    }
}

private struct PageOutline: View {
    let corners: PageCorners
    let isDone: Bool

    var body: some View {
        let shape = PageShape(corners: corners)
        ZStack {
            shape.fill(isDone ? AnyShapeStyle(.green.opacity(0.16)) : AnyShapeStyle.wash(0.16))
            shape.stroke(isDone ? AnyShapeStyle(.green) : AnyShapeStyle.outline, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        .animation(.linear(duration: 0.12), value: corners)
        .allowsHitTesting(false)
    }
}

/// White for a moment, with every picture that was taken.
private struct Flash: View {
    let count: Int

    var body: some View {
        Color.white
            .keyframeAnimator(initialValue: 0.0, trigger: count) { view, light in
                view.opacity(light)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(0.85, duration: 0.04)
                    CubicKeyframe(0, duration: 0.32)
                }
            }
            .allowsHitTesting(false)
    }
}

private struct CameraTools: View {
    let model: ScanModel
    @Bindable var settings: ScanSettings

    /// As wide at both sides, so that the shutter is in the middle.
    private static let side: CGFloat = 128

    var body: some View {
        let camera = model.camera
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                IconButton(title: "Light", symbol: camera.isLit ? "flashlight.on.fill" : "flashlight.off.fill", isOn: camera.isLit, size: .medium, labelEdge: .top) {
                    model.toggleLight()
                }
                .disabled(camera.isFront)
                Spacer(minLength: 0)
                IconButton(title: "Zoom Out (⌘-)", symbol: "minus", size: .small, labelEdge: .top) { model.zoom(by: -2) }
                    .disabled(camera.zoomSteps <= ScanCamera.zoomRange.lowerBound)
                Text("\(camera.magnification, format: .number.precision(.fractionLength(1)))×")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 32)
                IconButton(title: "Zoom In (⌘+)", symbol: "plus", size: .small, labelEdge: .top) { model.zoom(by: 2) }
                    .disabled(camera.zoomSteps >= ScanCamera.zoomRange.upperBound)
            }
            .frame(width: Self.side)
            ShutterButton(progress: model.mode == .document && settings.isAutomatic ? model.watch.progress : 0, isBusy: model.isTaking) { model.shoot() }
                .disabled(!camera.isLive)
            HStack(spacing: 0) {
                if model.mode == .document { AutomaticButton(isOn: $settings.isAutomatic) }
                Spacer(minLength: 0)
                IconButton(title: "Turn the Picture (⌘R)", symbol: "rotate.right", size: .medium, labelEdge: .top) { model.turnView() }
                IconButton(title: camera.isFront ? "Back Camera" : "Front Camera", symbol: "arrow.triangle.2.circlepath.camera", size: .medium, labelEdge: .top) {
                    model.turnAround()
                }
            }
            .frame(width: Self.side)
        }
        .toolPanel()
    }
}

private struct AutomaticButton: View {
    @Binding var isOn: Bool
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        Button { isOn.toggle() } label: {
            Text("Auto")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle.mark : AnyShapeStyle(.primary))
                .opacity(isOn ? 1 : 0.7)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(isOn ? AnyShapeStyle.wash(0.22) : AnyShapeStyle(.primary.opacity(isHovered ? 0.1 : 0)), in: shape)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel("Take Pages That Lie Still", at: .top)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ShutterButton: View {
    /// Of the time a page has to lie still.
    let progress: Double
    let isBusy: Bool
    let action: () -> Void

    private static let side: CGFloat = 42

    var body: some View {
        let radius = GlassMetrics.panelRadius == 0 ? 0 : GlassMetrics.panelRadius + 6
        let ring = RoundedRectangle(cornerRadius: radius).inset(by: 1.5)
        Button(action: action) { Color.clear.contentShape(.rect) }
            .buttonStyle(ShutterStyle(radius: max(radius - 4, 0), isBusy: isBusy))
            .frame(width: Self.side, height: Self.side)
            .overlay {
                ring.stroke(.white.opacity(0.45), lineWidth: 2)
                ring.trim(from: 0, to: progress)
                    .stroke(AnyShapeStyle.outline, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .animation(.linear(duration: 0.12), value: progress)
            }
            .hoverLabel("Take a Picture (Space)", at: .top)
            .accessibilityLabel("Take a picture")
    }
}

private struct ShutterStyle: ButtonStyle {
    let radius: CGFloat
    let isBusy: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay { Face(radius: radius, isPressed: configuration.isPressed || isBusy) }
    }

    private struct Face: View {
        let radius: CGFloat
        let isPressed: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            RoundedRectangle(cornerRadius: radius)
                .fill(.white.opacity(isEnabled ? 1 : 0.3))
                .padding(5)
                .scaleEffect(isPressed ? 0.84 : 1)
                .animation(.spring(response: 0.2, dampingFraction: 0.65), value: isPressed)
        }
    }
}

extension View {
    /// The panel at the bottom of the stage.
    func toolPanel() -> some View {
        padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(minHeight: 52)
            .floatingPanel(radius: Appearance.shared.corners.bar)
    }
}
