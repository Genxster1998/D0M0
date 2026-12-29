//
//  PanelResults.swift
//  Domo
//
//  What the search in the menu bar panel found: apps, people, text messages
//  and notifications. The row under the pointer shows what can be done.
//

import AppKit
import SwiftUI

/// What the rows leave to the panel.
struct ResultActions {
    /// What a click or Return does.
    let act: (SearchHit) -> Void
    /// Shows an app's window, perhaps at some place in it.
    let open: (PhoneApp, AppPlace?) -> Void
    let openNotification: (PhoneNotification) -> Void
}

struct PanelResults: View {
    let search: PanelSearch
    let scope: SearchScope
    let actions: ResultActions

    var body: some View {
        let groups = search.groups(in: scope), first = groups.first?.hits.first
        VStack(spacing: 0) {
            ForEach(groups) { group in
                if groups.count > 1 { GroupCaption(title: group.kind.rawValue.capitalized, isFirst: group.id == groups.first?.id) }
                ForEach(group.hits) { hit in
                    HitRow(hit: hit, isChosen: search.isLit(hit, first: first), hasLine: groups.count == 1 || hit.id != group.hits.first?.id,
                           search: search, scope: scope, actions: actions)
                }
            }
            if groups.isEmpty { PanelNote(text: nothing) }
        }
    }

    private var nothing: String {
        if search.isAsking { return scope.nearness == .connecting ? "Connecting \(scope.name)…" : "Looking through \(scope.name)'s messages…" }
        let answer = "Nothing has “\(search.words.text)” in it."
        // Without the phone, that's not the whole truth.
        return scope.link != nil && scope.nearness == .away ? answer + " \(scope.name)'s own contacts and messages can't be reached." : answer
    }
}

private struct GroupCaption: View {
    let title: String
    let isFirst: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PanelMetrics.inset)
            .padding(.top, isFirst ? 6 : 7)
            .padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct HitRow: View {
    let hit: SearchHit
    let isChosen: Bool
    let hasLine: Bool
    let search: PanelSearch
    let scope: SearchScope
    let actions: ResultActions

    private var isWriting: Bool { search.writing == hit.id }
    /// White on the accent colour.
    private var isFilled: Bool { isChosen || isWriting }
    private var news: String? { search.news?.hit == hit.id ? search.news?.text : nil }

    var body: some View {
        let icons = isFilled && !isWriting ? self.icons : []
        VStack(spacing: 0) {
            row(room: FloatingIcons.width(for: icons))
                .overlay(alignment: .trailing) {
                    if !icons.isEmpty {
                        FloatingIcons(icons: icons)
                            .padding(.trailing, PanelMetrics.inset)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
                    }
                }
            if isWriting, let writer = search.writer, let draft {
                QuickMessage(draft: draft, phones: phones(besides: writer), search: search, hit: hit.id)
            }
        }
        .background(isFilled ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
        .onContinuousHover { phase in
            if case .active = phase { search.pointerMoved(to: hit.id) }
        }
    }

    // MARK: - The row

    @ViewBuilder
    private func row(room: CGFloat) -> some View {
        switch hit {
        case .app(let app):
            PanelRow(title: app.name, subtitle: window(of: app) == nil ? "Open in a window" : "Go to its window", isFilled: isFilled, hasLine: hasLine, action: act) {
                if let catalog = scope.catalog { AppIcon(app: app, catalog: catalog, size: PanelMetrics.icon) }
            } trailing: {
                Color.clear.frame(width: room, height: 1)
            }
        case .person(let person):
            PanelRow(title: person.name, subtitle: news ?? line(about: person), isFilled: isFilled, hasLine: hasLine, action: act) {
                InitialsAvatar(name: person.name, size: PanelMetrics.icon, photo: person.photo)
            } trailing: {
                Color.clear.frame(width: room, height: 1)
            }
            .contextMenu {
                ForEach(person.numbers, id: \.self) { number in
                    Button("Copy \(number)") { copy(number) }
                }
                Button("Copy Name") { copy(person.name) }
            }
        case .message(let message):
            PanelRow(title: search.name(of: message, in: scope), subtitle: news ?? "", detail: news == nil ? excerpt(of: message) : nil,
                     isFilled: isFilled, hasLine: hasLine, action: act) {
                InitialsAvatar(name: search.name(of: message, in: scope), size: PanelMetrics.icon, photo: search.person(of: message, in: scope)?.photo)
                    .overlay(alignment: .bottomTrailing) { MessageBadge() }
            } trailing: {
                if room > 0 {
                    Color.clear.frame(width: room, height: 1)
                } else {
                    Text(PanelTime.short(message.date))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .opacity(0.55)
                }
            }
            .contextMenu { Button("Copy Text") { copy(message.body) } }
            .help(place(of: message))
        case .notification(let notification):
            if let device = scope.phone(notification.deviceId) {
                NotificationLine(notification: notification, device: device, isLit: isFilled, wasCopied: news != nil, hasLine: hasLine, open: actions.openNotification)
            }
        }
    }

    private func act() { actions.act(hit) }

    private func window(of app: PhoneApp) -> MirrorWindowController? {
        scope.link.flatMap { MirrorCenter.shared.window(showing: .app(app), on: $0) }
    }

    private func line(about person: PhonePerson) -> String {
        if person.id == PanelSearch.typedNumber { return "Not in the contacts" }
        if let number = scope.usualNumber(of: person) {
            // The icons take the room for the rest.
            return person.numbers.count > 1 && !isFilled ? "\(number) and \(person.numbers.count - 1) more" : number
        }
        let apps = scope.chats(with: person).map { $0.app.name }
        return apps.isEmpty ? "No number" : apps.joined(separator: ", ")
    }

    /// The part of it with what was searched for, which stands out.
    private func excerpt(of message: FoundMessage) -> Text {
        let part = search.words.excerpt(of: message.body)
        return Text(search.words.highlighted(in: message.isOutgoing ? "You: \(part)" : part))
    }

    /// Which phone has it, when there are several.
    private func place(of message: FoundMessage) -> String {
        guard scope.devices.count > 1, let phone = scope.phone(message.phone) else { return "" }
        return "On \(phone.name)"
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        MenuPanel.close()
    }

    // MARK: - What can be done

    private var icons: [FloatingIcon] {
        switch hit {
        case .app(let app):
            guard let window = window(of: app) else {
                return [FloatingIcon(id: "open", title: "Open in a window (⏎)", face: .symbol("macwindow.badge.plus", .clear)) { _ in act() }]
            }
            return [
                FloatingIcon(id: "open", title: "Go to its window (⏎)", face: .symbol("macwindow.on.rectangle", .clear)) { _ in act() },
                FloatingIcon(id: "close", title: "Close its window", face: .symbol("xmark", .end)) { _ in window.window.close() },
            ]
        case .person(let person):
            var icons: [FloatingIcon] = []
            let approach = scope.approach(to: person)
            if scope.canCall, !person.numbers.isEmpty { icons.append(callIcon(person.numbers, usual: scope.usualNumber(of: person))) }
            if let way = scope.textWay(to: person.numbers), let number = scope.usualNumber(of: person) {
                let isUsual = if case .text = approach { true } else { false }
                icons.append(FloatingIcon(id: "text", title: "Text message\(sender(by: way))\(isUsual ? " (⏎)" : "")", face: .symbol("message.fill", .message)) { _ in
                    write(to: number, by: way)
                })
            }
            for (index, chat) in scope.chats(with: person).prefix(3).enumerated() {
                let isUsual = if case .chat = approach { index == 0 } else { false }
                guard let catalog = scope.catalog else { continue }
                icons.append(FloatingIcon(id: chat.id, title: "Chat in \(chat.app.name)\(isUsual ? " (⏎)" : "")", face: .app(chat.app, catalog)) { _ in
                    actions.open(chat.app, .chat(chat.entry))
                })
            }
            return icons
        case .message(let message):
            var icons: [FloatingIcon] = []
            let numbers = message.addresses.filter { PhoneNumber.dialable($0) != nil }
            if scope.canCall, message.addresses.count == 1, !numbers.isEmpty { icons.append(callIcon(numbers, usual: numbers.first)) }
            // Senders with a name take no answers.
            if let way = scope.textWay(for: message), !numbers.isEmpty, numbers.count == message.addresses.count {
                icons.append(FloatingIcon(id: "reply", title: "Reply\(sender(by: way))", face: .symbol("message.fill", .message)) { _ in write(to: numbers[0], by: way) })
            }
            return icons
        case .notification:
            return []
        }
    }

    private func callIcon(_ numbers: [String], usual: String?) -> FloatingIcon {
        let isArmed = search.armed == hit.id
        return FloatingIcon(id: "call", title: isArmed ? "Click again to call" : "Call (⌘⏎)", face: .symbol("phone.fill", .call), question: isArmed ? "Call" : nil,
                            choices: numbers.count > 1 && !isArmed ? numbers : []) { choice in
            guard let number = choice ?? usual else { return }
            search.call(number, for: hit.id, in: scope, isSure: choice != nil)
        }
    }

    private func write(to number: String, by way: SearchScope.TextWay) {
        switch way {
        case .here(let phone): search.write(in: hit.id, from: phone)
        case .window(let app): actions.open(app, .texts(with: number))
        }
    }

    /// Which phone sends it, when there are several.
    private func sender(by way: SearchScope.TextWay) -> String {
        if case .here(let phone) = way, scope.texters.count > 1 { return " from \(phone.name)" }
        return ""
    }

    /// Those to choose from. An answer only makes sense from the phone that has
    /// the message.
    private func phones(besides writer: DeviceViewModel) -> [DeviceViewModel] {
        if case .message = hit { return [writer] }
        return [writer] + scope.texters.filter { $0 != writer }
    }

    /// Who a message from this row goes to.
    private var draft: MessageDraft? {
        switch hit {
        case .person(let person):
            guard let usual = scope.usualNumber(of: person) else { return nil }
            return MessageDraft(name: person.name, choices: [usual] + person.numbers.filter { $0 != usual })
        case .message(let message):
            return MessageDraft(name: search.name(of: message, in: scope), choices: message.addresses.count == 1 ? message.addresses : [],
                                group: message.addresses.count > 1 ? message.addresses : [], threadId: message.threadId)
        case .app, .notification: return nil
        }
    }
}

/// Tells a message from the person who wrote it.
private struct MessageBadge: View {
    var body: some View {
        Image(systemName: "message.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 13, height: 13)
            .background { ActionPaint(tint: .message, radius: 3) }
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.white, lineWidth: 1))
            .offset(x: 4, y: 3)
    }
}

// MARK: - Writing

private struct MessageDraft {
    let name: String
    /// Somebody's numbers, the usual one first.
    let choices: [String]
    /// Everyone in a conversation of several.
    var group: [String] = []
    var threadId: Int64?
}

/// A text message, written right under the row of who gets it.
private struct QuickMessage: View {
    let draft: MessageDraft
    /// Those that may send it, the usual one first.
    let phones: [DeviceViewModel]
    let search: PanelSearch
    let hit: String
    @State private var chosenPhone: String?
    @State private var text = ""
    @State private var number = ""
    @State private var sim: Int64?
    @AppStorage(SIMNames.key) private var simNames = "{}"
    @FocusState private var isWriting: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var device: DeviceViewModel { phones.first { $0.id == chosenPhone } ?? phones[0] }
    private var thread: SMSConversation? {
        if let id = draft.threadId, let thread = device.smsThreads.first(where: { $0.threadId == id }) { return thread }
        return device.thread(with: number)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom, spacing: 5) {
                TextField("Message", text: $text, prompt: Text("Message \(draft.name)").foregroundStyle(.white.opacity(0.6)), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .lineLimit(1...4)
                    .focused($isWriting)
                    .onSubmit(send)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.22), in: shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.3)))
                ActionButton(title: "Send (⏎)", symbol: "arrow.up", tint: .message, size: 26, action: send)
                    .disabled(trimmed.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            if draft.choices.count > 1 || phones.count > 1 || device.sims.count > 1 {
                // Next to each other as far as they fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        numberChoice
                        phoneChoice
                        simChoice
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        numberChoice
                        HStack(spacing: 10) {
                            phoneChoice
                            simChoice
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        numberChoice
                        phoneChoice
                        simChoice
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, PanelMetrics.inset)
        .padding(.bottom, 9)
        .environment(\.colorScheme, .dark)
        .onAppear {
            chosenPhone = phones[0].id
            number = draft.choices.first ?? ""
            sim = device.defaultSIM(for: thread)
            isWriting = true
        }
        .onChange(of: chosenPhone) { sim = device.defaultSIM(for: thread) }
        .onExitCommand(perform: search.stopWriting)
    }

    @ViewBuilder
    private var numberChoice: some View {
        if draft.choices.count > 1 {
            choice(of: "To", value: number, symbol: "phone") {
                Picker("To", selection: $number) { ForEach(draft.choices, id: \.self) { Text($0).tag($0) } }
            }
        }
    }

    @ViewBuilder
    private var phoneChoice: some View {
        if phones.count > 1 {
            choice(of: "Send from", value: device.name, symbol: "iphone.gen3") {
                Picker("Send From", selection: $chosenPhone) { ForEach(phones) { Text($0.name).tag(Optional($0.id)) } }
            }
        }
    }

    @ViewBuilder
    private var simChoice: some View {
        if device.sims.count > 1 {
            choice(of: "SIM", value: device.sims.first { $0.id == sim }.map(label) ?? "SIM", symbol: "simcard") {
                Picker("SIM", selection: $sim) { ForEach(device.sims) { Text(label($0)).tag(Optional($0.id)) } }
            }
        }
    }

    private func choice(of title: String, value: String, symbol: String, @ViewBuilder picker: () -> some View) -> some View {
        Menu { picker().pickerStyle(.inline) } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                Text(value).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold)).opacity(0.7)
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.white)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(title) \(value)")
    }

    private func label(_ sim: PhoneSIM) -> String { SIMNames.label(for: sim, deviceId: device.id, in: simNames) }

    private func send() {
        let addresses = draft.group.isEmpty ? [number] : draft.group
        guard !trimmed.isEmpty, addresses.first?.isEmpty == false else { return }
        device.sendSMS(to: addresses, message: trimmed, threadId: thread?.threadId ?? draft.threadId, subId: device.sims.count > 1 ? sim : nil)
        search.tell("Sent", in: hit)
        search.stopWriting()
        MenuPanel.close(after: MenuPanel.glance)
    }
}
