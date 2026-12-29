//
//  PanelSearch.swift
//  Domo
//
//  The search in the menu bar panel: what was typed, what was found, which row
//  the keys and the pointer are at, and what's going on there.
//

import AppKit
import Foundation
import Observation

/// Something that was found.
enum SearchHit: Identifiable {
    case app(PhoneApp)
    case person(PhonePerson)
    case message(FoundMessage)
    case notification(PhoneNotification)

    var id: String {
        switch self {
        case .app(let app): "app/\(app.package)"
        case .person(let person): "person/\(person.id)"
        case .message(let message): "message/\(message.id)"
        case .notification(let notification): "notification/\(notification.deviceId)/\(notification.id)"
        }
    }
}

struct HitGroup: Identifiable {
    enum Kind: String { case apps, people, messages, notifications }

    let kind: Kind
    let hits: [SearchHit]

    var id: Kind { kind }
}

/// Where to look: at what KDE Connect brought from every phone that's connected,
/// and on one of them itself, if adb reaches it.
struct SearchScope {
    /// The chosen one first.
    let devices: [DeviceViewModel]
    let link: PhoneLink?

    init(device: DeviceViewModel?, others: [DeviceViewModel] = [], link: PhoneLink?) {
        devices = (device.map { [$0] } ?? []) + others
        self.link = link
    }

    var device: DeviceViewModel? { devices.first }
    func phone(_ id: String?) -> DeviceViewModel? { devices.first { $0.id == id } }

    var catalog: AppCatalog? { link.map { MirrorCenter.shared.catalog(for: $0) } }
    var directory: PhoneDirectory? { link.map { MirrorCenter.shared.directory(for: $0) } }
    /// Of the phone that adb reaches.
    var name: String { phone(link?.known.deviceId)?.name ?? link?.name ?? device?.name ?? "the phone" }

    /// How far away the phone's own contacts and messages are.
    nonisolated enum Nearness { case connected, connecting, away }

    var nearness: Nearness {
        guard let link else { return .away }
        return link.isOnline ? .connected : link.isWithinReach ? .connecting : .away
    }

    // MARK: - Ways to reach somebody

    struct Chat: Identifiable {
        let app: PhoneApp
        let entry: ChatEntry

        var id: String { app.package }
    }

    enum TextWay {
        /// Written in the panel, for KDE Connect to send from this phone.
        case here(DeviceViewModel)
        /// In a window of the phone's own app.
        case window(PhoneApp)
    }

    enum Approach {
        case text, chat(Chat), call, none
    }

    /// The chosen phone calls, and not just any that adb reaches.
    var callLink: PhoneLink? { device == nil || link?.known.deviceId == device?.id ? link : nil }
    var canCall: Bool { callLink?.isWithinReach == true || device?.isConnected == true }

    /// The phones that send text messages for this Mac.
    var texters: [DeviceViewModel] { devices.filter { $0.isConnected && $0.canText } }

    private var textWindow: TextWay? {
        guard let link, link.isWithinReach, let package = directory?.textApp, let app = catalog?.app(package) else { return nil }
        return .window(app)
    }

    /// How somebody gets a text message: from the phone that they were written
    /// with last. For others it's the chosen one, unless only another one is
    /// ever used for that.
    func textWay(to numbers: [String]) -> TextWay? {
        let phones = texters
        let used = phones.compactMap { phone in lastDate(of: numbers, on: phone).map { (phone: phone, date: $0) } }
        if let phone = used.max(by: { $0.date < $1.date })?.phone { return .here(phone) }
        guard let first = phones.first else { return textWindow }
        if first != device, let textWindow { return textWindow }
        return .here(phones.first { !$0.smsThreads.isEmpty } ?? first)
    }

    /// An answer goes out from the phone that has the message.
    func textWay(for message: FoundMessage) -> TextWay? {
        if let phone = texters.first(where: { $0.id == message.phone }) { return .here(phone) }
        return message.phone == link?.known.deviceId ? textWindow : nil
    }

    private func lastDate(of numbers: [String], on phone: DeviceViewModel) -> Date? {
        numbers.compactMap { phone.thread(with: $0)?.lastDate }.max()
    }

    /// The chat apps that know somebody.
    func chats(with person: PhonePerson) -> [Chat] {
        guard let link, link.isWithinReach, let directory, let catalog else { return [] }
        var seen = Set<String>()
        return person.chats.compactMap { entry in
            guard let app = directory.app(for: entry, in: catalog), seen.insert(app.package).inserted else { return nil }
            return Chat(app: app, entry: entry)
        }
    }

    /// Of several numbers, the one that was written with last.
    func usualNumber(of person: PhonePerson) -> String? {
        guard person.numbers.count > 1 else { return person.numbers.first }
        let used = person.numbers.compactMap { number in devices.compactMap { lastDate(of: [number], on: $0) }.max().map { (number: number, date: $0) } }
        return used.max { $0.date < $1.date }?.number ?? person.numbers.first
    }

    /// What a click on somebody does. Whoever was texted before will be again,
    /// and everyone else in a chat app if there is one.
    func approach(to person: PhonePerson) -> Approach {
        let isTexted = devices.contains { lastDate(of: person.numbers, on: $0) != nil }
        let chat = chats(with: person).first
        if !person.numbers.isEmpty, isTexted || chat == nil, textWay(to: person.numbers) != nil { return .text }
        if let chat { return .chat(chat) }
        return canCall && !person.numbers.isEmpty ? .call : .none
    }
}

@Observable
final class PanelSearch {
    var text: String {
        didSet { if text != oldValue { textChanged() } }
    }
    private(set) var words: SearchWords
    /// Text messages, from here and from the phone.
    private(set) var messages: [FoundMessage] = []
    /// The phone looks through its messages.
    private(set) var isAsking = false

    /// The row that was chosen with the keys or the pointer. None is the first.
    private(set) var lit: String?
    /// Goes up when the row may be out of sight.
    private(set) var steps = 0
    /// The row whose call button was clicked once.
    private(set) var armed: String?
    /// The row that a message is being written in.
    private(set) var writing: String?
    /// The phone it goes out from, unless another one is chosen there.
    private(set) var writer: DeviceViewModel?
    /// What just happened in a row.
    private(set) var news: News?

    struct News {
        let hit: String
        let text: String
    }

    @ObservationIgnored private var rest = CGPoint.zero
    @ObservationIgnored private var disarming: Task<Void, Never>?
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    @ObservationIgnored private var known: (cards: [ContactBook], directory: PhoneDirectory?, version: Int, book: PhoneBook)?

    init(_ text: String = "") {
        self.text = text
        words = SearchWords(text)
    }

    private func textChanged() {
        words = SearchWords(text)
        lit = nil
        armed = nil
        writing = nil
        news = nil
        rest = NSEvent.mouseLocation
    }

    /// Escape: ends the message, and then the search.
    func stepBack() { if writing != nil { writing = nil } else { text = "" } }

    // MARK: - What's found

    func groups(in scope: SearchScope) -> [HitGroup] {
        guard !words.isEmpty else { return [] }
        let apps = (scope.catalog?.matching(words.text) ?? []).prefix(5)
        let people = findPeople(in: scope)
        let fitting = messages.filter { words.areIn($0.body, $0.addresses.joined(separator: " ")) }
        let texts = FoundMessage.thinned(FoundMessage.merged(latestMessages(with: people, in: scope), fitting), for: words).prefix(6)
        let notifications = scope.devices.flatMap(\.notifications).filter { words.areIn($0.title, $0.text, $0.appName) }.sorted { $0.date > $1.date }.prefix(4)
        var groups = [
            HitGroup(kind: .apps, hits: apps.map { .app($0) }),
            HitGroup(kind: .people, hits: people.map { .person($0) }),
            HitGroup(kind: .messages, hits: texts.map { .message($0) }),
            HitGroup(kind: .notifications, hits: notifications.map { .notification($0) }),
        ]
        // "al" is rather Alex than the calendar.
        if let person = people.first, words.start(person.name), !apps.contains(where: { words.start($0.name) }) { groups.swapAt(0, 1) }
        return groups.filter { !$0.hits.isEmpty }
    }

    private func findPeople(in scope: SearchScope) -> [PhonePerson] {
        let book = self.book(of: scope)
        var last: [String: Date] = [:]
        for thread in scope.devices.flatMap(\.smsThreads) where thread.addresses.count == 1 {
            if let person = book.person(for: thread.addresses[0]) { last[person.id] = max(last[person.id] ?? .distantPast, thread.lastDate) }
        }
        var people = book.matching(words, lastMessages: last)
        // Or a number that nobody has.
        if let digits = words.digits, people.isEmpty || digits.count >= 7, book.person(for: words.text) == nil, PhoneNumber.dialable(words.text) != nil,
           scope.canCall || scope.textWay(to: [words.text]) != nil {
            people.append(PhonePerson(id: Self.typedNumber, name: words.text, numbers: [words.text]))
        }
        return people
    }

    static let typedNumber = "typed number"

    /// Whoever looks for somebody may want to read on where they left off.
    private func latestMessages(with people: [PhonePerson], in scope: SearchScope) -> [FoundMessage] {
        people.prefix(2).compactMap { person in
            let latest = scope.devices.flatMap { phone in
                person.numbers.compactMap { phone.thread(with: $0) }.compactMap { FoundMessage.latest(in: $0, on: phone.id) }
            }
            return latest.max { $0.date < $1.date }
        }
    }

    /// Put together only when somebody has changed.
    private func book(of scope: SearchScope) -> PhoneBook {
        // What adb tells belongs to the contacts of the same phone.
        let first = scope.phone(scope.link?.known.deviceId) ?? scope.device
        let cards = [first?.contacts ?? ContactBook()] + scope.devices.filter { $0 != first }.map(\.contacts)
        let directory = scope.directory, version = directory?.version ?? 0
        if let known, known.directory === directory, known.version == version, known.cards == cards { return known.book }
        let book = PhoneBook(cards: cards[0], entries: directory?.entries ?? [:], others: Array(cards.dropFirst()))
        known = (cards, directory, version, book)
        return book
    }

    /// Who a message is from or to. Nil for several, and for strangers.
    func person(of message: FoundMessage, in scope: SearchScope) -> PhonePerson? {
        message.addresses.count == 1 ? book(of: scope).person(for: message.addresses[0]) : nil
    }

    func name(of message: FoundMessage, in scope: SearchScope) -> String {
        let book = self.book(of: scope)
        let names = message.addresses.map { book.person(for: $0)?.name ?? $0 }
        return names.isEmpty ? "Unknown" : names.joined(separator: ", ")
    }

    /// What decides about the messages that are found.
    nonisolated struct Question: Equatable {
        let words: SearchWords
        let nearness: SearchScope.Nearness
        let phones: [String]
    }

    func question(in scope: SearchScope) -> Question { Question(words: words, nearness: scope.nearness, phones: scope.devices.map(\.id)) }

    /// Looks through the messages that are here, and then through the phone's.
    /// It starts over when somebody types on, or the phone is connected.
    func lookThroughMessages(in scope: SearchScope) async {
        let words = self.words
        isAsking = false
        // Its contacts are there for the first letter already.
        if !words.isEmpty { scope.directory?.refresh() }
        guard words.text.count >= 2 else { return messages = [] }
        let threads = scope.devices.map { (phone: $0.id, all: $0.smsThreads) }
        let here = (try? await Background.run {
            threads.reduce(into: [FoundMessage]()) { found, phone in found = FoundMessage.merged(found, FoundMessage.search(phone.all, for: words, on: phone.phone)) }
        }) ?? []
        guard !Task.isCancelled else { return }
        // Those that the phone told of a moment ago may still fit.
        messages = FoundMessage.merged(here, messages.filter { words.areIn($0.body, $0.addresses.joined(separator: " ")) })
        isAsking = scope.nearness != .away
        guard scope.nearness == .connected, let directory = scope.directory else { return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let there = await directory.messages(with: words)
        guard !Task.isCancelled else { return }
        isAsking = false
        messages = FoundMessage.merged(here, there)
    }

    // MARK: - The chosen row

    func isLit(_ hit: SearchHit, first: SearchHit?) -> Bool { (lit ?? first?.id) == hit.id }

    /// Which of these it is, for the keys.
    func chosen(from hits: [SearchHit]) -> SearchHit? { hits.first { $0.id == lit } ?? hits.first }

    func step(_ count: Int, through hits: [SearchHit]) {
        guard !hits.isEmpty else { return }
        let now = hits.firstIndex { $0.id == lit } ?? 0
        light(hits[min(max(now + count, 0), hits.count - 1)].id)
        steps += 1
        rest = NSEvent.mouseLocation
    }

    /// Rows that move under a pointer at rest don't mean that somebody points
    /// at them.
    func pointerMoved(to hit: String) {
        guard writing == nil, lit != hit, NSEvent.mouseLocation != rest else { return }
        light(hit)
    }

    func light(_ hit: String) {
        if lit != hit { armed = nil }
        lit = hit
    }

    // MARK: - Calls and messages

    /// The first time only asks back: a slip of the hand should ring nobody.
    func call(_ number: String, for hit: String, in scope: SearchScope, isSure: Bool = false) {
        guard isSure || armed == hit else {
            light(hit)
            armed = hit
            disarming?.cancel()
            disarming = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { armed = nil }
            }
            return
        }
        armed = nil
        tell("Calling…", in: hit)
        Task {
            let outcome = await CallControl.call(number, from: scope.device, over: scope.callLink)
            tell(outcome.text, in: hit)
            // The rest is up to the card that shows the call. What went wrong
            // stays to be read.
            if outcome == .calling { MenuPanel.close() }
        }
    }

    func write(in hit: String, from phone: DeviceViewModel) {
        light(hit)
        armed = nil
        writing = hit
        writer = phone
        steps += 1
    }

    func stopWriting() { writing = nil }

    func tell(_ text: String, in hit: String) {
        news = News(hit: hit, text: text)
        forgetting?.cancel()
        forgetting = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { news = nil }
        }
    }

    #if DEBUG
    /// For screenshots.
    func showDemo(lit: String, isArmed: Bool = false, writer: DeviceViewModel? = nil) {
        self.lit = lit
        armed = isArmed ? lit : nil
        writing = writer == nil ? nil : lit
        self.writer = writer
    }
    #endif
}
