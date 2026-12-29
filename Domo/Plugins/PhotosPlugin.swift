//
//  PhotosPlugin.swift
//  Domo
//
//  Brings the phone's photos from Domo for Android, as far as somebody looks
//  at them. Neither adb nor Shizuku is needed.
//

import Foundation
import os

final class PhotosPlugin: DomoPlugin, @unchecked Sendable {
    nonisolated static let requestType = "kdeconnect.domo.photos.request"
    nonisolated static let answerType = "kdeconnect.domo.photos"
    /// Of a list, or of small pictures.
    nonisolated static let mostBytes: Int64 = 64 << 20

    let supportedPacketTypes = [PhotosPlugin.answerType]
    private let folder: URL
    private var stores: [String: PhotoStore] = [:]

    init(folder: URL? = nil) {
        let folder = folder ?? URL.cachesDirectory
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Domo", isDirectory: true)
            .appendingPathComponent("Photos", isDirectory: true)
        self.folder = folder
        DispatchQueue.global(qos: .utility).async {
            for phone in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { PhotoStore.removeOpenOnes(in: phone) }
        }
    }

    func store(for deviceId: String) -> PhotoStore {
        if let store = stores[deviceId] { return store }
        let store = PhotoStore(folder: place(of: deviceId))
        stores[deviceId] = store
        return store
    }

    private func place(of deviceId: String) -> URL {
        folder.appendingPathComponent(deviceId.filter { $0.isLetter || $0.isNumber || $0 == "_" }, isDirectory: true)
    }

    /// Deletes everything of a device that's unpaired.
    func forget(deviceId: String) {
        stores[deviceId] = nil
        try? FileManager.default.removeItem(at: place(of: deviceId))
    }

    // MARK: - What's awaited

    private struct Awaited {
        let ticket: PayloadTicket
        var isArriving = false
    }

    /// Asked for on the main thread, and looked up where payloads arrive.
    nonisolated private static let awaited = OSAllocatedUnfairLock<[String: [PhotoWish: Awaited]]>(initialState: [:])

    nonisolated static func expect(_ wish: PhotoWish, from deviceId: String) {
        var inMemory = true
        if case .file = wish { inMemory = false }
        let new = Awaited(ticket: PayloadTicket(inMemory: inMemory))
        awaited.withLock { $0[deviceId, default: [:]][wish] = new }
    }

    nonisolated static func done(with wish: PhotoWish, from deviceId: String) {
        awaited.withLock { $0[deviceId]?.removeValue(forKey: wish) }?.ticket.cancel()
    }

    nonisolated static func isArriving(_ wish: PhotoWish, from deviceId: String) -> Bool {
        awaited.withLock { $0[deviceId]?[wish]?.isArriving ?? false }
    }

    nonisolated private static func wish(for packet: NetworkPacket, from deviceId: String) -> PhotoWish? {
        awaited.withLock { $0[deviceId]?.keys.first { $0.isAnswered(by: packet) } }
    }

    /// Nil for what nobody asked for, or doesn't want anymore.
    nonisolated static func ticket(for packet: NetworkPacket, size: Int64, from connection: DeviceConnection) -> PayloadTicket? {
        if packet.body["thumbnails"] != nil || packet.string(for: "list") != nil { return size <= mostBytes ? PayloadTicket(inMemory: true) : nil }
        guard let deviceId = connection.peerDeviceInfo?.deviceId, let wish = wish(for: packet, from: deviceId), size <= wish.limit else { return nil }
        return awaited.withLock {
            $0[deviceId]?[wish]?.isArriving = true
            return $0[deviceId]?[wish]?.ticket
        }
    }

    // MARK: - Plugin

    func onConnected(connection: DeviceConnection) {
        guard let info = connection.peerDeviceInfo else { return }
        store(for: info.deviceId).connected(connection, isSupported: info.incomingCapabilities.contains(Self.requestType))
    }

    func onDisconnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        stores[deviceId]?.disconnected(connection)
    }

    private func pairedStore(_ connection: DeviceConnection) -> PhotoStore? {
        guard let deviceId = connection.peerDeviceInfo?.deviceId, TrustStore.shared.pairedDevice(for: deviceId) != nil else { return nil }
        return store(for: deviceId)
    }

    private func wish(for packet: NetworkPacket, _ connection: DeviceConnection) -> PhotoWish? {
        (connection.peerDeviceInfo?.deviceId).flatMap { Self.wish(for: packet, from: $0) }
    }

    /// What comes with a payload is done when that's here.
    func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let store = pairedStore(connection) else { return }
        if packet.bool(for: "changed") { return store.changed() }
        if packet.string(for: "list") != nil { store.canDo(previews: packet.bool(for: "previews")) }
        guard packet.payloadSize ?? 0 <= 0 else { return }
        if let wish = wish(for: packet, connection) {
            store.finish(wish, .failure(PhotoStore.Problem.gone))
        } else if packet.body["thumbnails"] != nil {
            store.thumbnails.came(nil, for: packet.stringArray(for: "thumbnails"), of: [])
        } else if packet.string(for: "list") != nil {
            store.listStays(count: Int(packet.int64(for: "count")))
        }
    }

    func handlePayloadProgress(connection: DeviceConnection, packet: NetworkPacket, fraction: Double) {
        if let wish = wish(for: packet, connection) { pairedStore(connection)?.progressed(wish, fraction) }
    }

    func handlePayload(connection: DeviceConnection, packet: NetworkPacket, fileURL: URL) {
        if let wish = wish(for: packet, connection) { pairedStore(connection)?.fileCame(wish, at: fileURL) }
    }

    func handlePayload(connection: DeviceConnection, packet: NetworkPacket, data: Data) {
        guard let store = pairedStore(connection) else { return }
        if let wish = wish(for: packet, connection) {
            store.finish(wish, .success(.data(data)))
        } else if packet.body["thumbnails"] != nil {
            store.thumbnails.came(data, for: packet.stringArray(for: "thumbnails"), of: store.photos)
        } else if let name = packet.string(for: "list"), name.utf8.count < 200 {
            let hasOnlyChanges = packet.bool(for: "changes")
            DomoLog("[Photos] \(hasOnlyChanges ? "Changes" : "A list") of \(packet.int64(for: "count")) in \(data.count) bytes")
            store.listCame(data, name: name, hasOnlyChanges: hasOnlyChanges)
        }
    }

    func handlePayloadFailure(connection: DeviceConnection, packet: NetworkPacket, error: Error) {
        // Somebody left, and may have asked for the same again since.
        guard !(error is CancellationError) else { return }
        guard let store = pairedStore(connection) else { return }
        if let wish = wish(for: packet, connection) {
            store.finish(wish, .failure(PhotoStore.Problem.failed))
        } else if packet.body["thumbnails"] != nil {
            store.thumbnails.came(nil, for: packet.stringArray(for: "thumbnails"), of: [])
        }
    }
}
