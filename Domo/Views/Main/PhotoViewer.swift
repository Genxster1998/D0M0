//
//  PhotoViewer.swift
//  Domo
//
//  One photo or video in place of the others. It's shown from memory: a photo
//  as large as the window at first, and all of it once somebody zooms in.
//

import AVKit
import SwiftUI

struct PhotoViewer: View {
    let store: PhotoStore
    /// Those to go through with the arrow keys.
    let photos: [PhonePhoto]
    @Binding var shown: PhonePhoto?
    let save: (PhonePhoto) -> Void
    @State private var picture: Picture?
    @State private var problem: String?
    @State private var wantsAll = false
    @State private var isGettingAll = false
    @FocusState private var isFocused: Bool
    @Environment(\.displayScale) private var scale

    struct Picture {
        let id: PhonePhoto.ID
        let image: CGImage
        var isWhole = false
    }

    /// Larger than this takes memory that nobody sees.
    private static let mostPixels = 6000

    var body: some View {
        if let photo = shown {
            VStack(spacing: 0) {
                bar(photo)
                Divider()
                GeometryReader { room in
                    ZStack {
                        if photo.isVideo {
                            PhotoVideo(photo: photo, store: store).id(photo.id)
                        } else if let picture, picture.id == photo.id {
                            PhotoZoom(picture: picture) { wantsAll = true }
                        } else if let small = store.thumbnails.inMemory(photo) {
                            // At once, until the sharp one is here.
                            Image(decorative: small, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        }
                        if let problem {
                            Text(problem).padding(8).background(.regularMaterial, in: .rect(cornerRadius: GlassMetrics.innerRadius))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: photo.id) { await load(photo, side: Int(max(room.size.width, room.size.height) * scale)) }
                }
            }
            .task(id: wantsAll) { if wantsAll { await loadAll(photo) } }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .onKeyPress(.escape) { close() }
            .onKeyPress(.space) { photo.isVideo ? .ignored : close() }
        }
    }

    private func bar(_ photo: PhonePhoto) -> some View {
        HStack(spacing: 8) {
            IconButton(title: "Back", symbol: "chevron.left") { _ = close() }
            Text(photo.taken.formatted(date: .abbreviated, time: .shortened)).fontWeight(.medium)
            Text(photo.name).foregroundStyle(.secondary).truncationMode(.middle)
            if isGettingAll || !photo.isVideo && picture?.id != photo.id && problem == nil { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
            Text(photo.size.formatted(.byteCount(style: .file))).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            IconButton(title: "Previous", symbol: "arrow.left") { _ = step(-1) }
            IconButton(title: "Next", symbol: "arrow.right") { _ = step(1) }
            Button("Save") { save(photo) }.disabled(!store.progress.isEmpty)
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: GlassMetrics.barHeight)
    }

    private func close() -> KeyPress.Result {
        shown = nil
        return .handled
    }

    private func step(_ by: Int) -> KeyPress.Result {
        guard let photo = shown, let index = photos.firstIndex(of: photo), photos.indices.contains(index + by) else { return .handled }
        shown = photos[index + by]
        return .handled
    }

    // MARK: - Loading

    /// Leaving it, or going on, ends the transfer.
    private func load(_ photo: PhonePhoto, side: Int) async {
        (problem, wantsAll, isGettingAll) = (nil, false, false)
        guard !photo.isVideo else { return picture = nil }
        do {
            let data = try await store.preview(of: photo, side: side)
            let image = try await Background.run { PhotoThumbnails.decode(data, side: 3200) }
            try Task.checkCancellation()
            guard let image else { throw PhotoStore.Problem.failed }
            picture = Picture(id: photo.id, image: image, isWhole: photo.isOwnPreview || max(photo.width, photo.height) <= max(image.width, image.height))
            // Most go on to the next one.
            if let index = photos.firstIndex(of: photo), photos.indices.contains(index + 1), !photos[index + 1].isVideo {
                _ = try? await store.preview(of: photos[index + 1], side: side)
            }
        } catch {
            if !Task.isCancelled, !(error is CancellationError) { problem = error.localizedDescription }
        }
    }

    private func loadAll(_ photo: PhonePhoto) async {
        guard !photo.isVideo, picture?.id == photo.id, picture?.isWhole == false, photo.size > 0, photo.size < 200 << 20 else { return }
        isGettingAll = true
        defer { isGettingAll = false }
        guard let data = try? await store.piece(of: photo, from: 0, count: photo.size),
              let image = try? await Background.run({ PhotoThumbnails.decode(data, side: Self.mostPixels) }), !Task.isCancelled, shown == photo else { return }
        picture = Picture(id: photo.id, image: image, isWhole: true)
    }
}

// MARK: - Zoom

/// Fits the window until somebody pinches or double-clicks.
private struct PhotoZoom: NSViewRepresentable {
    let picture: PhotoViewer.Picture
    /// The one that's shown isn't sharp enough anymore.
    let needsAll: () -> Void

    func makeNSView(context: Context) -> PhotoZoomView { PhotoZoomView() }

    func updateNSView(_ view: PhotoZoomView, context: Context) {
        view.needsAll = needsAll
        view.show(picture)
    }
}

final class PhotoZoomView: NSScrollView {
    fileprivate var needsAll: () -> Void = {}
    private var id: String?
    private var shown: CGImage?
    private let picture = NSView()

    init() {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        drawsBackground = false
        contentView.drawsBackground = false
        allowsMagnification = true
        minMagnification = 1
        maxMagnification = 12
        picture.wantsLayer = true
        picture.layerContentsRedrawPolicy = .never
        picture.layer?.contentsGravity = .resizeAspect
        documentView = picture
        NotificationCenter.default.addObserver(self, selector: #selector(zoomed), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
        let click = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked))
        click.numberOfClicksRequired = 2
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ new: PhotoViewer.Picture) {
        guard shown !== new.image else { return }
        shown = new.image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.layer?.contents = new.image
        CATransaction.commit()
        // The sharper one of the same photo comes in place.
        if id != new.id {
            id = new.id
            magnification = 1
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        guard let shown, magnification == 1, bounds.width > 0, bounds.height > 0 else { return }
        let size = NSSize(width: shown.width, height: shown.height), fit = min(bounds.width / size.width, bounds.height / size.height)
        picture.setFrameSize(NSSize(width: size.width * fit, height: size.height * fit))
    }

    @objc private func zoomed() { if magnification > 1.3 { needsAll() } }

    @objc private func doubleClicked(_ click: NSClickGestureRecognizer) {
        let isLarge = magnification > 1.01
        animator().setMagnification(isLarge ? 1 : 3, centeredAt: click.location(in: picture))
        if !isLarge { needsAll() }
    }
}

/// What's smaller than the window is in its middle.
private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let size = documentView?.frame.size else { return rect }
        if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
        if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
        return rect
    }
}

// MARK: - Videos

private struct PhotoVideo: NSViewRepresentable {
    let photo: PhonePhoto
    let store: PhotoStore

    func makeCoordinator() -> PhotoStream { PhotoStream(photo, from: store) }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = context.coordinator.makePlayer()
        view.player?.play()
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator: PhotoStream) {
        view.player?.pause()
        view.player?.replaceCurrentItem(with: nil)
        view.player = nil
        coordinator.stop()
    }
}
