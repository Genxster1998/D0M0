//
//  PhoneSearch.swift
//  Domo
//
//  Finds people and text messages for the search field in the menu bar panel.
//

import Foundation

/// What somebody typed, ready to be compared with names and texts.
nonisolated struct SearchWords: Equatable, Sendable {
    /// Without spaces around it, or the invisible characters that come along
    /// with copied phone numbers.
    let text: String
    let words: [String]
    /// The digits, when it can only be a part of a phone number.
    let digits: String?

    init(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let digits = PhoneNumber.digits(in: text)
        self.text = text
        words = text.split(whereSeparator: \.isWhitespace).map { Self.folded(String($0)) }
        self.digits = digits.count >= 3 && text.allSatisfy { $0.isWholeNumber || "+-(). \u{A0}".contains($0) } ? digits : nil
    }

    var isEmpty: Bool { words.isEmpty }

    /// Neither case nor accents matter.
    private static let loosely: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
    static func folded(_ text: String) -> String { text.folding(options: loosely, locale: nil) }

    /// Whether each word is in one of the texts.
    func areIn(_ texts: String...) -> Bool {
        !isEmpty && words.allSatisfy { word in texts.contains { $0.range(of: word, options: Self.loosely) != nil } }
    }

    /// Whether a name, or one of the words in it, starts like that.
    func start(_ name: String) -> Bool {
        guard let first = words.first else { return false }
        return Self.parts(of: name).contains { $0.hasPrefix(first) }
    }

    fileprivate static func parts(of name: String) -> [String] {
        folded(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Where the words are.
    func ranges(in text: String) -> [Range<String.Index>] {
        words.flatMap { word in
            var found: [Range<String.Index>] = []
            var rest = text.startIndex..<text.endIndex
            while let range = text.range(of: word, options: Self.loosely, range: rest), !range.isEmpty {
                found.append(range)
                rest = range.upperBound..<text.endIndex
            }
            return found
        }
    }

    /// A text on one line, starting shortly before the first word that was
    /// found, as there's only room for a few.
    func excerpt(of text: String, lead: Int = 12) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let first = ranges(in: line).map(\.lowerBound).min(), line.distance(from: line.startIndex, to: first) > lead + 6 else { return line }
        let start = line.index(first, offsetBy: -lead)
        let word = line[start..<first].firstIndex(of: " ").map { line.index(after: $0) } ?? start
        return "…" + line[word...]
    }

    /// The text with the words standing out.
    func highlighted(in text: String) -> AttributedString {
        var result = AttributedString(text)
        for range in ranges(in: text) {
            if let part = Range(range, in: result) { result[part].inlinePresentationIntent = .stronglyEmphasized }
        }
        return result
    }
}

nonisolated enum PhoneNumber {
    static func digits(in text: String) -> String {
        text.compactMap(\.wholeNumberValue).filter { (0...9).contains($0) }.map(String.init).joined()
    }

    /// What a dialer takes: digits, a plus at the start, and the signs that
    /// some numbers have. Nil for senders with a name, such as "AX-HDFCBK".
    static func dialable(_ number: String) -> String? {
        guard ContactBook.key(for: number) != nil else { return nil }
        var result = ""
        for character in number {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                result += String(digit)
            } else if "*#,;".contains(character) || character == "+" && result.isEmpty {
                result.append(character)
            }
        }
        return result
    }
}

// MARK: - People

/// An entry about somebody that a chat app keeps in the phone's contacts. The
/// app shows the chat when it's asked to show the entry.
nonisolated struct ChatEntry: Hashable, Sendable {
    /// Android's name for this kind of entry.
    let type: String
    /// Its number in the phone's database.
    let row: Int64
}

/// Somebody in the phone's contacts.
nonisolated struct PhonePerson: Identifiable, Equatable, Sendable {
    /// Android's own, which both KDE Connect and adb go by.
    let id: String
    let name: String
    /// Each once, however it's written.
    let numbers: [String]
    let photo: Data?
    let chats: [ChatEntry]
    private let parts: [String]
    fileprivate let fullName: String
    fileprivate let keys: [String]
    private let digits: [String]

    init(id: String, name: String, numbers: [String] = [], photo: Data? = nil, chats: [ChatEntry] = []) {
        var keys: [String] = [], unique: [String] = []
        for number in numbers {
            guard let key = ContactBook.key(for: number), !keys.contains(key) else { continue }
            keys.append(key)
            unique.append(number)
        }
        self.id = id
        self.name = name
        self.numbers = unique
        self.photo = photo
        self.chats = chats
        self.keys = keys
        parts = SearchWords.parts(of: name)
        fullName = SearchWords.folded(name)
        digits = unique.map(PhoneNumber.digits)
    }

    /// Whether there's anything to do with them. Many a contact is just a mail
    /// address.
    var isReachable: Bool { !name.isEmpty && !(numbers.isEmpty && chats.isEmpty) }

    /// How well it fits, the best being 0. Nil if it doesn't.
    fileprivate func rank(for search: SearchWords) -> Int? {
        if search.words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) {
            return parts.first?.hasPrefix(search.words[0]) == true ? 0 : 1
        }
        if let wanted = search.digits {
            // At home, a zero stands for the country.
            let local = String(wanted.drop { $0 == "0" })
            if digits.contains(where: { $0.contains(wanted) || local.count >= 3 && $0.contains(local) }) { return 2 }
        }
        return search.words.allSatisfy { fullName.contains($0) } ? 3 : nil
    }
}

/// Everyone in the phone's contacts. KDE Connect brings names and photos, and
/// adb the numbers, also those that only a chat app knows. With several phones,
/// those of the others come on top.
nonisolated struct PhoneBook: Sendable {
    let people: [PhonePerson]
    private let byNumber: [String: Int]

    init(cards: ContactBook = ContactBook(), entries: [String: PhoneDatabase.Entry] = [:], others: [ContactBook] = []) {
        var people: [String: PhonePerson] = [:]
        for id in Set(cards.contacts.keys).union(entries.keys) {
            let card = cards.contacts[id], entry = entries[id]
            people[id] = PhonePerson(id: id, name: card?.name ?? entry?.name ?? "", numbers: (entry?.numbers ?? []) + (card?.numbers ?? []),
                                     photo: card?.photo, chats: entry?.chats ?? [])
        }
        let own = Set(people.keys)
        for book in others where !book.isEmpty { Self.add(book, to: &people) }

        let sorted = people.values.sorted { ($0.fullName, $0.id) < ($1.fullName, $1.id) }
        self.people = sorted
        // Of two with the same number, the chosen phone knows better who it is.
        byNumber = Dictionary(sorted.enumerated().flatMap { index, person in person.keys.map { ($0, index) } }, uniquingKeysWith: { first, second in
            own.contains(sorted[first].id) || !own.contains(sorted[second].id) ? first : second
        })
    }

    /// People are often on every phone that somebody has, though not always
    /// with the same numbers, or by the same name.
    private static func add(_ book: ContactBook, to people: inout [String: PhonePerson]) {
        let numbers = Set(people.values.flatMap(\.keys))
        let names = Dictionary(people.values.map { ($0.fullName, $0.id) }, uniquingKeysWith: { first, _ in first })
        for (id, card) in book.contacts {
            let person = PhonePerson(id: id, name: card.name, numbers: card.numbers, photo: card.photo)
            let namesake = names[person.fullName].flatMap { people[$0] }
            let isNamesake = namesake.map { known in person.keys.isEmpty || person.keys.contains(where: known.keys.contains) } ?? false
            if let known = people[id] ?? (isNamesake ? namesake : nil) {
                people[known.id] = PhonePerson(id: known.id, name: known.name, numbers: known.numbers + person.numbers, photo: known.photo ?? person.photo, chats: known.chats)
            } else if person.keys.isEmpty || !person.keys.allSatisfy(numbers.contains) {
                people[id] = person
            }
        }
    }

    var reachable: [PhonePerson] { people.filter(\.isReachable) }

    /// People whose names start the same.
    nonisolated struct Letter: Identifiable, Equatable, Sendable {
        let id: String
        var people: [PhonePerson]
    }

    /// In the order they come, with names that start with no letter at the end.
    static func letters(of people: [PhonePerson]) -> [Letter] {
        var letters: [Letter] = [], others = Letter(id: "#", people: [])
        for person in people {
            guard let first = person.fullName.first, first.isLetter else {
                others.people.append(person)
                continue
            }
            let letter = first.uppercased()
            if letters.last?.id == letter { letters[letters.count - 1].people.append(person) } else { letters.append(Letter(id: letter, people: [person])) }
        }
        return others.people.isEmpty ? letters : letters + [others]
    }

    func person(for number: String) -> PhonePerson? {
        ContactBook.key(for: number).flatMap { byNumber[$0] }.map { people[$0] }
    }

    /// Who somebody means: names that start with it come first, and among
    /// those whom they wrote with last.
    func matching(_ search: SearchWords, lastMessages: [String: Date] = [:], limit: Int = 5) -> [PhonePerson] {
        guard !search.isEmpty else { return [] }
        let found = people.compactMap { person in
            person.rank(for: search).map { (person: person, rank: $0, date: lastMessages[person.id] ?? .distantPast) }
        }
        return found.sorted { ($0.rank, $1.date) < ($1.rank, $0.date) }.prefix(limit).map { $0.person }
    }
}

// MARK: - Messages

/// A text message with what was searched for.
nonisolated struct FoundMessage: Identifiable, Equatable, Sendable {
    let threadId: Int64
    /// Who it's from or to.
    let addresses: [String]
    let date: Date
    let isOutgoing: Bool
    let body: String
    /// The phone that has it, by KDE Connect's name for it. Nil for one that
    /// KDE Connect doesn't know.
    var phone: String?

    /// Several may come at the same time.
    var id: String { "\(threadId)/\(Int64((date.timeIntervalSince1970 * 1000).rounded()))/\(isOutgoing)/\(body)" }

    /// What a conversation ends with.
    static func latest(in thread: SMSConversation, on phone: String? = nil) -> FoundMessage? {
        thread.messages.filter { !$0.body.isEmpty }.max { $0.date < $1.date }.map {
            FoundMessage(threadId: thread.threadId, addresses: thread.addresses, date: $0.date, isOutgoing: $0.isOutgoing, body: $0.body, phone: phone)
        }
    }

    /// Phones round the times of messages, and one that was just sent from
    /// here has the Mac's until the phone tells of it. Each phone counts its
    /// conversations for itself, and one may have the messages of another that
    /// it replaced.
    func isSame(as other: FoundMessage) -> Bool {
        isOutgoing == other.isOutgoing && abs(date.timeIntervalSince(other.date)) < 2 && body == other.body
            && (phone == other.phone ? threadId == other.threadId : people == other.people)
    }

    /// Who it's with, however their numbers are written.
    private var people: Set<String> { Set(addresses.map { ContactBook.key(for: $0) ?? $0 }) }

    func isSame(as message: SMSMessage) -> Bool {
        threadId == message.threadId && isOutgoing == message.isOutgoing && abs(date.timeIntervalSince(message.date)) < 2 && body == message.body
    }

    /// The newest first. Senders without a contact, such as banks, are found by
    /// what they call themselves.
    static func search(_ threads: [SMSConversation], for words: SearchWords, on phone: String? = nil, limit: Int = 20) -> [FoundMessage] {
        var found: [FoundMessage] = []
        for thread in threads {
            let people = thread.addresses.joined(separator: " ")
            for message in thread.messages where !message.body.isEmpty && words.areIn(message.body, people) {
                found.append(FoundMessage(threadId: thread.threadId, addresses: thread.addresses, date: message.date, isOutgoing: message.isOutgoing, body: message.body, phone: phone))
            }
        }
        return Array(found.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// Of the messages that only their sender was found by, the newest of each
    /// conversation will do.
    static func thinned(_ messages: [FoundMessage], for words: SearchWords) -> [FoundMessage] {
        var seen = Set<String>()
        return messages.filter { words.areIn($0.body) || seen.insert("\($0.phone ?? "")/\($0.threadId)").inserted }
    }

    /// Both as one list with each message once.
    static func merged(_ here: [FoundMessage], _ there: [FoundMessage], limit: Int = 20) -> [FoundMessage] {
        let more = there.filter { message in !here.contains { $0.isSame(as: message) } }
        return Array((here + more).sorted { $0.date > $1.date }.prefix(limit))
    }
}
