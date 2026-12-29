//
//  PhoneDirectory.swift
//  Domo
//
//  Who is in a phone's contacts and what was written to them, for searching.
//  It's read through adb, and kept no longer than Domo runs.
//

import Foundation
import Observation

@Observable
final class PhoneDirectory {
    /// People by Android's name for them.
    private(set) var entries: [String: PhoneDatabase.Entry] = [:]
    /// The packages of the apps that show each kind of chat entry.
    private(set) var handlers: [String: [String]] = [:]
    /// The phone's app for text messages.
    private(set) var textApp: String?
    /// Goes up when people change.
    private(set) var version = 0

    @ObservationIgnored private let link: PhoneLink
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var refreshed: Date?

    init(link: PhoneLink) { self.link = link }

    /// Reads the contacts, if that was a while ago. It takes the phone about a
    /// second.
    func refresh() {
        guard loading == nil, link.isOnline else { return }
        if let refreshed, Date().timeIntervalSince(refreshed) < 300 { return }
        loading = Task {
            defer { loading = nil }
            do {
                let text = try await link.run(PhoneDatabase.contacts).text
                let new = try await Background.run { PhoneDatabase.entries(in: text) }
                let kinds = Set(new.values.flatMap { $0.chats.map(\.type) }).sorted()
                let answer = PhoneDatabase.handlers(in: try await link.run(PhoneDatabase.handlers(of: kinds)).text)
                refreshed = Date()
                if handlers != answer.chats { handlers = answer.chats }
                if textApp != answer.texts { textApp = answer.texts }
                if entries != new {
                    entries = new
                    version += 1
                }
            } catch {
                DomoLog("[Mirror] \(link.name) didn't tell its contacts")
            }
        }
    }

    /// Everything the phone keeps, and not only what KDE Connect has brought.
    func messages(with words: SearchWords) async -> [FoundMessage] {
        guard link.isOnline, let text = try? await link.run(PhoneDatabase.messages(with: words)).text else { return [] }
        return PhoneDatabase.messages(in: text).map { message in
            var message = message
            message.phone = link.known.deviceId
            return message
        }
    }

    /// The app that shows a chat entry, of those that can have a window. A
    /// chat app and one made from it may both do, and then the entry is likely
    /// from the one it's named after.
    func app(for entry: ChatEntry, in catalog: AppCatalog) -> PhoneApp? {
        let apps = (handlers[entry.type] ?? []).compactMap { catalog.app($0) }
        return apps.first { entry.type.contains($0.package) } ?? apps.first
    }

    #if DEBUG
    func showDemo(_ people: [String: PhoneDatabase.Entry], handlers: [String: [String]], textApp: String?) {
        entries = people
        self.handlers = handlers
        self.textApp = textApp
        refreshed = .distantFuture
        version += 1
    }
    #endif
}
