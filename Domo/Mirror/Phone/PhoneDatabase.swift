//
//  PhoneDatabase.swift
//  Domo
//
//  The phone's contacts and text messages, as Android's own `content` tool
//  tells of them. adb may use that, without root or an app on the phone.
//

import Foundation

nonisolated enum PhoneDatabase {
    // MARK: - Contacts

    /// What it has about somebody, besides a photo.
    nonisolated struct Entry: Equatable, Sendable {
        var name: String
        /// Their own numbers, before those that chat apps know.
        var numbers: [String] = []
        /// One of a kind.
        var chats: [ChatEntry] = []
    }

    private static let item = "vnd.android.cursor.item"
    private static let phone = "\(item)/phone_v2"
    private static let contactColumns = ["lookup", "display_name", "mimetype", "_id", "data1", "data3"]

    /// Everyone's numbers, and the entries of chat apps. Those also have some
    /// for calls, and there the phone's own are meant.
    static let contacts: String = {
        let wanted = "mimetype='\(phone)' OR (mimetype LIKE '\(item)/vnd.%' AND mimetype NOT LIKE '%call%' AND mimetype NOT LIKE '%video%')"
        return "content query --uri content://com.android.contacts/data --projection \(contactColumns.joined(separator: ":"))"
            + " --where \(ADBClient.quote(wanted)) --sort 'is_super_primary DESC, is_primary DESC, _id'"
    }()

    /// People by Android's name for them.
    static func entries(in text: String) -> [String: Entry] {
        var entries: [String: Entry] = [:], fromChats: [String: [String]] = [:]
        for row in rows(in: text, columns: contactColumns) {
            guard let id = row["lookup"], !id.isEmpty, let name = row["display_name"], !name.isEmpty, let type = row["mimetype"] else { continue }
            var entry = entries[id] ?? Entry(name: name)
            if type == phone {
                if let number = row["data1"] { entry.numbers.append(number) }
            } else if let place = row["_id"].flatMap({ Int64($0) }), isPlain(type) {
                if !entry.chats.contains(where: { $0.type == type }) { entry.chats.append(ChatEntry(type: type, row: place)) }
                if let known = number(inChat: row["data1"] ?? "", title: row["data3"] ?? "") { fromChats[id, default: []].append(known) }
            }
            entries[id] = entry
        }
        for (id, numbers) in fromChats { entries[id]?.numbers += numbers }
        return entries
    }

    /// Chat apps put the number into the title of their entry, as in "Message
    /// +1 415 555 0134", or make an address of it. What looks like a number
    /// otherwise may be anything.
    static func number(inChat address: String, title: String) -> String? {
        if let match = title.firstMatch(of: #/\+[0-9][0-9 ().\-]{5,}[0-9]/#) { return String(match.0) }
        if let match = address.wholeMatch(of: #/([0-9]{7,15})@s\.whatsapp\.net/#) { return "+\(match.1)" }
        return address.wholeMatch(of: #/\+[0-9]{7,15}/#) == nil ? nil : address
    }

    /// It goes into a command.
    private static func isPlain(_ type: String) -> Bool { type.wholeMatch(of: #/[A-Za-z0-9._+\-]+/[A-Za-z0-9._+\-]+/#) != nil }

    // MARK: - The apps for chats

    private static let nobody = "\(item)/vnd.domo.nobody"

    /// Which apps show these kinds of entries, and which one is for texts. Some
    /// apps claim to show anything. They answer to a kind that doesn't exist.
    static func handlers(of types: [String]) -> String {
        let kinds = ([nobody] + types).map(ADBClient.quote).joined(separator: " ")
        return "for t in \(kinds); do echo \"@ $t\"; cmd package query-activities --brief --components -a android.intent.action.VIEW -t \"$t\"; done;"
            + " echo '@ sms'; cmd role get-role-holders android.app.role.SMS; true"
    }

    /// The packages for each kind, and the one for texts.
    static func handlers(in text: String) -> (chats: [String: [String]], texts: String?) {
        var packages: [String: [String]] = [:], kind = ""
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("@ ") {
                kind = String(line.dropFirst(2))
            } else if let package = line.split(separator: "/").first.map(String.init), package.contains("."), !package.contains(" ") {
                packages[kind, default: []].append(package)
            }
        }
        let texts = packages.removeValue(forKey: "sms")?.first
        let anything = Set(packages.removeValue(forKey: nobody) ?? [])
        return (packages.compactMapValues { all in
            let real = all.filter { !anything.contains($0) }
            return real.isEmpty ? nil : real
        }, texts)
    }

    // MARK: - Messages

    private static let messageColumns = ["thread_id", "address", "date", "type", "body"]

    /// The newest texts with all of the words, in them or in the sender's name.
    static func messages(with search: SearchWords, limit: Int = 20) -> String {
        let words = search.text.split(whereSeparator: \.isWhitespace).map { word -> String in
            var pattern = String(word)
            for sign in ["\\", "%", "_"] { pattern = pattern.replacingOccurrences(of: sign, with: "\\" + sign) }
            pattern = "'%" + pattern.replacingOccurrences(of: "'", with: "''") + "%' ESCAPE '\\'"
            return "(body LIKE \(pattern) OR address LIKE \(pattern))"
        }
        // Received and sent ones, no drafts.
        let wanted = (["type IN (1,2)"] + words).joined(separator: " AND ")
        return "content query --uri content://sms --projection \(messageColumns.joined(separator: ":"))"
            + " --where \(ADBClient.quote(wanted)) --sort 'date DESC LIMIT \(limit)'"
    }

    static func messages(in text: String) -> [FoundMessage] {
        rows(in: text, columns: messageColumns).compactMap { row in
            guard let thread = row["thread_id"].flatMap({ Int64($0) }), let date = row["date"].flatMap({ Double($0) }), let body = row["body"], !body.isEmpty else { return nil }
            return FoundMessage(threadId: thread, addresses: row["address"].map { [$0] } ?? [], date: Date(timeIntervalSince1970: date / 1000),
                                isOutgoing: row["type"] == "2", body: body)
        }
    }

    // MARK: - Rows

    /// The tool's answers:
    ///
    ///     Row: 0 address=+14155550134, date=1766580000000, body=See you at 5,
    ///     the usual place
    ///     Row: 1 address=…
    ///
    /// It marks the end of neither a value nor a row. So this goes by the
    /// numbers of the rows and the order of the columns.
    static func rows(in text: String, columns: [String]) -> [[String: String]] {
        guard let first = columns.first else { return [] }
        var records: [String] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let head = "Row: \(records.count) \(first)="
            if line.hasPrefix(head) {
                records.append(String(line.dropFirst(head.count)))
            } else if !records.isEmpty {
                records[records.count - 1] += "\n" + line
            }
        }
        // The last one ends with the text.
        if records.last?.hasSuffix("\n") == true { records[records.count - 1].removeLast() }
        return records.map { record in
            var values: [String: String] = [:]
            var rest = record[...]
            for (index, column) in columns.enumerated() {
                let next = index + 1 < columns.count ? rest.range(of: ", \(columns[index + 1])=") : nil
                let value = rest[..<(next?.lowerBound ?? rest.endIndex)]
                if value != "NULL" { values[column] = String(value) }
                rest = next.map { rest[$0.upperBound...] } ?? ""
            }
            return values
        }
    }
}
