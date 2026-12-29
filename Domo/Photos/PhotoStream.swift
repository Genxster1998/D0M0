//
//  PhotoStream.swift
//  Domo
//
//  Plays a video while it's still on the phone: the player says which bytes it
//  needs, and only those are sent. They stay in memory.
//

import AVFoundation
import UniformTypeIdentifiers

final class PhotoStream: NSObject, AVAssetResourceLoaderDelegate {
    private let photo: PhonePhoto
    private let store: PhotoStore
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var pieces: [(start: Int64, task: Task<Data, any Error>)] = []

    private static let pieceSize: Int64 = 2 << 20
    private static let mostPieces = 6

    init(_ photo: PhonePhoto, from store: PhotoStore) {
        self.photo = photo
        self.store = store
    }

    func makePlayer() -> AVPlayer {
        var parts = URLComponents()
        parts.scheme = "domo-photo"
        parts.host = "phone"
        parts.path = "/" + photo.id
        let asset = AVURLAsset(url: parts.url!)
        asset.resourceLoader.setDelegate(self, queue: .main)
        let item = AVPlayerItem(asset: asset)
        // Enough for a slow moment, without taking the whole video.
        item.preferredForwardBufferDuration = 8
        return AVPlayer(playerItem: item)
    }

    func stop() {
        for task in tasks.values { task.cancel() }
        for piece in pieces { piece.task.cancel() }
        tasks = [:]
        pieces = []
    }

    // MARK: - What the player asks for

    nonisolated func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        MainActor.assumeIsolated {
            if let about = request.contentInformationRequest {
                about.contentType = (UTType(filenameExtension: (photo.name as NSString).pathExtension) ?? .mpeg4Movie).identifier
                about.contentLength = photo.size
                about.isByteRangeAccessSupported = true
            }
            tasks[ObjectIdentifier(request)] = Task { await answer(request) }
            return true
        }
    }

    nonisolated func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        MainActor.assumeIsolated { tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel() }
    }

    private func answer(_ request: AVAssetResourceLoadingRequest) async {
        defer { tasks[ObjectIdentifier(request)] = nil }
        do {
            if let wanted = request.dataRequest {
                var place = wanted.currentOffset
                let end = wanted.requestsAllDataToEndOfResource ? photo.size : min(photo.size, wanted.requestedOffset + Int64(wanted.requestedLength))
                while place < end {
                    let start = place / Self.pieceSize * Self.pieceSize
                    let data = try await piece(at: start)
                    try Task.checkCancellation()
                    let part = data.dropFirst(Int(place - start)).prefix(Int(end - place))
                    guard !part.isEmpty else { throw PhotoStore.Problem.failed }
                    wanted.respond(with: Data(part))
                    place += Int64(part.count)
                    // The next one is on its way while this one plays.
                    if place < end, start + Self.pieceSize < photo.size { _ = load(start + Self.pieceSize) }
                }
            }
            request.finishLoading()
        } catch is CancellationError {
        } catch {
            request.finishLoading(with: error)
        }
    }

    private func piece(at start: Int64) async throws -> Data {
        do {
            return try await load(start).value
        } catch {
            pieces.removeAll { $0.start == start }
            throw error
        }
    }

    private func load(_ start: Int64) -> Task<Data, any Error> {
        if let index = pieces.firstIndex(where: { $0.start == start }) {
            let known = pieces.remove(at: index)
            pieces.append(known)
            return known.task
        }
        let task = Task { [store, photo] in try await store.piece(of: photo, from: start, count: min(Self.pieceSize, photo.size - start)) }
        pieces.append((start, task))
        while pieces.count > Self.mostPieces { pieces.removeFirst().task.cancel() }
        return task
    }
}
