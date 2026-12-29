//
//  SearchTests.swift
//  DomoTests
//
//  Finding people and text messages from the menu bar panel, and what can be
//  done with them there. Everyone in here is made up.
//

import AppKit
import Foundation
import SQLite3
import Testing
@testable import Domo

struct SearchWordsTests {
    @Test func whatWasTyped() {
        #expect(SearchWords("  Maya  Fér ").words == ["maya", "fer"])
        #expect(SearchWords(" ").isEmpty)
        // Copied from Contacts, with marks around it that nobody sees.
        let copied = SearchWords("\u{202A}+1 (415) 555-0134\u{202C}")
        #expect(copied.text == "+1 (415) 555-0134" && copied.digits == "14155550134")
        #expect(SearchWords("pier 9").digits == nil && SearchWords("41").digits == nil)
    }

    @Test func eachWordHasToBeThere() {
        let words = SearchWords("pier cafe")
        #expect(words.areIn("Meet me at the Café", "on Pier 9"))
        #expect(!words.areIn("Meet me at the café"))
        #expect(!SearchWords("").areIn("anything"))
        #expect(SearchWords("fer").start("Maya Fernandes") && !SearchWords("ern").start("Maya Fernandes"))
    }

    @Test func excerptsStartShortlyBeforeTheMatch() {
        let words = SearchWords("pier")
        #expect(words.excerpt(of: "The pier at 9") == "The pier at 9")
        #expect(words.excerpt(of: "The boat leaves\nfrom   the old pier, not from the new one") == "…the old pier, not from the new one")
        #expect(words.excerpt(of: "No such word") == "No such word")
        let text = words.highlighted(in: "Pier 9 and pier 6")
        let found = text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
        #expect(found == ["Pier", "pier"])
    }

    @Test func numbersToDial() {
        #expect(PhoneNumber.dialable("+1 (415) 555-0134") == "+14155550134")
        #expect(PhoneNumber.dialable("*121#") == "*121#")
        #expect(PhoneNumber.dialable("०९८७६५४३२१०") == "09876543210")
        #expect(PhoneNumber.dialable("AX-HDFCBK") == nil && PhoneNumber.dialable("") == nil)
    }

    @MainActor
    @Test func shortDates() {
        let now = Date()
        #expect(PanelTime.short(now.addingTimeInterval(-3 * 86400), now: now) == "3d")
        #expect(PanelTime.short(Date(timeIntervalSince1970: 1_700_000_000), now: now).contains("2023"))
        let parts = HoverLabelPanel.parts(of: "Go to its window (⏎)")
        #expect(parts.name == "Go to its window" && parts.keys == "⏎")
    }
}

struct PhoneBookTests {
    private let chat = ChatEntry(type: "vnd.android.cursor.item/vnd.com.example.chat.profile", row: 41)

    /// KDE Connect knows the photo, and adb the numbers.
    @Test func oneOfBoth() throws {
        let photo = Data([1, 2, 3])
        let cards = ContactBook(["1": Contact(name: "Maya Fernandes", numbers: ["(415) 555-0134"], photo: photo), "2": Contact(name: "Sam Chen", numbers: [], photo: nil)])
        let book = PhoneBook(cards: cards, entries: ["1": .init(name: "Maya F.", numbers: ["+1 415 555 0134", "+1 415 555 0179"], chats: [chat]),
                                                     "3": .init(name: "Alex Rivera", numbers: ["+1 415 555 0142"])])
        #expect(book.people.map(\.name) == ["Alex Rivera", "Maya Fernandes", "Sam Chen"])
        let maya = try #require(book.person(for: "4155550179"))
        #expect(maya.id == "1" && maya.photo == photo && maya.chats == [chat])
        #expect(maya.numbers == ["+1 415 555 0134", "+1 415 555 0179"])   // each once
        #expect(book.person(for: "+1 415 555 9999") == nil && book.person(for: "BANK") == nil)
    }

    @Test func byLetter() {
        let people = ["Zoe", "Álvaro", "amara", "7 Eleven", "Bo"].map { PhonePerson(id: $0, name: $0, numbers: ["+1 415 555 0101"]) }
        let book = PhoneBook(entries: Dictionary(uniqueKeysWithValues: people.map { ($0.id, .init(name: $0.name, numbers: $0.numbers)) } + [("mail", .init(name: "Mail Only"))]))
        let letters = PhoneBook.letters(of: book.reachable)
        #expect(letters.map(\.id) == ["A", "B", "Z", "#"])
        #expect(letters.map { $0.people.map(\.name) } == [["Álvaro", "amara"], ["Bo"], ["Zoe"], ["7 Eleven"]])
    }

    @Test func whoIsMeant() {
        func person(_ id: String, _ name: String, _ number: String) -> (String, PhoneDatabase.Entry) { (id, .init(name: name, numbers: [number])) }
        let book = PhoneBook(entries: Dictionary(uniqueKeysWithValues: [
            person("1", "Amara Okafor", "+1 646 555 0129"), person("2", "Lee Mann", "+1 415 555 0101"), person("3", "Maya Fernandes", "+1 415 555 0134"),
            person("4", "Marcus Lind", "+1 212 555 0188"),
        ]))
        func found(_ text: String, last: [String: Date] = [:]) -> [String] { book.matching(SearchWords(text), lastMessages: last).map(\.id) }
        // Names that start with it, then other words that do, then the rest.
        #expect(found("ma") == ["4", "3", "2", "1"])
        #expect(found("ma", last: ["3": Date()]) == ["3", "4", "2", "1"])
        #expect(found("fer may") == ["3"] && found("máyà") == ["3"])
        #expect(found("415 555") == ["2", "3"] && found("0415555013") == ["3"])
        #expect(found("zoe").isEmpty && found("").isEmpty)
    }
}

struct FoundMessageTests {
    private func thread(_ id: Int64, _ address: String, _ texts: [(String, Double, Int)]) -> SMSConversation {
        SMSConversation(threadId: id, addresses: [address], messages: texts.map {
            SMSMessage(body: $0.0, addresses: [address], date: Date(timeIntervalSince1970: $0.1), type: $0.2, threadId: id, read: true)
        })
    }

    @Test func looksThroughWhatIsHere() {
        let threads = [thread(1, "+1 415 555 0134", [("The map is here", 100, 1), ("Thanks for the map!", 200, 2), ("Bye", 300, 1)]),
                       thread(2, "AX-MAPLE", [("Your code is 123456", 150, 1)])]
        let found = FoundMessage.search(threads, for: SearchWords("map"))
        #expect(found.map(\.body) == ["Thanks for the map!", "Your code is 123456", "The map is here"])
        #expect(found.map(\.isOutgoing) == [true, false, false])
        #expect(FoundMessage.search(threads, for: SearchWords("map"), limit: 1).count == 1)
    }

    @Test func oneIsEnoughFromASenderWhoFits() {
        func message(_ body: String, _ date: Double, in thread: Int64) -> FoundMessage {
            FoundMessage(threadId: thread, addresses: ["AX-MAPLE"], date: Date(timeIntervalSince1970: date), isOutgoing: false, body: body)
        }
        let all = [message("Rent", 5, in: 1), message("A map", 4, in: 1), message("Code", 3, in: 1), message("Hello", 2, in: 2), message("Bye", 1, in: 2)]
        #expect(FoundMessage.thinned(all, for: SearchWords("map")).map(\.body) == ["Rent", "A map", "Hello"])
    }

    /// The phone has a message as well, a bit later than this Mac sent it.
    @Test func eachMessageOnce() {
        func message(_ body: String, _ date: Double) -> FoundMessage {
            FoundMessage(threadId: 1, addresses: [], date: Date(timeIntervalSince1970: date), isOutgoing: true, body: body)
        }
        let merged = FoundMessage.merged([message("map", 100)], [message("map", 101.2), message("map", 90), message("a map", 100)])
        #expect(merged.map(\.date.timeIntervalSince1970) == [100, 100, 90])
        #expect(Set(merged.map(\.id)).count == 3)
    }
}

struct PhoneDatabaseTests {
    private let chat = "vnd.android.cursor.item/vnd.com.example.chat.profile"

    /// Commas, line breaks and all, as Android's tool prints them.
    @Test func readsTexts() throws {
        let answer = """
            Row: 0 thread_id=12, address=+14155550134, date=1766580000000, type=1, body=See you at 5, body=wise
            and bring the map

            Row: 1 thread_id=7, address=AX-BANK, date=1766570000000, type=2, body=NULL
            Row: 2 thread_id=7, address=NULL, date=1766560000500, type=2, body=Row: 9 thread_id=1 isn't one

            """
        let messages = PhoneDatabase.messages(in: answer)
        #expect(messages.map(\.body) == ["See you at 5, body=wise\nand bring the map\n", "Row: 9 thread_id=1 isn't one"])
        #expect(messages.map(\.threadId) == [12, 7] && messages.map(\.isOutgoing) == [false, true])
        #expect(messages.map(\.addresses) == [["+14155550134"], []])
        #expect(messages[1].date == Date(timeIntervalSince1970: 1766560000.5))
        #expect(PhoneDatabase.messages(in: "No result found.\n").isEmpty)
    }

    @Test func readsPeople() throws {
        let answer = """
            Row: 0 lookup=0r1-ABC, display_name=Fernandes, Maya, mimetype=\(chat), _id=41, data1=5550001, data3=Message +1 415 555 0134
            Row: 1 lookup=0r1-ABC, display_name=Fernandes, Maya, mimetype=vnd.android.cursor.item/phone_v2, _id=42, data1=(415) 555-0179, data3=NULL
            Row: 2 lookup=0r1-ABC, display_name=Fernandes, Maya, mimetype=\(chat), _id=43, data1=5550001, data3=Message +1 415 555 0134
            Row: 3 lookup=2i9, display_name=Sam, mimetype=vnd.android.cursor.item/vnd.com.whatsapp.profile, _id=44, data1=14155550163@s.whatsapp.net, data3=Message Sam
            Row: 4 lookup=2i9, display_name=Sam, mimetype=vnd.android.cursor.item/vnd.x'; reboot, _id=45, data1=NULL, data3=NULL
            Row: 5 lookup=NULL, display_name=Nobody, mimetype=vnd.android.cursor.item/phone_v2, _id=46, data1=+1 415 555 0100, data3=NULL

            """
        let people = PhoneDatabase.entries(in: answer)
        #expect(people.count == 2)
        // Their own number comes before the one that an app knows.
        #expect(people["0r1-ABC"] == .init(name: "Fernandes, Maya", numbers: ["(415) 555-0179", "+1 415 555 0134", "+1 415 555 0134"], chats: [ChatEntry(type: chat, row: 41)]))
        #expect(people["2i9"]?.numbers == ["+14155550163"] && people["2i9"]?.chats.map(\.row) == [44])
    }

    @Test func numbersInChatEntries() {
        #expect(PhoneDatabase.number(inChat: "4711", title: "Message +1 (415) 555-0134") == "+1 (415) 555-0134")
        #expect(PhoneDatabase.number(inChat: "+14155550134", title: "Message") == "+14155550134")
        // An account's number isn't a phone's.
        #expect(PhoneDatabase.number(inChat: "4155550134", title: "Message Maya") == nil)
    }

    @Test func whichAppsShowThem() {
        let answer = PhoneDatabase.handlers(in: """
            @ vnd.android.cursor.item/vnd.domo.nobody
            com.example.interceptor/.Anything
            @ \(chat)
            com.example.interceptor/.Anything
            org.example.fork/com.example.chat.Launch
            com.example.chat/.Launch
            @ vnd.android.cursor.item/vnd.com.example.misc
            No activities found
            @ sms
            com.example.messages

            """)
        #expect(answer.chats == [chat: ["org.example.fork", "com.example.chat"]] && answer.texts == "com.example.messages")
        #expect(PhoneDatabase.handlers(in: "@ sms\nUnknown command: role\n").texts == nil)
    }

    /// What a tool on the phone gets, once the phone's shell has read the command.
    private func arguments(of command: String, to tool: String) throws -> [String] {
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "\(tool)() { for word in \"$@\"; do printf '%s\\n' \"$word\"; done; }\n\(command)"]
        shell.standardOutput = output
        try shell.run()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        shell.waitUntilExit()
        return said.split(separator: "\n").map(String.init)
    }

    private func value(after name: String, in arguments: [String]) throws -> String {
        let index = try #require(arguments.firstIndex(of: name))
        return arguments[index + 1]
    }

    /// Asked in a database like the phone's.
    @Test func findsTextsWithOddSigns() throws {
        var database: OpaquePointer?
        try #require(sqlite3_open(":memory:", &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        let texts = [("+14155550134", 1, "I'm 100% sure_thing"), ("+14155550134", 2, "1000 things, surely"), ("AX-HDFCBK", 1, "Rent is due"),
                     ("+14155550134", 3, "A draft, 100% sure"), ("+14155550163", 1, #"back\slash"#)]
        try #require(sqlite3_exec(database, "CREATE TABLE sms (thread_id, address, date INTEGER, type INTEGER, body TEXT)", nil, nil, nil) == SQLITE_OK)
        for (index, text) in texts.enumerated() {
            let body = text.2.replacingOccurrences(of: "'", with: "''")
            try #require(sqlite3_exec(database, "INSERT INTO sms VALUES (1, '\(text.0)', \(index), \(text.1), '\(body)')", nil, nil, nil) == SQLITE_OK)
        }
        func found(_ typed: String) throws -> [Int] {
            let words = try arguments(of: PhoneDatabase.messages(with: SearchWords(typed)), to: "content")
            let (uri, wanted, order) = (try value(after: "--uri", in: words), try value(after: "--where", in: words), try value(after: "--sort", in: words))
            #expect(uri == "content://sms")
            let query = "SELECT date FROM sms WHERE \(wanted) ORDER BY \(order)"
            var statement: OpaquePointer?
            try #require(sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK, "\(query)")
            defer { sqlite3_finalize(statement) }
            var rows: [Int] = []
            while sqlite3_step(statement) == SQLITE_ROW { rows.append(Int(sqlite3_column_int64(statement, 0))) }
            return rows
        }
        #expect(try found("SURE") == [1, 0])      // newest first, and no drafts
        #expect(try found("100%") == [0])
        #expect(try found("e_t") == [0])
        #expect(try found("i'm") == [0])
        #expect(try found(#"k\s"#) == [4])
        #expect(try found("surely 1000") == [1])
        #expect(try found("hdfc") == [2])
        #expect(try found("$(reboot) `id`").isEmpty)
    }

    @Test func asksForPeople() throws {
        let words = try arguments(of: PhoneDatabase.contacts, to: "content")
        let columns = try value(after: "--projection", in: words), wanted = try value(after: "--where", in: words)
        #expect(columns == "lookup:display_name:mimetype:_id:data1:data3")
        #expect(wanted.hasPrefix("mimetype='vnd.android.cursor.item/phone_v2' OR (mimetype LIKE"))
    }
}

struct CallingTests {
    /// Runs in this Mac's shell, with Android's `am` made up.
    private func ring(_ number: String, saying answer: String) throws -> (outcome: String, asked: [String]) {
        let command = try #require(CallControl.command(toCall: number))
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("domo-call-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: log) }
        let shell = Process(), output = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", """
            am() { echo "$*" >> "$LOG"; case "$3" in *CALL) echo "$ANSWER";; esac; }
            \(command)
            """]
        shell.environment = ["LOG": log.path, "ANSWER": answer, "PATH": "/usr/bin:/bin"]
        shell.standardOutput = output
        try shell.run()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        shell.waitUntilExit()
        let asked = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        return (said.trimmingCharacters(in: .whitespacesAndNewlines), asked)
    }

    @Test func thePhoneCalls() throws {
        let call = try ring("+1 (415) 555-0134", saying: "Starting: Intent { act=android.intent.action.CALL dat=tel:xxxxxxxxxxxx }")
        #expect(call.outcome == "calling" && call.asked == ["start -a android.intent.action.CALL -d tel:+14155550134"])
    }

    /// Some phones don't let adb do it.
    @Test func theDialerHelpsOut() throws {
        let call = try ring("*121#", saying: "java.lang.SecurityException: Permission Denial")
        #expect(call.outcome == "dialing")
        #expect(call.asked == ["start -a android.intent.action.CALL -d tel:*121%23", "start -a android.intent.action.DIAL -d tel:*121%23"])
        #expect(CallControl.command(toCall: "AX-HDFCBK") == nil)
    }
}

/// The panel's search with a pretend phone.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PanelSearchTests {
    private let usb = "A1B2C3D4E5F"
    private let chat = "vnd.android.cursor.item/vnd.com.example.chat.profile"

    private func makeDevice() -> DeviceViewModel {
        let device = DeviceViewModel(id: "search-test", name: "Phone")
        device.canText = true
        device.contacts = ContactBook([
            "1": Contact(name: "Alex Rivera", numbers: ["+1 415 555 0142"], photo: nil),
            "2": Contact(name: "Maya Fernandes", numbers: ["+1 415 555 0134", "+1 415 555 0179"], photo: nil),
        ])
        return device
    }

    private func text(_ body: String, from number: String, thread: Int64, date: Double = 100) -> SMSConversation {
        SMSConversation(threadId: thread, addresses: [number], messages: [
            SMSMessage(body: body, addresses: [number], date: Date(timeIntervalSince1970: date), type: 1, threadId: thread, read: true),
        ])
    }

    @Test func findsEverythingAtOnce() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.answers = [
            ("com.android.contacts/data", "Row: 0 lookup=2, display_name=Maya Fernandes, mimetype=\(chat), _id=41, data1=7, data3=Message +1 415 555 0101\n"),
            ("vnd.domo.nobody", "@ \(chat)\norg.example.fork/.Launch\n@ sms\ncom.example.messages\n"),
            ("content://sms", "Row: 0 thread_id=9, address=+14155550134, date=50000, type=2, body=An old calendar\n"),
        ]
        bench.phone.plugIn(usb, usb: true)
        let link = try await bench.link(), device = makeDevice()
        let fork = PhoneApp(package: "org.example.fork", activity: ".Launch", name: "Fork"), messages = PhoneApp(package: "com.example.messages", activity: ".Main", name: "Messages")
        let calendar = PhoneApp(package: "com.example.days", activity: ".Main", name: "Calendar")
        let catalog = MirrorCenter.shared.catalog(for: link)
        catalog.showDemo([calendar, fork, messages], icons: [:], recents: [])
        device.smsThreads = [text("Alarm at 6", from: "+14155550142", thread: 4)]
        let scope = SearchScope(device: device, link: link), search = PanelSearch("al")

        await search.lookThroughMessages(in: scope)
        try #require(await eventually { scope.directory?.textApp != nil })
        #expect(search.messages.map(\.body) == ["Alarm at 6", "An old calendar"])
        // Alex starts with it, and the calendar only has it in its name.
        let groups = search.groups(in: scope)
        #expect(groups.map(\.kind) == [.people, .apps, .messages])
        #expect(groups.flatMap(\.hits).map(\.id) == ["person/1", "app/com.example.days", "message/4/100000/false/Alarm at 6", "message/9/50000/true/An old calendar"])
        search.text = "cal"
        #expect(search.groups(in: scope).map(\.kind) == [.apps, .messages])

        // Alex was texted before. Maya has a chat, and three numbers by now.
        search.text = "may"
        guard case .person(let maya)? = search.groups(in: scope).first?.hits.first else {
            Issue.record("nobody was found")
            return
        }
        #expect(maya.numbers == ["+1 415 555 0101", "+1 415 555 0134", "+1 415 555 0179"])
        #expect(scope.chats(with: maya).map(\.app) == [fork])
        if case .chat(let chat) = scope.approach(to: maya) { #expect(chat.entry.row == 41) } else { Issue.record("it isn't the chat") }
        device.smsThreads.append(text("Hello", from: "4155550179", thread: 5, date: 200))
        #expect(scope.usualNumber(of: maya) == "+1 415 555 0179")
        if case .text = scope.approach(to: maya) {} else { Issue.record("it isn't a text") }
        // What they wrote last is there as well.
        #expect(search.groups(in: scope).flatMap(\.hits).map(\.id) == ["person/2", "message/5/200000/false/Hello"])

        // Without KDE Connect, the phone's own app is there for texts.
        if case .window(let app)? = SearchScope(device: nil, link: link).textWay(to: ["+1 415 555 0134"]) { #expect(app == messages) } else { Issue.record("there's no way to write") }
        // Of an app and one made from it, the entry is from the one it's named after.
        let entry = ChatEntry(type: chat, row: 41), original = PhoneApp(package: "com.example.chat", activity: ".Main", name: "Chat")
        #expect(scope.directory?.app(for: entry, in: catalog) == fork)
        catalog.showDemo([fork, original], icons: [:], recents: [])
        scope.directory?.showDemo([:], handlers: [chat: ["org.example.fork", "com.example.chat"]], textApp: nil)
        #expect(scope.directory?.app(for: entry, in: catalog) == original)
    }

    @Test func aNumberThatNobodyHas() {
        let device = makeDevice(), scope = SearchScope(device: device, link: nil)
        func found(_ text: String) -> [String] { PanelSearch(text).groups(in: scope).flatMap(\.hits).map(\.id) }
        #expect(found("+1 212 555 0188") == ["person/typed number"])
        #expect(found("415 555 0134") == ["person/2"])
        #expect(found("4155550") == ["person/1", "person/2", "person/typed number"])
        #expect(found("121") == ["person/typed number"])
        device.status = .offline
        #expect(found("121").isEmpty)
    }

    @Test func keysGoThroughTheRows() {
        let scope = SearchScope(device: makeDevice(), link: nil), search = PanelSearch("a")
        let hits = search.groups(in: scope).flatMap(\.hits)
        #expect(hits.map(\.id) == ["person/1", "person/2"])
        #expect(search.isLit(hits[0], first: hits.first) && search.chosen(from: hits)?.id == "person/1")
        search.step(1, through: hits)
        #expect(search.lit == "person/2" && search.steps == 1 && !search.isLit(hits[0], first: hits.first))
        search.step(1, through: hits)
        #expect(search.lit == "person/2")
        search.step(-1, through: hits)
        #expect(search.chosen(from: hits)?.id == "person/1")
        search.step(1, through: hits)
        search.write(in: "person/2", from: makeDevice())
        search.stepBack()
        #expect(search.writing == nil && search.text == "a")
        search.stepBack()
        #expect(search.text.isEmpty && search.lit == nil && search.groups(in: scope).isEmpty)
    }

    @Test func callsWhenAskedTwice() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.answers = [("android.intent.action.CALL", "calling\n")]
        bench.phone.plugIn(usb, usb: true)
        let scope = SearchScope(device: nil, link: try await bench.link()), search = PanelSearch("maya")
        search.call("+1 (415) 555-0134", for: "person/2", in: scope)
        #expect(search.armed == "person/2" && search.news == nil)
        // Another row isn't meant any more.
        search.light("person/1")
        #expect(search.armed == nil)
        search.call("+1 (415) 555-0134", for: "person/2", in: scope)
        #expect(!bench.phone.requests.contains { $0.contains("intent.action.CALL") })
        search.call("+1 (415) 555-0134", for: "person/2", in: scope)
        #expect(search.armed == nil)
        try #require(await eventually { search.news?.text == CallControl.Call.calling.text })
        #expect(bench.phone.requests.contains { $0.contains("intent.action.CALL -d 'tel:+14155550134'") })
    }

    /// KDE Connect opens links on the phone, and a link to a number opens the dialer.
    @Test func callsWithoutADB() async {
        let device = makeDevice()
        var opened: [String] = []
        device.onOpenURL = { opened.append($0.absoluteString) }
        var outcome = await CallControl.call("+1 (415) 555-0134", from: device, over: nil)
        #expect(outcome == .dialing && opened == ["tel:+14155550134"])
        device.status = .offline
        outcome = await CallControl.call("+1 (415) 555-0134", from: device, over: nil)
        #expect(outcome == .failed && opened.count == 1)
    }

    /// A chat opens when its app is there, and at once when it's open already.
    @Test func goesToAChatInItsApp() async throws {
        let bench = try Bench()
        defer { bench.close() }
        bench.phone.plugIn(usb, usb: true)
        let session = bench.session(.app(Bench.app), on: try await bench.link())
        session.go(to: .chat(ChatEntry(type: chat, row: 41)))
        session.start()
        func asked(_ part: String) -> String? { bench.phone.requests.first { $0.contains("am start --display") && $0.contains(part) } }
        try #require(await eventually { asked("contacts/data/41") != nil && !bench.phone.stacks.isEmpty })
        let display = try #require(bench.phone.stacks.first?.display)
        #expect(asked("contacts/data/41") == "shell,v2,raw:am start --display \(display) -p com.example.notes -a android.intent.action.VIEW"
            + " -d 'content://com.android.contacts/data/41' -t '\(chat)'")
        session.go(to: .texts(with: "+1 (415) 555-0134"))
        try #require(await eventually { asked("smsto:+14155550134") != nil })
        #expect(bench.phone.requests.count { $0.contains("contacts/data/41") } == 1)
        session.stop()
    }
}
