//
//  ContactsPlugin.swift
//  Domo
//
//  Keeps a copy of the phone's contacts so Messages and call notifications
//  show names and photos. Like desktop KDE Connect: ask for every contact's ID
//  and last-changed time, then fetch only the vCards that are new or changed.
//  The phone asks the user for contacts permission the first time.
//
//  Copies live in ~/Library/Application Support/Domo/Contacts/<device>, in one
//  file that only Domo can read (see Vault), and are deleted when the device is
//  unpaired. Without the vault's key they stay in memory.
//

import Foundation
import Combine

public final class ContactsPlugin: ObservableObject, DomoPlugin, @unchecked Sendable {
    static let requestAllType = "kdeconnect.contacts.request_all_uids_timestamps"
    // Singular "uid", unlike the other three: that is the name on both sides.
    static let requestVCardsType = "kdeconnect.contacts.request_vcards_by_uid"
    static let responseUIDsType = "kdeconnect.contacts.response_uids_timestamps"
    static let responseVCardsType = "kdeconnect.contacts.response_vcards"

    public let supportedPacketTypes = [responseUIDsType, responseVCardsType]

    /// Contacts per device, published on the main thread.
    @Published private(set) var books: [String: ContactBook] = [:]

    private let queue = DispatchQueue(label: "com.genx.domo.contacts")
    /// Last-changed time per contact ID that's here, per device.
    private var timestamps: [String: [String: Int64]] = [:]
    /// The same as the phone reported it, also for those that are still to come.
    private var offered: [String: [String: Int64]] = [:]
    private var working: [String: ContactBook] = [:]

    private let vault: Vault
    private let root: URL

    init(vault: Vault = .shared, root: URL = .applicationSupportDirectory.appendingPathComponent("Domo/Contacts", isDirectory: true)) {
        self.vault = vault
        self.root = root
        queue.async { self.sealOpenOnes() }
    }

    // MARK: - Lookup

    /// The contact on `deviceId` with this phone number.
    func contact(for number: String, on deviceId: String) -> Contact? {
        books[deviceId]?.contact(for: number)
    }

    /// Same, safe from any thread (the notification plugins run off the main thread).
    func contactNow(for number: String, on deviceId: String) -> Contact? {
        queue.sync { working[deviceId]?.contact(for: number) }
    }

    // MARK: - Plugin

    public func onConnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        queue.async {
            self.loadFromDisk(deviceId)
            connection.send(packet: NetworkPacket(type: Self.requestAllType))
        }
    }

    /// Asks who is new or changed.
    func refresh(connection: DeviceConnection) {
        queue.async { connection.send(packet: NetworkPacket(type: Self.requestAllType)) }
    }

    public func onDisconnected(connection: DeviceConnection) {}

    public func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId else { return }
        queue.async {
            switch packet.type {
            case Self.responseUIDsType: self.reconcile(packet, deviceId: deviceId, connection: connection)
            case Self.responseVCardsType: self.store(packet, deviceId: deviceId)
            default: break
            }
        }
    }

    /// Deletes the copy of a device's contacts, when it's unpaired.
    func forget(deviceId: String) {
        queue.async {
            self.working[deviceId] = nil
            self.timestamps[deviceId] = nil
            self.offered[deviceId] = nil
            try? FileManager.default.removeItem(at: self.directory(for: deviceId))
            self.publish(deviceId)
        }
    }

    // MARK: - Sync

    private func reconcile(_ packet: NetworkPacket, deviceId: String, connection: DeviceConnection) {
        let uids = packet.stringArray(for: "uids")
        let known = timestamps[deviceId] ?? [:]
        var changed: [String] = []
        for uid in uids where known[uid] != packet.int64(for: uid) {
            changed.append(uid)
        }

        // Contacts deleted on the phone.
        let removed = Set(known.keys).subtracting(uids)
        for uid in removed {
            working[deviceId, default: ContactBook()].set(nil, for: uid)
            timestamps[deviceId]?[uid] = nil
        }
        if !removed.isEmpty { save(deviceId) { cards in removed.forEach { cards[$0] = nil } } }
        offered[deviceId] = Dictionary(uids.map { ($0, packet.int64(for: $0)) }, uniquingKeysWith: { $1 })

        DomoLog("[Contacts] \(uids.count) contact(s) on the phone, \(changed.count) to fetch, \(removed.count) removed")
        if !removed.isEmpty { publish(deviceId) }
        guard !changed.isEmpty else { return }
        connection.send(packet: NetworkPacket(type: Self.requestVCardsType, body: ["uids": changed]))
    }

    private func store(_ packet: NetworkPacket, deviceId: String) {
        var book = working[deviceId] ?? ContactBook(), new: [String: String] = [:]
        for uid in packet.stringArray(for: "uids") {
            guard let text = packet.string(for: uid) else { continue }
            new[uid] = text
            timestamps[deviceId, default: [:]][uid] = offered[deviceId]?[uid]
            book.set(VCard.parse(text), for: uid)
        }
        working[deviceId] = book
        save(deviceId) { $0.merge(new) { $1 } }
        DomoLog("[Contacts] Got \(new.count) contact(s)")
        publish(deviceId)
    }

    private func loadFromDisk(_ deviceId: String) {
        guard working[deviceId] == nil else { return }
        var book = ContactBook()
        let saved = saved(in: directory(for: deviceId))
        for (uid, text) in saved?.cards ?? [:] { book.set(VCard.parse(text), for: uid) }
        timestamps[deviceId] = saved?.times ?? [:]
        working[deviceId] = book
        publish(deviceId)
    }

    private func publish(_ deviceId: String) {
        let book = working[deviceId]
        DispatchQueue.main.async { self.books[deviceId] = book }
    }

    // MARK: - Files

    private struct Saved: Codable {
        /// Only of those whose card is here. The others are fetched again.
        var times: [String: Int64] = [:]
        var cards: [String: String] = [:]
    }

    private func directory(for deviceId: String) -> URL {
        root.appendingPathComponent(deviceId.filter { $0.isLetter || $0.isNumber || $0 == "_" }, isDirectory: true)
    }

    private static func file(in directory: URL) -> URL { directory.appendingPathComponent("contacts.sealed") }

    private func saved(in directory: URL) -> Saved? {
        guard let sealed = try? Data(contentsOf: Self.file(in: directory)), let data = vault.open(sealed, about: directory.lastPathComponent) else { return nil }
        return try? PropertyListDecoder().decode(Saved.self, from: data)
    }

    private func save(_ deviceId: String, _ edit: (inout [String: String]) -> Void) {
        let directory = directory(for: deviceId)
        var saved = saved(in: directory) ?? Saved()
        edit(&saved.cards)
        saved.times = (timestamps[deviceId] ?? [:]).filter { saved.cards[$0.key] != nil }
        write(saved, to: directory)
    }

    @discardableResult
    private func write(_ saved: Saved, to directory: URL) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(saved), let sealed = vault.seal(data, about: directory.lastPathComponent) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try sealed.write(to: Self.file(in: directory), options: .atomic)
            return true
        } catch {
            DomoLog("[Contacts] Couldn't save them: \(error.localizedDescription)")
            return false
        }
    }

    /// Up to build 35 each contact was an open file. They're deleted once the
    /// sealed one was read again.
    private func sealOpenOnes() {
        let files = FileManager.default
        for directory in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let index = directory.appendingPathComponent("index.json")
            guard let data = try? Data(contentsOf: index), let times = try? JSONDecoder().decode([String: Int64].self, from: data) else { continue }
            if saved(in: directory) == nil {
                var all = Saved()
                for (uid, time) in times {
                    // The name that the file of this contact had.
                    let name = uid.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : String(format: "_%x", $0.value) }.joined()
                    guard let text = try? String(contentsOf: directory.appendingPathComponent(name + ".vcf"), encoding: .utf8) else { continue }
                    (all.times[uid], all.cards[uid]) = (time, text)
                }
                guard write(all, to: directory), saved(in: directory)?.cards == all.cards else { continue }
            }
            for file in (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "vcf" {
                try? files.removeItem(at: file)
            }
            try? files.removeItem(at: index)
            DomoLog("[Contacts] Sealed what lay open")
        }
    }

    #if DEBUG
    func waitForFiles() { queue.sync {} }

    func namesOnDisk(of deviceId: String) -> [String] {
        queue.sync { (saved(in: directory(for: deviceId))?.cards.values.compactMap { VCard.parse($0)?.name } ?? []).sorted() }
    }
    #endif
}
