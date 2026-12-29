//
//  PhotoGrid.swift
//  Domo
//
//  Photos by month. Tens of thousands scroll smoothly, as only the cells on
//  the screen exist, and are used again for others.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhotoGrid: NSViewRepresentable {
    let months: [PhotoMonth]
    /// Another one means other photos, or others of them.
    let version: AnyHashable
    let store: PhotoStore
    /// About as wide as a cell should be.
    let cell: CGFloat
    @Binding var selection: Set<PhonePhoto.ID>
    let open: ([PhonePhoto]) -> Void
    let save: ([PhonePhoto]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let grid = PhotoCollectionView()
        let layout = PhotoLayout()
        layout.minimumInteritemSpacing = PhotoLayout.gap
        layout.minimumLineSpacing = PhotoLayout.gap
        layout.sectionInset = NSEdgeInsets(top: 0, left: PhotoLayout.margin, bottom: 8, right: PhotoLayout.margin)
        layout.headerReferenceSize = NSSize(width: 0, height: 28)
        layout.sectionHeadersPinToVisibleBounds = true
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.register(PhotoCell.self, forItemWithIdentifier: PhotoCell.name)
        grid.register(PhotoHeader.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: PhotoHeader.name)
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.setDraggingSourceOperationMask([], forLocal: true)
        grid.coordinator = context.coordinator
        context.coordinator.grid = grid

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(self) }

    // MARK: -

    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSFilePromiseProviderDelegate {
        private var parent: PhotoGrid
        private var version: AnyHashable?
        weak var grid: PhotoCollectionView?
        private var place: CGFloat = 0

        init(_ parent: PhotoGrid) { self.parent = parent }

        func update(_ new: PhotoGrid) {
            parent = new
            guard let grid, let layout = grid.collectionViewLayout as? PhotoLayout else { return }
            if layout.cell != new.cell {
                layout.cell = new.cell
                layout.invalidateLayout()
            }
            guard version != new.version else { return }
            version = new.version
            grid.reloadData()
            let kept = paths(of: new.selection)
            grid.selectionIndexPaths = kept
            if kept.count != new.selection.count { DispatchQueue.main.async { self.selectionChanged() } }
        }

        private func paths(of ids: Set<PhonePhoto.ID>) -> Set<IndexPath> {
            guard !ids.isEmpty else { return [] }
            var paths = Set<IndexPath>()
            for (section, month) in parent.months.enumerated() {
                for (item, photo) in month.photos.enumerated() where ids.contains(photo.id) { paths.insert(IndexPath(item: item, section: section)) }
            }
            return paths
        }

        func photo(at path: IndexPath) -> PhonePhoto? {
            guard parent.months.indices.contains(path.section), parent.months[path.section].photos.indices.contains(path.item) else { return nil }
            return parent.months[path.section].photos[path.item]
        }

        var chosen: [PhonePhoto] { (grid?.selectionIndexPaths ?? []).sorted().compactMap(photo) }

        /// Gets what comes next in that direction, a screen of it.
        @objc func scrolled() {
            guard let grid, let layout = grid.collectionViewLayout else { return }
            let seen = grid.visibleRect, way = seen.minY - place
            guard abs(way) > 40 else { return }
            place = seen.minY
            let next = seen.offsetBy(dx: 0, dy: way > 0 ? seen.height : -seen.height).intersection(grid.bounds)
            guard !next.isEmpty else { return }
            let paths = layout.layoutAttributesForElements(in: next).filter { $0.representedElementCategory == .item }.compactMap(\.indexPath)
            parent.store.thumbnails.expect(paths.sorted().prefix(120).compactMap(photo))
        }

        private func selectionChanged() { parent.selection = Set(chosen.map(\.id)) }

        func openChosen() { if !chosen.isEmpty { parent.open(chosen) } }

        @objc func openFromMenu() { openChosen() }
        @objc func saveFromMenu() { parent.save(chosen) }

        // MARK: Cells

        func numberOfSections(in collectionView: NSCollectionView) -> Int { parent.months.count }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { parent.months[section].photos.count }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: PhotoCell.name, for: indexPath)
            if let cell = item as? PhotoCell, let photo = photo(at: indexPath) { cell.show(photo, from: parent.store.thumbnails) }
            return item
        }

        func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind, at indexPath: IndexPath) -> NSView {
            let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: PhotoHeader.name, for: indexPath)
            (view as? PhotoHeader)?.title = parent.months[indexPath.section].title
            return view
        }

        func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
            (item as? PhotoCell)?.hide()
        }

        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }
        func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionChanged() }

        // MARK: Dragging

        /// The Finder gets the whole photo, which the phone sends once it's dropped.
        func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
            guard let photo = photo(at: indexPath) else { return nil }
            let type = UTType(filenameExtension: (photo.name as NSString).pathExtension) ?? (photo.isVideo ? .movie : .image)
            let promise = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            promise.userInfo = photo
            return promise
        }

        func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
            let name = (filePromiseProvider.userInfo as? PhonePhoto)?.name.replacingOccurrences(of: "/", with: "_") ?? ""
            return name.isEmpty ? "Photo" : name
        }

        func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
            guard let photo = filePromiseProvider.userInfo as? PhonePhoto else { return completionHandler(PhotoStore.Problem.failed) }
            let store = parent.store
            Task {
                do {
                    try await store.deliver(photo, to: url)
                    completionHandler(nil)
                } catch {
                    completionHandler(error)
                }
            }
        }
    }
}

/// As many cells next to each other as fit, and all of them the same size.
private final class PhotoLayout: NSCollectionViewFlowLayout {
    static let gap: CGFloat = 3
    static let margin: CGFloat = 8

    var cell: CGFloat = 120

    override func prepare() {
        if let width = collectionView?.bounds.width, width > 0 {
            let room = width - 2 * Self.margin
            let count = max(1, ((room + Self.gap) / (cell + Self.gap)).rounded(.down))
            let side = max(20, ((room - (count - 1) * Self.gap) / count * 2).rounded(.down) / 2)
            if itemSize.width != side { itemSize = NSSize(width: side, height: side) }
        }
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        // The titles stay at the top, also while it's only scrolled.
        super.shouldInvalidateLayout(forBoundsChange: newBounds) || newBounds.width != collectionView?.bounds.width
    }
}

final class PhotoCollectionView: NSCollectionView {
    fileprivate weak var coordinator: PhotoGrid.Coordinator?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil { coordinator?.openChosen() }
    }

    override func keyDown(with event: NSEvent) {
        // Space or Return, as in the Finder and in Photos.
        if event.keyCode == 49 || event.keyCode == 36 { coordinator?.openChosen() } else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)), let coordinator else { return nil }
        if !selectionIndexPaths.contains(path) {
            deselectAll(nil)
            selectItems(at: [path], scrollPosition: [])
            coordinator.collectionView(self, didSelectItemsAt: [path])
        }
        let menu = NSMenu()
        for (title, symbol, action) in [("Open", "eye", #selector(PhotoGrid.Coordinator.openFromMenu)), ("Save to Downloads", "arrow.down.circle", #selector(PhotoGrid.Coordinator.saveFromMenu))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = coordinator
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(item)
        }
        return menu
    }
}

// MARK: - Cells

private final class PhotoCell: NSCollectionViewItem {
    static let name = NSUserInterfaceItemIdentifier("photo")
    private var photo: PhonePhoto?
    private weak var thumbnails: PhotoThumbnails?
    private let time = NSTextField(labelWithString: "")
    private let picture = CALayer()

    override func loadView() {
        let view = NSView()
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .never
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.backgroundColor = NSColor.gray.withAlphaComponent(0.16).cgColor
        view.layer?.addSublayer(picture)
        time.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        time.textColor = .white
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 2
        time.shadow = shadow
        time.wantsLayer = true
        view.addSubview(time)
        self.view = view
    }

    func show(_ photo: PhonePhoto, from thumbnails: PhotoThumbnails) {
        (self.photo, self.thumbnails) = (photo, thumbnails)
        time.isHidden = !photo.isVideo
        if photo.isVideo {
            time.stringValue = photo.duration > 0 ? Duration.seconds(photo.duration).formatted(.time(pattern: photo.duration < 3600 ? .minuteSecond : .hourMinuteSecond)) : "Video"
            time.sizeToFit()
            view.needsLayout = true
        }
        view.toolTip = photo.name
        view.setAccessibilityLabel("\(photo.isVideo ? "Video" : "Photo"), \(photo.taken.formatted(date: .long, time: .shortened))")
        thumbnails.want(photo) { [weak self] image in
            guard let self, self.photo == photo else { return }
            put(image)
        }
    }

    private func put(_ image: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        CATransaction.commit()
    }

    /// Out of sight.
    func hide() {
        if let photo { thumbnails?.unwant(photo) }
        photo = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hide()
        put(nil)
        isSelected = false
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = view.bounds
        picture.cornerRadius = GlassMetrics.innerRadius
        CATransaction.commit()
        time.setFrameOrigin(NSPoint(x: view.bounds.width - time.frame.width - 3, y: 2))
    }

    override var isSelected: Bool { didSet { drawEdge() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { drawEdge() } }

    private func drawEdge() {
        let isLit = isSelected && highlightState != .forDeselection || highlightState == .forSelection
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.borderWidth = isLit ? 3 : 0
        picture.borderColor = NSColor.controlAccentColor.cgColor
        CATransaction.commit()
    }
}

final class PhotoHeader: NSView, NSCollectionViewElement {
    static let name = NSUserInterfaceItemIdentifier("month")
    let label = NSTextField(labelWithString: "")
    private let ground = NSVisualEffectView()

    var title: String {
        get { label.stringValue }
        set {
            label.stringValue = newValue
            // It may have shown a shorter month before.
            needsLayout = true
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        ground.material = .headerView
        ground.blendingMode = .withinWindow
        ground.autoresizingMask = [.width, .height]
        ground.frame = bounds
        addSubview(ground)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .labelColor
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: PhotoLayout.margin + 2, y: ((bounds.height - label.frame.height) / 2).rounded()))
    }
}
