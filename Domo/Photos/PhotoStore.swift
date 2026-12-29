//
//  PhotoStore.swift
//  Domo
//
//  One phone's photos. The list and the small pictures stay on this Mac, so
//  they're there at once the next time, encrypted for Domo alone (see Vault).
//  A photo that's opened comes as large as the screen, and stays in memory. A
//  whole file only comes to be saved or dragged somewhere.
//

import AppKit
import Foundation
import ImageIO
import Observation
import os

@Observable
final class PhotoStore {
    enum State { case unsupported, away, loading, ready, silent }

    enum Problem: LocalizedError {
        case away, gone, failed

        var errorDescription: String? {
            switch self {
            case .away: "The phone isn't connected."
            case .gone: "The phone doesn't have it anymore."
            case .failed: "It didn't arrive. Try again."
            }
        }
    }

    private(set) var photos: [PhonePhoto] = []
    private(set) var state = State.away
    /// Goes up with every new list.
    private(set) var version = 0
    /// Whether the phone's app can send previews and pieces of files.
    private(set) var hasPreviews = true
    /// How much of a file to be saved is here, by id.
    private(set) var progress: [String: Double] = [:]

    @ObservationIgnored let folder: URL
    @ObservationIgnored private let vault: Vault
    @ObservationIgnored private weak var connection: DeviceConnection?
    /// The phone's name for the list that's here.
    @ObservationIgnored private var listName: String?
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var patience: Task<Void, Never>?
    @ObservationIgnored private var rest: Task<Void, Never>?
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var waiting: [PhotoWish: [UUID: CheckedContinuation<Arrival, any Error>]] = [:]
    /// Of the last few that were opened, as they came.
    @ObservationIgnored private var previews: [(key: String, data: Data)] = []
    @ObservationIgnored private(set) lazy var thumbnails = PhotoThumbnails(folder: folder.appendingPathComponent("Small", isDirectory: true), vault: vault) { [weak self] ids in
        self?.send(["thumbnails": ids]) ?? false
    }

    init(folder: URL, vault: Vault = .shared) {
        self.folder = folder
        self.vault = vault
    }

    private var listFile: URL { folder.appendingPathComponent("list.sealed") }

    // MARK: - The connection

    /// Nil for a phone whose app can't do this.
    func connected(_ connection: DeviceConnection?, isSupported: Bool) {
        self.connection = isSupported ? connection : nil
        if !isSupported { state = .unsupported } else if state == .away || state == .unsupported { state = photos.isEmpty ? .loading : .ready }
        if isSupported, viewers > 0 { refresh() }
    }

    func disconnected(_ connection: DeviceConnection) {
        guard self.connection === connection else { return }
        self.connection = nil
        state = .away
        patience?.cancel()
        thumbnails.giveUp()
        for wish in Array(waiting.keys) { finish(wish, .failure(Problem.away)) }
    }

    @discardableResult
    private func send(_ body: [String: Any]) -> Bool {
        guard let connection else { return false }
        connection.send(packet: NetworkPacket(type: PhotosPlugin.requestType, body: body))
        return true
    }

    // MARK: - The list

    /// As long as somebody looks at them.
    func watch() async {
        viewers += 1
        rest?.cancel()
        defer {
            viewers -= 1
            if viewers == 0 { restSoon() }
        }
        await load()
        refresh()
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Gives the memory back when nobody has looked for a while.
    private func restSoon() {
        rest = Task {
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, viewers == 0 else { return }
            previews = []
            thumbnails.forgetImages()
        }
    }

    private func load() async {
        guard !isLoaded else { return }
        isLoaded = true
        let (file, small, vault) = (listFile, thumbnails.folder, vault)
        let known = try? await Background.run { () -> (name: String, photos: [PhonePhoto])? in
            Self.tidy(small, keeping: 200 << 20)
            // The phone's name for it, and then the list as it came.
            guard let data = vault.open(try Data(contentsOf: file), about: "photo list") else { return nil }
            var reader = ByteReader(data)
            guard let name = reader.text(), let rest = reader.rest(), let photos = PhonePhoto.list(in: rest) else { return nil }
            return (name, photos)
        }
        guard let known, listName == nil else { return }
        listName = known.name
        take(known.photos)
    }

    func refresh() {
        var body: [String: Any] = [:]
        if let listName {
            body = ["list": listName, "since": photos.map(\.changed).max() ?? 0, "have": photos.count]
        }
        guard send(body) else { return }
        if photos.isEmpty { state = .loading }
        patience?.cancel()
        patience = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, photos.isEmpty { state = .silent }
        }
    }

    /// Something is new on the phone.
    func changed() { if viewers > 0 { refresh() } }

    func canDo(previews: Bool) { if hasPreviews != previews { hasPreviews = previews } }

    /// The one that's here is still right, or the phone has none.
    func listStays(count: Int) {
        patience?.cancel()
        if count == 0, !photos.isEmpty { take([]) }
        state = .ready
    }

    func listCame(_ data: Data, name: String, hasOnlyChanges: Bool) {
        patience?.cancel()
        let (file, folder, vault, old) = (listFile, self.folder, vault, photos)
        Task {
            let photos = try? await Background.run { () -> [PhonePhoto]? in
                let photos: [PhonePhoto], list: Data
                if hasOnlyChanges {
                    guard let new = PhonePhoto.list(old, after: data, named: name) else { return nil }
                    (photos, list) = new
                } else {
                    guard let all = PhonePhoto.list(in: data) else { return nil }
                    (photos, list) = (all, data)
                }
                let head = Data(name.utf8)
                if let sealed = vault.seal(Data([UInt8(head.count >> 8), UInt8(head.count & 0xFF)]) + head + list, about: "photo list") {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try? sealed.write(to: file, options: .atomic)
                }
                return photos
            }
            guard let photos = photos ?? nil else {
                DomoLog("[Photos] \(hasOnlyChanges ? "The changes don't fit, so all of it is needed" : "The list can't be read")")
                if hasOnlyChanges {
                    listName = nil
                    refresh()
                }
                return
            }
            listName = name
            take(photos)
            state = .ready
        }
    }

    private func take(_ photos: [PhonePhoto]) {
        self.photos = photos
        version += 1
        if state == .loading || state == .silent { state = .ready }
    }

    // MARK: - Larger ones

    enum Arrival: Sendable {
        case data(Data), file(URL)
    }

    /// Asks the phone. Once nobody waits anymore, it stops sending.
    private func get(_ wish: PhotoWish) async throws -> Arrival {
        guard let connection else { throw Problem.away }
        let deviceId = connection.peerDeviceInfo?.deviceId ?? "", me = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                let isFirst = waiting[wish] == nil
                waiting[wish, default: [:]][me] = continuation
                guard isFirst else { return }
                PhotosPlugin.expect(wish, from: deviceId)
                guard send(wish.request) else { return finish(wish, .failure(Problem.away)) }
                if case .file(let id) = wish { progress[id] = 0 }
                Task {
                    // From the first piece on, the transfer itself tells if it fails.
                    try? await Task.sleep(for: .seconds(20))
                    if waiting[wish]?[me] != nil, !PhotosPlugin.isArriving(wish, from: deviceId) { finish(wish, .failure(Problem.failed)) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.leave(wish, me) }
        }
    }

    private func leave(_ wish: PhotoWish, _ me: UUID) {
        guard let mine = waiting[wish]?.removeValue(forKey: me) else { return }
        mine.resume(throwing: CancellationError())
        if waiting[wish]?.isEmpty == true { finish(wish, .failure(CancellationError())) }
    }

    func finish(_ wish: PhotoWish, _ result: Result<Arrival, any Error>) {
        if let deviceId = connection?.peerDeviceInfo?.deviceId { PhotosPlugin.done(with: wish, from: deviceId) }
        if case .file(let id) = wish { progress[id] = nil }
        for continuation in (waiting.removeValue(forKey: wish) ?? [:]).values { continuation.resume(with: result) }
    }

    func progressed(_ wish: PhotoWish, _ fraction: Double) {
        if case .file(let id) = wish, progress[id] != nil { progress[id] = fraction }
    }

    /// The file is deleted once this returns.
    func fileCame(_ wish: PhotoWish, at url: URL) {
        guard waiting[wish] != nil else { return }
        let parked = FileManager.default.temporaryDirectory.appendingPathComponent("domo-photo-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: url, to: parked)
            finish(wish, .success(.file(parked)))
        } catch {
            finish(wish, .failure(Problem.failed))
        }
    }

    private func bytes(_ wish: PhotoWish) async throws -> Data {
        guard case .data(let data) = try await get(wish) else { throw Problem.failed }
        return data
    }

    /// A piece of the file as it is.
    func piece(of photo: PhonePhoto, from start: Int64, count: Int64) async throws -> Data {
        try await bytes(.piece(photo.id, from: start, count: count))
    }

    /// Sharp on a screen where its longer side has that many pixels.
    func preview(of photo: PhonePhoto, side: Int) async throws -> Data {
        // A few sizes, so another window size doesn't always need another one.
        let side = [1280, 1920, 2560].first { $0 >= side } ?? 3200, key = "\(photo.key)-\(side)"
        if let index = previews.firstIndex(where: { $0.key == key }) {
            let known = previews.remove(at: index)
            previews.append(known)
            return known.data
        }
        let start = Date()
        defer { DomoLog("[Photos] \(photo.isOwnPreview ? "A small photo" : "A preview of \(side)") took \(start.timeIntervalSinceNow.magnitude.formatted(.number.precision(.fractionLength(2)))) s") }
        let data = photo.isOwnPreview ? try await piece(of: photo, from: 0, count: photo.size) : try await bytes(.preview(photo.id, side: side))
        previews.removeAll { $0.key == key }
        previews.append((key, data))
        while previews.count > 6 || previews.count > 1 && previews.reduce(0, { $0 + $1.data.count }) > 12 << 20 { previews.removeFirst() }
        return data
    }

    /// Puts the whole file there, and nowhere else.
    func deliver(_ photo: PhonePhoto, to place: URL) async throws {
        guard case .file(let file) = try await get(.file(photo.id)) else { throw Problem.failed }
        try await Background.run {
            defer { try? FileManager.default.removeItem(at: file) }
            try FileManager.default.moveItem(at: file, to: place)
        }
    }

    /// Saves it in the Downloads folder.
    func save(_ photo: PhonePhoto, in folder: URL = .downloadsDirectory) async throws -> URL {
        // The name comes from the phone, so it must not lead anywhere else.
        var name = photo.name.map { "/:\\\0".contains($0) ? "_" : String($0) }.joined()
        if name.isEmpty || name.hasPrefix(".") { name = "Photo \(photo.id)\(name)" }
        let whole = folder.appendingPathComponent(name)
        var place = whole, number = 2
        while FileManager.default.fileExists(atPath: place.path) {
            place = folder.appendingPathComponent("\(whole.deletingPathExtension().lastPathComponent) \(number)").appendingPathExtension(whole.pathExtension)
            number += 1
        }
        try await deliver(photo, to: place)
        return place
    }

    // MARK: - Room

    /// Deletes what wasn't used for the longest time until the rest fits.
    nonisolated static func tidy(_ folder: URL, keeping most: Int) {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        var files: [(url: URL, size: Int, date: Date)] = [], total = 0
        for case let url as URL in all {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let size = values.totalFileAllocatedSize ?? 0
            files.append((url, size, values.contentModificationDate ?? .distantPast))
            total += size
        }
        for file in files.sorted(by: { $0.date < $1.date }) {
            guard total > most else { break }
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    /// Up to build 36, small pictures and opened photos lay open here.
    nonisolated static func removeOpenOnes(in folder: URL) {
        let files = FileManager.default
        try? files.removeItem(at: folder.appendingPathComponent("Whole"))
        try? files.removeItem(at: folder.appendingPathComponent("list"))
        let small = folder.appendingPathComponent("Small")
        for file in (try? files.contentsOfDirectory(at: small, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "jpg" {
            try? files.removeItem(at: file)
        }
    }

    #if DEBUG
    func showDemo(_ photos: [PhonePhoto], pictures: [String: CGImage]) {
        isLoaded = true
        take(photos)
        state = .ready
        thumbnails.showDemo(pictures)
    }

    func showDemo(preview: Data, of photo: PhonePhoto) {
        for side in [1280, 1920, 2560, 3200] { previews.append(("\(photo.key)-\(side)", preview)) }
    }
    #endif
}

/// Something that the phone is asked for, and by which its answer is known.
nonisolated enum PhotoWish: Hashable, Sendable {
    case preview(String, side: Int)
    case piece(String, from: Int64, count: Int64)
    case file(String)

    var request: [String: Any] {
        switch self {
        case .preview(let id, let side): ["preview": id, "side": side]
        case .piece(let id, let from, let count): ["file": id, "from": from, "length": count]
        case .file(let id): ["file": id]
        }
    }

    /// Whether that's the answer to it. A preview's doesn't tell the size.
    func isAnswered(by packet: NetworkPacket) -> Bool {
        switch self {
        case .preview(let id, _): packet.string(for: "preview") == id
        case .file(let id): packet.string(for: "file") == id && packet.body["from"] == nil
        case .piece(let id, let from, let count):
            packet.string(for: "file") == id && packet.body["from"] != nil && packet.int64(for: "from") == from && packet.int64(for: "length") == count
        }
    }

    /// The most that may come.
    var limit: Int64 {
        switch self {
        case .preview: 32 << 20
        case .piece(_, _, let count): count
        case .file: .max
        }
    }
}

// MARK: - Small pictures

/// Loads the small pictures that cells want. Those that were wanted last come
/// first, then what's about to come into sight. What went out of sight again
/// isn't asked for at all.
final class PhotoThumbnails {
    let folder: URL
    private let vault: Vault
    private let ask: ([String]) -> Bool
    private let memory = NSCache<NSString, CGImage>()
    private var wanted: [String: (photo: PhonePhoto, show: (CGImage) -> Void)] = [:]
    /// Not in sight yet.
    private var expected: [String: PhonePhoto] = [:]
    /// Not here, so the phone has to send them. The last one is the next.
    private var queue: [String] = []
    /// What the phone is working on.
    private var asked: [Set<String>] = []
    private var isDue = false

    private static let batch = 24
    /// While one is on its way, the phone makes the next.
    private static let atOnce = 2

    init(folder: URL, vault: Vault = .shared, ask: @escaping ([String]) -> Bool) {
        self.folder = folder
        self.vault = vault
        self.ask = ask
        memory.totalCostLimit = 48 << 20
    }

    func inMemory(_ photo: PhonePhoto) -> CGImage? { memory.object(forKey: photo.key as NSString) }
    func forgetImages() { memory.removeAllObjects() }

    func want(_ photo: PhonePhoto, _ show: @escaping (CGImage) -> Void) {
        if let image = inMemory(photo) { return show(image) }
        wanted[photo.id] = (photo, show)
        // Already on its way, but now it's urgent.
        if expected.removeValue(forKey: photo.id) != nil, let place = queue.firstIndex(of: photo.id) {
            queue.append(queue.remove(at: place))
            return askSoon()
        }
        find(photo)
    }

    func unwant(_ photo: PhonePhoto) {
        wanted[photo.id] = nil
        if expected[photo.id] == nil { queue.removeAll { $0 == photo.id } }
    }

    /// What comes next if it's scrolled on. Takes the place of the ones before.
    func expect(_ photos: [PhonePhoto]) {
        let new = photos.filter { wanted[$0.id] == nil && inMemory($0) == nil }, ids = Set(new.map(\.id))
        let over = Set(expected.keys).subtracting(ids)
        if !over.isEmpty {
            queue.removeAll { over.contains($0) && wanted[$0] == nil }
            for id in over { expected[id] = nil }
        }
        for photo in new where expected[photo.id] == nil {
            expected[photo.id] = photo
            find(photo)
        }
    }

    private func find(_ photo: PhonePhoto) {
        let (file, vault) = (file(of: photo), vault)
        Task {
            let image = try? await Background.run { vault.open(try Data(contentsOf: file), about: file.lastPathComponent).flatMap { Self.decode($0) } }
            if let image = image ?? nil { return came(image, for: photo) }
            guard !queue.contains(photo.id), !asked.contains(where: { $0.contains(photo.id) }) else { return }
            if wanted[photo.id] != nil { queue.append(photo.id) } else if expected[photo.id] != nil { queue.insert(photo.id, at: 0) } else { return }
            askSoon()
        }
    }

    /// The phone is gone.
    func giveUp() {
        queue = []
        asked = []
        expected = [:]
    }

    /// Cells come one by one, and are asked for together.
    private func askSoon() {
        guard !isDue else { return }
        isDue = true
        Task {
            try? await Task.sleep(for: .milliseconds(25))
            isDue = false
            askForNext()
        }
    }

    private func askForNext() {
        while asked.count < Self.atOnce, !queue.isEmpty {
            let next = Array(queue.suffix(Self.batch).reversed())
            guard ask(next) else { return queue = [] }
            queue.removeLast(next.count)
            let batch = Set(next)
            asked.append(batch)
            Task {
                // The phone may never answer.
                try? await Task.sleep(for: .seconds(15))
                if asked.contains(batch) { answered(next) }
            }
        }
    }

    private func answered(_ ids: [String]) {
        let batch = Set(ids)
        if let index = asked.firstIndex(of: batch) { asked.remove(at: index) }
        askForNext()
    }

    /// `ids` also has those without a picture.
    func came(_ data: Data?, for ids: [String], of photos: [PhonePhoto]) {
        answered(ids)
        guard let data else { return }
        let here = Set(ids), known = Dictionary(photos.lazy.filter { here.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let (folder, vault) = (folder, vault), files = known.mapValues { file(of: $0) }
        Task {
            let images = try? await Background.run { () -> [String: CGImage] in
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var images: [String: CGImage] = [:]
                for (id, picture) in PhonePhoto.thumbnails(in: data) {
                    guard let file = files[id], let image = Self.decode(picture) else { continue }
                    try? vault.seal(picture, about: file.lastPathComponent)?.write(to: file)
                    images[id] = image
                }
                return images
            }
            for (id, image) in images ?? [:] { if let photo = known[id] { came(image, for: photo) } }
        }
    }

    private func came(_ image: CGImage, for photo: PhonePhoto) {
        memory.setObject(image, forKey: photo.key as NSString, cost: image.bytesPerRow * image.height)
        expected[photo.id] = nil
        if let want = wanted[photo.id], want.photo == photo {
            wanted[photo.id] = nil
            want.show(image)
        }
    }

    private func file(of photo: PhonePhoto) -> URL { folder.appendingPathComponent(photo.key + ".sealed") }

    /// Drawn right here, and not on the main thread when it's first shown.
    nonisolated static func decode(_ data: Data, side: Int = 320) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    #if DEBUG
    func showDemo(_ pictures: [String: CGImage]) {
        for (key, picture) in pictures { memory.setObject(picture, forKey: key as NSString) }
    }
    #endif
}
