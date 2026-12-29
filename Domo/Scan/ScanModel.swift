//
//  ScanModel.swift
//  Domo
//
//  A scan: the camera, the pages that were taken with it, and what becomes of
//  them. The camera only runs while somebody looks at its picture.
//

import AppKit
import CoreImage
import Observation
import UniformTypeIdentifiers

/// What a key does in a scan window.
enum ScanKey: Equatable {
    case shoot, escape, delete, previous, next
    case save, copy, new, undo, turn, zoomIn, zoomOut
}

@Observable
final class ScanModel {
    /// The corners of a page while they're being moved.
    struct Crop {
        let page: ScanPage.ID
        let turns: Int
        /// In the photo as it's shown, which is turned like the page.
        var corners: PageCorners
        /// Width to height, turned too.
        let shape: CGFloat
        /// Comes a moment later.
        var image: CGImage?
        var isLooking = false
    }

    struct Saved {
        var place: URL
        var files: [URL]
        /// When they were written, to notice when somebody else changes them.
        var dates: [Date?]
        var pages: [ScanPage]
        var format: ScanFormat
    }

    /// Makes the finished picture of a page, and then reads it.
    private struct Work {
        let number: Int
        /// Without a picture if there's newer work on that page.
        let drawing: Task<PageFace?, Never>
        let reading: Task<Void, Never>
        var isDrawn = false

        func cancel() {
            drawing.cancel()
            reading.cancel()
        }
    }

    let camera: ScanCamera
    let settings: ScanSettings

    // What there is.
    private(set) var pages: [ScanPage] = []
    private(set) var faces: [ScanPage.ID: PageFace] = [:]
    /// Pictures that aren't pages yet.
    private(set) var pending = 0
    /// The page that is shown; nil for the camera.
    private(set) var selection: ScanPage.ID?
    private(set) var crop: Crop?
    private(set) var saved: Saved?

    // What's going on.
    private(set) var watch = PageWatch()
    private(set) var isTaking = false
    /// Goes up with every picture that was taken.
    private(set) var flashes = 0
    private(set) var isSaving = false
    private(set) var isPaused = false
    private(set) var note: MirrorWindowModel.Note?

    /// For questions, which are asked in the window.
    @ObservationIgnored weak var window: NSWindow?
    /// It can be seen, as far as other windows and the Mac's display go.
    @ObservationIgnored var isVisible = false { didSet { if isVisible != oldValue { tend() } } }
    @ObservationIgnored var isMacAsleep = false { didSet { if isMacAsleep != oldValue { tend() } } }
    @ObservationIgnored private(set) var isOpen = false
    /// Being dragged to another place among the others.
    @ObservationIgnored var dragged: ScanPage.ID?
    /// Seconds until the camera goes off: while its picture can't be seen, and
    /// while nobody does anything.
    @ObservationIgnored var restsAfter = 20.0
    @ObservationIgnored var pausesAfter = 300.0

    @ObservationIgnored private let storage: MirrorSettings
    @ObservationIgnored private var eye: ScanEye?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var noting: Task<Void, Never>?
    @ObservationIgnored private var lastUse = Date()
    @ObservationIgnored private var lastPrint: PagePrint?
    /// Makes pages of pictures, one after the other.
    @ObservationIgnored private var making: Task<Void, Never>?
    @ObservationIgnored private var works: [ScanPage.ID: Work] = [:]
    @ObservationIgnored private var workNumber = 0
    @ObservationIgnored private var lines: [ScanPage.ID: [PageLine]] = [:]
    @ObservationIgnored private var deleted: [(page: ScanPage, index: Int)] = []
    /// Tells pictures of this scan from those of one that was thrown away.
    @ObservationIgnored private var scanNumber = 0

    init(camera: ScanCamera, settings: ScanSettings = .shared, storage: MirrorSettings = .shared) {
        self.camera = camera
        self.settings = settings
        self.storage = storage
        let eye = ScanEye { [weak self] in self?.see($0) }
        self.eye = eye
        camera.output.watch { eye.see($0) }
        camera.onButton = { [weak self] in self?.phoneButtonPressed() }
    }

    var link: PhoneLink { camera.link }

    // MARK: - The camera

    var mode: ScanMode {
        get { settings.mode }
        set {
            guard newValue != settings.mode else { return }
            settings.mode = newValue
            watch = PageWatch()
            select(nil)
        }
    }

    /// Quarters clockwise that bring its picture upright.
    var turns: Int { camera.isFront ? settings.frontTurns : settings.backTurns }

    /// Of its upright picture.
    var pictureSize: CGSize { turns % 2 == 0 ? camera.size : CGSize(width: camera.size.height, height: camera.size.width) }

    func open() {
        isOpen = true
        goOn()
    }

    /// The pages stay, for when it's opened again.
    func close() {
        isOpen = false
        crop = nil
        tend()
    }

    private var isLooking: Bool { isOpen && isVisible && !isMacAsleep && !isPaused && selection == nil }

    /// Brings the camera in line with whether anybody looks at its picture.
    private func tend() {
        resting?.cancel()
        resting = nil
        eye?.look(forPages: isLooking && mode == .document, turns: turns)
        camera.setHidden(!isLooking)
        MacPower.shared.set(.scanning, isLooking)
        if isLooking {
            if camera.phase == .off { camera.start() }
            resting = Task { [weak self] in
                // Everything somebody does takes the end farther away.
                while let left = self?.secondsUntilPause, left > 0 {
                    try? await Task.sleep(for: .seconds(left))
                    if Task.isCancelled { return }
                }
                self?.pause()
            }
            return
        }
        watch = PageWatch()
        if !isOpen || isPaused || isMacAsleep { return camera.stop() }
        let seconds = restsAfter
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.camera.stop() }
        }
    }

    private var secondsUntilPause: Double { pausesAfter - Date().timeIntervalSince(lastUse) }

    /// Somebody did something.
    func touch() { lastUse = Date() }

    private func pause() {
        isPaused = true
        tend()
    }

    /// After a pause, or when the camera failed.
    func goOn() {
        isPaused = false
        touch()
        if case .failed = camera.phase { camera.stop() }
        tend()
    }

    func turnView() {
        touch()
        if camera.isFront { settings.frontTurns = (settings.frontTurns + 1) % 4 } else { settings.backTurns = (settings.backTurns + 1) % 4 }
        watch = PageWatch()
        tend()
    }

    func turnAround() {
        touch()
        camera.turnAround()
        watch = PageWatch()
        tend()
    }

    func toggleLight() {
        touch()
        camera.setLight(!camera.isLit)
    }

    func zoom(by steps: Int) {
        touch()
        camera.zoom(by: steps)
    }

    private func see(_ sight: ScanEye.Sight) {
        guard isLooking, mode == .document, camera.isLive else { return }
        let before = (watch.corners == nil, watch.isDone)
        watch.see(sight.corners, print: sight.print, at: sight.time)
        lastPrint = sight.print
        if before != (watch.corners == nil, watch.isDone) { touch() }
        if settings.isAutomatic, watch.progress >= 1 { take() }
    }

    /// What to do next, in a few words.
    var hint: String? {
        guard camera.isLive, !isPaused, selection == nil, mode == .document else { return nil }
        if isTaking || settings.isAutomatic && watch.progress > 0.15 { return "Hold still…" }
        if watch.isDone { return "Got it. Now the next page, or save." }
        return watch.corners == nil ? "Point the camera at a page" : nil
    }

    // MARK: - Taking pictures

    private static let shutter = NSSound(contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif",
                                         byReference: true)

    /// They are taken with the phone in the hand, so its buttons do it too.
    private func phoneButtonPressed() {
        guard settings.hearsButtons, isOpen else { return }
        shoot()
    }

    /// The shutter button, from wherever the window is right now.
    func shoot() {
        touch()
        if crop != nil { return endCrop(keeping: true) }
        if isPaused { return goOn() }
        if selection != nil { return select(nil) }
        if case .failed = camera.phase { return goOn() }
        take()
    }

    private func take() {
        guard camera.isLive, !isTaking, let eye else { return }
        isTaking = true
        touch()
        let mode = mode, outline = mode == .document ? watch.corners : nil, look = mode == .document ? settings.look : .original
        let focus = PageCorners.usualFocus * camera.magnification, print = lastPrint, spare = camera.output.picture
        Task {
            let picture = await eye.sharpest(at: outline, spare: spare)
            isTaking = false
            guard let picture else { return show(.init(text: "The camera didn't send a picture", symbol: "exclamationmark.triangle")) }
            if mode == .document { watch.took(print) }
            flashes += 1
            if settings.clicks {
                Self.shutter?.stop()
                Self.shutter?.play()
            }
            if settings.buzzes { camera.buzz() }
            make { PageMaker.page(from: picture, mode: mode, outline: outline, look: look, focus: focus) }
        }
    }

    private func make(_ work: @escaping @Sendable () -> ScanPage?) {
        pending += 1
        let before = making, scan = scanNumber
        making = Task {
            await before?.value
            guard scan == scanNumber else { return }
            let page = try? await Background.run { work() }
            guard scan == scanNumber else { return }
            pending -= 1
            guard let page else { return show(.init(text: "That picture couldn't be used", symbol: "exclamationmark.triangle")) }
            pages.append(page)
            finish(page)
        }
    }

    /// Makes the finished picture of a page, and reads what's on it.
    private func finish(_ page: ScanPage) {
        works[page.id]?.cancel()
        lines[page.id] = nil
        workNumber += 1
        let number = workNumber
        let drawing = Task { () -> PageFace? in
            defer { if works[page.id]?.number == number { works[page.id]?.isDrawn = true } }
            guard let face = try? await Background.run({ PageMaker.face(of: page) }), !Task.isCancelled else { return nil }
            faces[page.id] = face
            guard !page.isTurnSure else { return face }
            // macOS was still getting ready to read when this was made. Now
            // that it's shown, there's time to find out which way up it is.
            let quarters = (try? await Background.run { PageMaker.turns(of: face) }) ?? 0
            guard !Task.isCancelled, let index = pages.firstIndex(where: { $0.id == page.id }) else { return nil }
            pages[index].isTurnSure = true
            guard quarters != 0 else { return face }
            pages[index].turns = (page.turns + quarters) % 4
            finish(pages[index])
            return nil
        }
        let reading = Task {
            defer { if works[page.id]?.number == number { works[page.id] = nil } }
            guard let face = await drawing.value, !Task.isCancelled else { return }
            let found = try? await Background.run { PageReader.lines(in: face.image) }
            if !Task.isCancelled { lines[page.id] = found ?? [] }
        }
        works[page.id] = Work(number: number, drawing: drawing, reading: reading)
    }

    /// Waits until every picture is a page and, if that matters, every page was
    /// read.
    func settle(reading: Bool = true) async {
        while pending > 0, let making { await making.value }
        while let work = works.values.first(where: { reading || !$0.isDrawn }) {
            if reading { await work.reading.value } else { _ = await work.drawing.value }
        }
    }

    private var isReading: Bool { !works.isEmpty || pending > 0 }

    // MARK: - Pages

    /// With the ones that are still being made.
    var count: Int { pages.count + pending }
    var hasPages: Bool { count > 0 }
    var selected: ScanPage? { selection.flatMap { id in pages.first { $0.id == id } } }

    func number(of page: ScanPage) -> Int { (pages.firstIndex { $0.id == page.id } ?? 0) + 1 }

    /// Nil goes back to the camera.
    func select(_ id: ScanPage.ID?) {
        touch()
        crop = nil
        selection = id
        tend()
    }

    /// The camera comes after the last page.
    func step(by steps: Int) {
        let index = selection.flatMap { id in pages.firstIndex { $0.id == id } } ?? pages.count
        let next = min(max(index + steps, 0), pages.count)
        if next != index { select(next < pages.count ? pages[next].id : nil) }
    }

    private func change(_ id: ScanPage.ID, _ work: (inout ScanPage) -> Void) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        touch()
        var page = pages[index]
        work(&page)
        guard page != pages[index] else { return }
        pages[index] = page
        finish(page)
    }

    func turn(_ id: ScanPage.ID, by quarters: Int) {
        change(id) { page in
            page.turns = ((page.turns + quarters) % 4 + 4) % 4
            page.isTurnSure = true
        }
    }

    func setLook(_ look: PageLook, of id: ScanPage.ID) { change(id) { $0.look = look } }
    func setLookOfAll(_ look: PageLook) { pages.map(\.id).forEach { setLook(look, of: $0) } }

    /// To the place of another one.
    func move(_ id: ScanPage.ID, to other: ScanPage.ID) {
        guard let from = pages.firstIndex(where: { $0.id == id }), let to = pages.firstIndex(where: { $0.id == other }), from != to else { return }
        pages.insert(pages.remove(at: from), at: to)
    }

    func delete(_ id: ScanPage.ID) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        works.removeValue(forKey: id)?.cancel()
        deleted.append((pages.remove(at: index), index))
        if selection == id { select(pages.isEmpty ? nil : pages[min(index, pages.count - 1)].id) }
        show(.init(text: "Page deleted. ⌘Z brings it back.", symbol: "trash"))
    }

    func undoDelete() {
        guard let (page, index) = deleted.popLast() else { return }
        pages.insert(page, at: min(index, pages.count))
        select(page.id)
        show(nil)
        // It may have been deleted before it was done.
        if faces[page.id] == nil || lines[page.id] == nil { finish(page) }
    }

    /// What can be read on a page, or on all of them.
    func text(of id: ScanPage.ID? = nil) -> String {
        pages.filter { id == nil || $0.id == id }.map { page in (lines[page.id] ?? []).map(\.text).joined(separator: "\n") }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: - Corners

    func startCrop() {
        guard let page = selected, crop == nil else { return }
        let size = page.turns % 2 == 0 ? page.size : CGSize(width: page.size.height, height: page.size.width)
        crop = Crop(page: page.id, turns: page.turns, corners: (page.corners ?? .whole).turned(page.turns), shape: size.width / max(size.height, 1))
        Task {
            let image = try? await Background.run { PageMaker.upright(page, side: 2400) }
            if crop?.page == page.id { crop?.image = image }
        }
    }

    func setCrop(_ corners: PageCorners) {
        touch()
        crop?.corners = corners
    }

    /// Looks for the page in its photo again.
    func findCrop() {
        guard let image = crop?.image, let id = crop?.page, crop?.isLooking == false else { return }
        crop?.isLooking = true
        Task {
            let found = try? await Background.run { PageFinder.corners(in: image).map { PageFinder.refined($0, in: image).inside } }
            guard crop?.page == id else { return }
            crop?.isLooking = false
            if let found { crop?.corners = found } else { show(.init(text: "There's no page to be found in this photo", symbol: "viewfinder")) }
        }
    }

    func endCrop(keeping: Bool) {
        guard let done = crop else { return }
        crop = nil
        guard keeping else { return }
        change(done.page) { page in
            page.corners = page.mode == .photo && done.corners == .whole ? nil : done.corners.turned(-done.turns)
        }
    }

    // MARK: - Files

    private var isPhotos: Bool { pages.isEmpty ? mode == .photo : pages.allSatisfy { $0.mode == .photo } }

    var format: ScanFormat {
        get { isPhotos ? settings.photoFormat : settings.documentFormat }
        set { if isPhotos { settings.photoFormat = newValue } else { settings.documentFormat = newValue } }
    }

    var isSaved: Bool { pending == 0 && saved.map { $0.pages == pages && $0.format == format } ?? false }
    var hasUnsaved: Bool { hasPages && !isSaved }

    private var folder: URL { storage.scanFolder(isPhoto: isPhotos) }
    private var newPlace: URL { MirrorSettings.newFile(for: isPhotos ? "Photo" : "Scan", type: format.ending, in: folder) }

    /// Writes everything into one PDF, or into a picture for each page. What
    /// was saved before is replaced, unless somebody changed it since.
    @discardableResult
    func save() async -> Bool {
        guard hasUnsaved, !isSaving else { return !hasUnsaved }
        if let saved, saved.format == format, saved.files.map({ Self.date(of: $0) }) == saved.dates, !saved.dates.contains(nil) {
            return await write(as: format, to: saved.place, replacing: saved.files)
        }
        return await write(as: format, to: newPlace)
    }

    nonisolated private static func date(of file: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date }

    @discardableResult
    func write(as format: ScanFormat, to place: URL, replacing old: [URL] = []) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        touch()
        // Pictures don't have any text in them.
        show(.init(text: format == .pdf && isReading ? "Reading the text…" : "Saving…", symbol: "text.viewfinder", isBusy: true))
        await settle(reading: format == .pdf)
        let pages = pages, content = content
        guard content.count == pages.count, !content.isEmpty else {
            show(.init(text: "Not every page could be finished", symbol: "exclamationmark.triangle"))
            return false
        }
        do {
            let files = try await Background.run { try ScanFile.write(content, as: format, to: place, replacing: old) }
            // Pictures of pages that aren't there any more.
            for file in old where !files.contains(file) { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
            saved = Saved(place: place, files: files, dates: files.map { Self.date(of: $0) }, pages: pages, format: format)
            let name = place.deletingLastPathComponent().lastPathComponent
            show(.init(text: files.count > 1 ? "\(files.count) pictures saved to \(name)" : "Saved to \(name)", symbol: "checkmark", files: files))
            return true
        } catch {
            show(.init(text: "Couldn't save: \(error.localizedDescription)", symbol: "exclamationmark.triangle"))
            return false
        }
    }

    private var content: [ScanFile.Page] { pages.compactMap { page in faces[page.id].map { ScanFile.Page(face: $0, lines: lines[page.id] ?? []) } } }

    func saveAs() {
        guard let window, !pages.isEmpty else { return }
        let panel = NSSavePanel(), place = newPlace
        panel.allowedContentTypes = ScanFormat.allCases.map(\.type)
        panel.showsContentTypes = true
        panel.currentContentType = format.type
        panel.directoryURL = place.deletingLastPathComponent()
        panel.nameFieldStringValue = place.deletingPathExtension().lastPathComponent
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let self, let chosen = panel.url else { return }
            format = ScanFormat.allCases.first { $0.type == UTType(filenameExtension: chosen.pathExtension) } ?? format
            Task { await self.write(as: self.format, to: chosen) }
        }
    }

    /// The page that is shown, as a picture. From the camera, everything, as
    /// the file that saving would make of it.
    func copy() {
        guard hasPages else { return }
        touch()
        if let selection {
            guard let face = faces[selection] else { return }
            Task {
                guard let png = try? await Background.run({ PageMaker.copy(of: face) }) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(png, forType: .png)
                show(.init(text: "Copied", symbol: "checkmark"))
            }
            return
        }
        let format = format
        Task {
            if format == .pdf, isReading { show(.init(text: "Reading the text…", symbol: "text.viewfinder", isBusy: true)) }
            await settle(reading: format == .pdf)
            let content = content, place = Self.scratch(for: newPlace.lastPathComponent)
            guard let files = try? await Background.run({ try ScanFile.write(content, as: format, to: place) }) else {
                return show(.init(text: "Couldn't copy", symbol: "exclamationmark.triangle"))
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(files.map { $0 as NSURL })
            show(.init(text: files.count == 1 ? "Copied as a file" : "Copied as \(files.count) files", symbol: "checkmark"))
        }
    }

    func copyText() {
        touch()
        let id = selection
        Task {
            if isReading { show(.init(text: "Reading the text…", symbol: "text.viewfinder", isBusy: true)) }
            await settle()
            let words = text(of: id)
            guard !words.isEmpty else { return show(.init(text: "There's no text to be found", symbol: "text.viewfinder")) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(words, forType: .string)
            show(.init(text: "Text copied", symbol: "checkmark"))
        }
    }

    /// A place for something that is only passed on.
    private static func scratch(for name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Domo Scans/\(UUID().uuidString)", isDirectory: true).appendingPathComponent(name)
    }

    /// For dragging a page to another place, or out of the window.
    func provider(for page: ScanPage) -> NSItemProvider {
        dragged = page.id
        var provider = NSItemProvider()
        if let face = faces[page.id] {
            let name = newPlace.deletingPathExtension().lastPathComponent + " \(number(of: page))"
            let file = Self.scratch(for: name).appendingPathExtension(face.type.preferredFilenameExtension ?? "jpg")
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? face.data.write(to: file)) != nil { provider = NSItemProvider(object: file as NSURL) }
        }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.scanPage.identifier, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        return provider
    }

    // MARK: - From the start

    /// Throws the pages away. Asks before that if they were never saved.
    func startNew() {
        guard hasUnsaved, let window else { return clear() }
        let alert = Self.question(about: count)
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .alertFirstButtonReturn: Task { if await self.save() { self.clear() } }
            case .alertThirdButtonReturn: clear()
            default: break
            }
        }
    }

    /// Its answers are saving, going back, and doing without.
    static func question(about count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Save the page you scanned?" : "Save the \(count) pages you scanned?"
        alert.informativeText = "Otherwise they are gone."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        return alert
    }

    private func clear() {
        works.values.forEach { $0.cancel() }
        (pages, faces, saved, works, lines, deleted) = ([], [:], nil, [:], [:], [])
        (pending, making) = (0, nil)
        scanNumber += 1
        watch = PageWatch()
        select(nil)
        show(nil)
    }

    // MARK: - Keys and notes

    /// False for a key that means nothing here.
    func press(_ key: ScanKey) -> Bool {
        touch()
        if crop != nil {
            guard key == .shoot || key == .escape else { return false }
            endCrop(keeping: key == .shoot)
            return true
        }
        switch key {
        case .shoot: shoot()
        case .escape:
            guard selection != nil else { return false }
            select(nil)
        case .delete:
            guard let selection else { return false }
            delete(selection)
        case .previous: step(by: -1)
        case .next: step(by: 1)
        case .save: Task { await save() }
        case .copy: copy()
        case .new: startNew()
        case .undo: undoDelete()
        case .turn: if let selection { turn(selection, by: 1) } else { turnView() }
        case .zoomIn: zoom(by: 2)
        case .zoomOut: zoom(by: -2)
        }
        return true
    }

    func show(_ new: MirrorWindowModel.Note?) {
        noting?.cancel()
        note = new
        guard let new, !new.isBusy else { return }
        noting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(new.files.isEmpty ? 3 : 6))
            if !Task.isCancelled { self?.note = nil }
        }
    }

    #if DEBUG
    /// For screenshots: pages and a camera that nobody holds.
    func showDemo(_ pages: [ScanPage], corners: PageCorners? = nil, progress: Double = 0, isDone: Bool = false, selecting index: Int? = nil) {
        for page in pages { faces[page.id] = PageMaker.face(of: page) }
        self.pages = pages
        for page in pages where !page.isTurnSure { finish(page) }
        select(index.map { pages[$0].id })
        watch.showDemo(corners, progress: progress, isDone: isDone)
    }
    #endif
}

extension UTType {
    /// A page that is dragged within the window.
    nonisolated static let scanPage = UTType(exportedAs: "com.genx.domo.scan-page", conformingTo: .data)
}
