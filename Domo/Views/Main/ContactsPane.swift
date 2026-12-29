//
//  ContactsPane.swift
//  Domo
//
//  Everyone in the phone's contacts, and the ways to reach them: calls, text
//  messages, and the chats of the phone's apps.
//

import AppKit
import SwiftUI

struct ContactsPane: View {
    let device: DeviceViewModel
    let appModel: DomoAppModel
    @State private var book: PhoneBook?
    @State private var groups: [PhoneBook.Letter] = []
    @State private var search = ""
    @State private var chosen: PhonePerson.ID?

    /// Only this phone's, with what adb adds to them.
    private var scope: SearchScope {
        SearchScope(device: device, link: MirrorSettings.shared.isEnabled ? PhoneLinkCenter.shared.link(for: device.id) : nil)
    }

    /// Put together anew when one of these changes.
    private struct Source: Equatable {
        let cards: ContactBook
        let version: Int
    }

    var body: some View {
        let scope = self.scope, directory = scope.directory
        Group {
            if book != nil, groups.isEmpty {
                ContentUnavailableView {
                    Label("No Contacts", systemImage: "person.crop.circle")
                } description: {
                    Text("They come from \(device.name). Make sure \(device.phoneApp) may read the contacts there.")
                } actions: {
                    Button("Sync Contacts") { device.refreshContacts() }
                }
            } else {
                HStack(spacing: 0) {
                    list(in: scope)
                        .frame(width: 230)
                    Divider()
                    Group {
                        if let person = book?.people.first(where: { $0.id == chosen }) {
                            PersonView(person: person, device: device, scope: scope, appModel: appModel)
                                .id(person.id)
                        } else {
                            ContentUnavailableView("Nobody Selected", systemImage: "person.crop.circle")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: Source(cards: device.contacts, version: directory?.version ?? 0)) {
            let cards = device.contacts, entries = directory?.entries ?? [:]
            guard let new = try? await Background.run({
                let book = PhoneBook(cards: cards, entries: entries)
                return (book: book, groups: PhoneBook.letters(of: book.reachable))
            }), !Task.isCancelled else { return }
            book = new.book
            groups = new.groups
            if !new.book.people.contains(where: { $0.id == chosen }) { chosen = new.groups.first?.people.first?.id }
        }
        .task {
            device.refreshContacts()
            await askPhone(in: scope)
        }
    }

    /// adb knows who has a chat in which app. It's connected only for that.
    private func askPhone(in scope: SearchScope) async {
        guard let link = scope.link, let directory = scope.directory, link.isWithinReach else { return }
        link.hold()
        defer { link.release() }
        guard await link.connects(within: 8), !Task.isCancelled else { return }
        directory.refresh()
        try? await Task.sleep(for: .seconds(8))
    }

    // MARK: - The list

    private func list(in scope: SearchScope) -> some View {
        let words = SearchWords(search)
        let found = words.isEmpty ? [] : (book?.matching(words, limit: 100) ?? []).filter(\.isReachable)
        return VStack(spacing: 0) {
            SearchField(text: $search, prompt: "Search")
                .onSubmit { if let first = found.first { chosen = first.id } }
                .padding(.horizontal, 8)
                .frame(height: GlassMetrics.barHeight)
            Divider()
            List(selection: $chosen) {
                if words.isEmpty {
                    ForEach(groups) { group in
                        Section(group.id) {
                            ForEach(group.people) { PersonRow(person: $0, scope: scope).tag($0.id) }
                        }
                    }
                } else {
                    ForEach(found) { PersonRow(person: $0, scope: scope).tag($0.id) }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .overlay {
                if !words.isEmpty, found.isEmpty {
                    Text("Nobody is called that")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct PersonRow: View {
    let person: PhonePerson
    let scope: SearchScope

    private var line: String {
        if let number = person.numbers.first { return person.numbers.count > 1 ? "\(number) and \(person.numbers.count - 1) more" : number }
        return scope.chats(with: person).map(\.app.name).joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 8) {
            InitialsAvatar(name: person.name, size: 26, photo: person.photo)
            VStack(alignment: .leading, spacing: 0) {
                Text(person.name)
                    .lineLimit(1)
                Text(line)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Somebody

private struct PersonView: View {
    let person: PhonePerson
    let device: DeviceViewModel
    let scope: SearchScope
    let appModel: DomoAppModel
    /// Asked about first, as a slip of the hand should ring nobody.
    @State private var numberToCall: String?
    /// What just happened.
    @State private var note: String?

    var body: some View {
        let usual = scope.usualNumber(of: person)
        ScrollView {
            VStack(spacing: 12) {
                VStack(spacing: 6) {
                    InitialsAvatar(name: person.name, size: 64, photo: person.photo)
                    Text(person.name)
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                actions(usual: usual)
                Text(note ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(note == nil)
                    .padding(.vertical, -6)

                if !person.numbers.isEmpty {
                    GlassSection(person.numbers.count == 1 ? "Number" : "Numbers") {
                        ForEach(Array(person.numbers.enumerated()), id: \.element) { index, number in
                            if index > 0 { RowDivider() }
                            row(for: number, isUsual: person.numbers.count > 1 && number == usual)
                        }
                    }
                }
                let threads = self.threads
                if !threads.isEmpty {
                    GlassSection("Messages") {
                        ForEach(Array(threads.enumerated()), id: \.element.id) { index, thread in
                            if index > 0 { RowDivider() }
                            conversation(thread)
                        }
                    }
                }
            }
            .frame(maxWidth: 400)
            .padding(GlassMetrics.pagePadding)
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .confirmationDialog("Call \(person.name)?", isPresented: Binding(get: { numberToCall != nil }, set: { if !$0 { numberToCall = nil } }), presenting: numberToCall) { number in
            Button("Call \(number)") { call(number) }
        } message: { _ in
            Text("You talk on \(device.name).")
        }
    }

    /// The conversations with them alone, the newest first.
    private var threads: [SMSConversation] {
        var seen = Set<Int64>()
        return person.numbers.compactMap { device.thread(with: $0) }.filter { seen.insert($0.threadId).inserted }.sorted { $0.lastDate > $1.lastDate }
    }

    private func canCall(_ number: String) -> Bool { scope.canCall && PhoneNumber.dialable(number) != nil }

    private func actions(usual: String?) -> some View {
        HStack(spacing: 8) {
            if let usual {
                if canCall(usual) { ActionButton(title: "Call", symbol: "phone.fill", tint: .call, size: 32) { numberToCall = usual } }
                if scope.textWay(to: person.numbers) != nil {
                    ActionButton(title: "Text Message", symbol: "message.fill", tint: .message, size: 32) { write(to: usual) }
                }
            }
            if let link = scope.link, let catalog = scope.catalog {
                ForEach(scope.chats(with: person)) { chat in
                    Button { MirrorCenter.shared.open(.app(chat.app), on: link, at: .chat(chat.entry)) } label: {
                        AppIcon(app: chat.app, catalog: catalog, size: 34)
                    }
                    .buttonStyle(.plain)
                    .hoverLabel("Chat in \(chat.app.name)")
                    .accessibilityLabel("Chat in \(chat.app.name)")
                }
            }
        }
    }

    private func row(for number: String, isUsual: Bool) -> some View {
        HStack(spacing: 6) {
            Text(number)
                .monospacedDigit()
                .textSelection(.enabled)
            if isUsual {
                Text("Usual")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            IconButton(title: "Copy", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(number, forType: .string)
                tell("Copied")
            }
            if scope.textWay(to: [number]) != nil {
                IconButton(title: "Text Message", symbol: "message") { write(to: number) }
            }
            if canCall(number) {
                IconButton(title: "Call", symbol: "phone") { numberToCall = number }
            }
        }
        .glassRow()
    }

    private func conversation(_ thread: SMSConversation) -> some View {
        Button { openMessages(with: thread.addresses.first ?? "") } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(thread.snippet)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Text(MessageDate.short(thread.lastDate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .glassRow()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Open the conversation")
    }

    // MARK: - What's done

    private func write(to number: String) {
        switch scope.textWay(to: [number]) {
        case .here: openMessages(with: number)
        case .window(let app):
            if let link = scope.link { MirrorCenter.shared.open(.app(app), on: link, at: .texts(with: number)) }
        case nil: break
        }
    }

    private func openMessages(with number: String) {
        device.wantedRecipient = MessageRecipient(name: person.name, number: number)
        appModel.section = .messages
    }

    private func call(_ number: String) {
        note = "Calling…"
        Task { tell(await CallControl.call(number, from: device, over: scope.link).text) }
    }

    private func tell(_ text: String) {
        note = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if note == text { note = nil }
        }
    }
}
