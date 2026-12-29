//
//  MessagesPane.swift
//  Domo
//

import SwiftUI

struct MessageRecipient: Equatable {
    let name: String?
    let number: String
}

struct MessagesPane: View {
    @Bindable var device: DeviceViewModel
    /// Opens on a new message, for design snapshots.
    var startsComposing = false
    @State private var selectedThreadId: Int64?
    @State private var searchText = ""
    @State private var isComposing = false
    /// The conversation to go back to when a new message is cancelled.
    @State private var threadBeforeComposing: Int64?
    /// Stands for the new message in the list's selection.
    private static let draftTag = Int64.min
    /// Who a new message went to, until its conversation shows up to select.
    @State private var pendingRecipient: String?
    /// Who the new message is for, if that's known from the start.
    @State private var recipient: MessageRecipient?

    private var filteredThreads: [SMSConversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return device.smsThreads }
        return device.smsThreads.filter {
            device.title(for: $0).localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query)
                || $0.snippet.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedThread: SMSConversation? {
        guard let selectedThreadId else { return nil }
        return device.smsThreads.first { $0.id == selectedThreadId }
    }

    var body: some View {
        content
            .onAppear(perform: writeToWanted)
            .onChange(of: device.wantedRecipient) { writeToWanted() }
    }

    /// Somebody was chosen in the contacts.
    private func writeToWanted() {
        guard let wanted = device.wantedRecipient else { return }
        device.wantedRecipient = nil
        searchText = ""
        if let thread = device.thread(with: wanted.number) {
            selectedThreadId = thread.id
        } else {
            startComposing(to: wanted)
        }
    }

    @ViewBuilder
    private var content: some View {
        if device.smsThreads.isEmpty, !isComposing {
            ContentUnavailableView {
                Label("No Conversations", systemImage: "message")
            } description: {
                Text("Text messages sync from \(device.name). Make sure \(device.phoneApp) has SMS permission on the phone.")
            } actions: {
                Button("Sync Messages") { device.refreshMessages() }
            }
            .task { device.refreshMessages() }
        } else {
            HStack(spacing: 0) {
                threadList
                    .frame(width: 230)
                Divider()
                Group {
                    if isComposing && selectedThreadId == Self.draftTag {
                        NewConversationView(device: device, wanted: recipient, onSent: { number in
                            pendingRecipient = number
                            selectPendingThread()
                        }, onCancel: cancelComposing)
                        .id(recipient?.number)
                    } else if let selectedThread {
                        ConversationView(thread: selectedThread, device: device)
                            .id(selectedThread.id)
                    } else {
                        ContentUnavailableView("No Conversation Selected", systemImage: "bubble.left.and.bubble.right")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                if selectedThreadId == nil { selectedThreadId = device.wantedMessage?.threadId ?? device.smsThreads.first?.id }
                if startsComposing { startComposing() }
            }
            .onChange(of: device.wantedMessage) {
                guard let thread = device.wantedMessage?.threadId else { return }
                searchText = ""
                selectedThreadId = thread
            }
            .onChange(of: selectedThreadId) {
                guard let selectedThreadId, selectedThreadId != Self.draftTag else { return }
                // Choosing a conversation leaves the new message.
                isComposing = false
                device.openThread(selectedThreadId)
            }
            .onChange(of: device.smsThreads) { selectPendingThread() }
        }
    }

    private func startComposing(to wanted: MessageRecipient? = nil) {
        recipient = wanted
        if selectedThreadId != Self.draftTag { threadBeforeComposing = selectedThreadId }
        pendingRecipient = nil
        isComposing = true
        selectedThreadId = Self.draftTag
    }

    private func cancelComposing() {
        isComposing = false
        selectedThreadId = threadBeforeComposing ?? device.smsThreads.first?.id
    }

    /// Selects the conversation a new message started, once the phone reports it.
    private func selectPendingThread() {
        guard let pendingRecipient, let key = ContactBook.key(for: pendingRecipient),
              let thread = device.smsThreads.first(where: { $0.addresses.count == 1 && ContactBook.key(for: $0.addresses[0]) == key })
        else { return }
        selectedThreadId = thread.id
        self.pendingRecipient = nil
    }

    private var threadList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                SearchField(text: $searchText, prompt: "Search")
                IconButton(title: "New Message (⌘N)", symbol: "square.and.pencil") { startComposing() }
                    .keyboardShortcut("n", modifiers: .command)
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .frame(height: GlassMetrics.barHeight)
            Divider()

            List(selection: $selectedThreadId) {
                if isComposing {
                    HStack(spacing: 7) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AnyShapeStyle.mark)
                            .frame(width: 28, height: 28)
                            .background(AnyShapeStyle.wash(0.15), in: .rect(cornerRadius: GlassMetrics.panelRadius))
                        Text("New Message")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                    .padding(.vertical, 3)
                    .tag(Self.draftTag)
                }
                ForEach(filteredThreads) { thread in
                    ThreadRow(thread: thread, device: device)
                        .tag(thread.id)
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct ThreadRow: View {
    let thread: SMSConversation
    let device: DeviceViewModel

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            InitialsAvatar(name: device.title(for: thread), size: 28, photo: device.photo(for: thread))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(device.title(for: thread))
                        .fontWeight(thread.unreadCount > 0 ? .semibold : .regular)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(MessageDate.short(thread.lastDate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Text(thread.snippet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if thread.unreadCount > 0 {
                        RoundedRectangle(cornerRadius: min(GlassMetrics.innerRadius, 3.5))
                            .fill(.tint)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("Unread")
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }
}

private struct ConversationView: View {
    let thread: SMSConversation
    let device: DeviceViewModel
    @State private var isAskingToCall = false
    /// What became of a call.
    @State private var callNote: String?
    @FocusState private var isComposerFocused: Bool

    /// Somebody to call, and not several or a sender without a number.
    private var number: String? {
        guard thread.addresses.count == 1, PhoneNumber.dialable(thread.addresses[0]) != nil else { return nil }
        return thread.addresses[0]
    }

    private func call(_ number: String) {
        callNote = "Calling…"
        Task {
            let link = MirrorSettings.shared.isEnabled ? PhoneLinkCenter.shared.link(for: device.id) : nil
            callNote = await CallControl.call(number, from: device, over: link).text
            try? await Task.sleep(for: .seconds(4))
            callNote = nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                InitialsAvatar(name: device.title(for: thread), size: 22, photo: device.photo(for: thread))
                Text(device.title(for: thread))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if let callNote {
                    Text(callNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let number {
                    ActionButton(title: "Call", symbol: "phone.fill", tint: .call) { isAskingToCall = true }
                        .confirmationDialog("Call \(device.title(for: thread))?", isPresented: $isAskingToCall) {
                            Button("Call") { call(number) }
                        } message: {
                            Text("You talk on \(device.name).")
                        }
                }
            }
            .padding(.leading, GlassMetrics.pagePadding)
            .padding(.trailing, 6)
            .frame(height: GlassMetrics.barHeight)

            Divider()

            MessageList(thread: thread, device: device)

            MessageComposer(device: device, thread: thread, isFocused: $isComposerFocused) { text, sim in
                guard !thread.addresses.isEmpty else { return }
                device.sendSMS(to: thread.addresses, message: text, threadId: thread.threadId, subId: sim)
            }
        }
    }
}

/// A conversation's messages by day, newest at the bottom.
private struct MessageList: View {
    let thread: SMSConversation
    let device: DeviceViewModel
    /// The message that somebody searched for, lit up for a moment.
    @State private var found: UUID?
    /// How many times the phone was asked for earlier ones to find it.
    @State private var pages = 0
    /// Less than a screen away from the oldest message.
    @State private var isNearTop = false
    @State private var layout = Layout()
    /// Whether all rows are laid out at once. A lazy stack only guesses how high
    /// the ones out of sight are. A short conversation then went back and forth
    /// between fitting into the view and not, and the app stopped answering.
    /// It also always fills the view, for the same reason. Stays as it was when
    /// the conversation opened: a change moves the list.
    @State private var wasShort: Bool

    init(thread: SMSConversation, device: DeviceViewModel) {
        self.thread = thread
        self.device = device
        _wasShort = State(initialValue: thread.messages.count <= 60)
    }

    /// Not observed: only for the moment when a page comes.
    private final class Layout {
        var oldest: UUID?
        weak var view: NSView?
        /// How far from the end the view stays while a page finds its height,
        /// and until when.
        var kept: (fromEnd: CGFloat, until: Date)?
    }

    /// How high everything is, and what of it is in view.
    private struct Extent: Equatable {
        let whole: CGFloat, top: CGFloat, bottom: CGFloat
    }

    /// Finds the scroll view from inside.
    private struct Finder: NSViewRepresentable {
        let layout: Layout

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            layout.view = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    private enum Item: Identifiable {
        case day(Date), message(SMSMessage)

        var id: AnyHashable {
            switch self {
            case .day(let day): AnyHashable(day)
            case .message(let message): AnyHashable(message.id)
            }
        }
    }

    /// In order, with every day before its messages.
    private var items: [Item] {
        let calendar = Calendar.current
        var items: [Item] = [], last: Date?
        for message in thread.messages {
            let day = calendar.startOfDay(for: message.date)
            if day != last { items.append(.day(day)) }
            last = day
            items.append(.message(message))
        }
        return items
    }

    /// Looked at again when more messages came.
    private struct Hunt: Equatable {
        let wanted: FoundMessage?
        let count: Int
    }

    /// A page is due when one of these changes, near the top.
    private struct Place: Equatable {
        let isNearTop: Bool, isConnected: Bool
        let start: ChatStart
        let count: Int
    }

    private var start: ChatStart { device.chatStarts[thread.threadId] ?? .further }

    @ViewBuilder private var beginning: some View {
        Group {
            switch start {
            // Its wheel turns outside the list, see below.
            case .asking: Color.clear
            case .reached: Text("Beginning of the Conversation").font(.caption).foregroundStyle(.tertiary)
            case .further, .silent:
                Button("Load Earlier Messages") { device.loadEarlierMessages(thread.threadId) }
                    .buttonStyle(.textLink)
                    .font(.caption)
                    .disabled(!device.isConnected)
            }
        }
        // As high in every case, so that nothing moves.
        .frame(height: 18)
        .padding(.top, 8)
    }

    /// Earlier messages come above, so the view stays as far from the end as it
    /// was. Their height is only certain after a moment. At the end of the
    /// list, its anchor does that.
    private func stay(from before: Extent, to now: Extent) {
        let oldest = thread.messages.first?.id
        guard before.whole != now.whole || layout.oldest == nil else {
            // Somebody scrolls.
            if let kept = layout.kept, abs(now.whole - now.top - kept.fromEnd) > 1 { layout.kept = nil }
            return
        }
        if let last = layout.oldest, last != oldest, before.whole - before.bottom > 40, thread.messages.contains(where: { $0.id == last }) {
            layout.kept = (before.whole - before.top, .now + 0.4)
        }
        layout.oldest = oldest
        guard let kept = layout.kept, kept.until > .now, let scroll = layout.view?.enclosingScrollView else { return }
        let clip = scroll.contentView, missing = now.whole - kept.fromEnd - now.top
        guard abs(missing) > 1 else { return }
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + missing))
        scroll.reflectScrolledClipView(clip)
    }

    @ViewBuilder private var rows: some View {
        beginning
        ForEach(items) { item in
            switch item {
            case .day(let day):
                Text(day.formatted(date: .complete, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                    .padding(.bottom, 3)
            case .message(let message):
                MessageBubble(message: message, isFound: message.id == found)
            }
        }
    }

    var body: some View {
        let wanted = device.wantedMessage.flatMap { $0.threadId == thread.threadId ? $0 : nil }
        GeometryReader { view in ScrollViewReader { reader in
            ScrollView {
                Group {
                    if wasShort, thread.messages.count <= 600 {
                        VStack(spacing: 4) { rows }
                    } else {
                        LazyVStack(spacing: 4) { rows }
                    }
                }
                .padding(.horizontal, GlassMetrics.pagePadding)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, minHeight: view.size.height, alignment: .bottom)
                .background { Finder(layout: layout) }
            }
            .defaultScrollAnchor(.bottom)
            .onScrollGeometryChange(for: Extent.self) {
                Extent(whole: $0.contentSize.height, top: $0.contentOffset.y, bottom: $0.contentOffset.y + $0.containerSize.height)
            } action: { stay(from: $0, to: $1) }
            .overlay(alignment: .top) {
                if start == .asking, isNearTop {
                    ProgressView().controlSize(.small).frame(height: 18).padding(.top, 8).allowsHitTesting(false)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.minY < $0.containerSize.height } action: { isNearTop = $1 }
            .task(id: Place(isNearTop: isNearTop, isConnected: device.isConnected, start: start, count: thread.messages.count)) {
                guard isNearTop, device.isConnected, start == .further, wanted == nil else { return }
                // A page that just came moves the top away first, which ends this.
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { device.loadEarlierMessages(thread.threadId) }
            }
            .task(id: Hunt(wanted: wanted, count: wanted == nil ? 0 : thread.messages.count)) {
                if let wanted { await go(to: wanted, with: reader) }
            }
        } }
    }

    /// Scrolls to a message, after the phone has sent it if it's an old one.
    private func go(to wanted: FoundMessage, with reader: ScrollViewProxy) async {
        if let message = thread.messages.first(where: { wanted.isSame(as: $0) }) {
            // Messages that were never on screen have no height yet, so the
            // first jump may miss.
            for pause in [40, 120, 240] {
                try? await Task.sleep(for: .milliseconds(pause))
                guard !Task.isCancelled else { return }
                reader.scrollTo(AnyHashable(message.id), anchor: .center)
            }
            found = message.id
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                found = nil
            }
        } else if pages < 8, let first = thread.messages.map(\.date).min(), first > wanted.date {
            pages += 1
            device.loadEarlierMessages(thread.threadId, isHunting: true)
            // Ends early when they come.
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
        }
        pages = 0
        device.wantedMessage = nil
    }
}

/// The message field with the SIM menu and send button, under a conversation
/// or a new message.
private struct MessageComposer: View {
    let device: DeviceViewModel
    /// The conversation being replied to, which picks the SIM; nil when new.
    let thread: SMSConversation?
    var isEnabled = true
    var isFocused: FocusState<Bool>.Binding
    /// The text, and the SIM to send it from when the phone has several.
    let send: (String, Int64?) -> Void

    @State private var draft = ""
    @State private var sim: Int64?

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Text Message", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused(isFocused)
                .onSubmit(submit)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .glassCapsule()

            // Centred on the send button, which stays level with the field's last line.
            HStack(alignment: .center, spacing: 6) {
                SIMPicker(device: device, selection: $sim)
                ActionButton(title: "Send (⌘⏎)", symbol: "arrow.up", tint: .message, action: submit)
                    .disabled(!isEnabled || trimmedDraft.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.bottom, 2)
        }
        .padding(.horizontal, GlassMetrics.pagePadding)
        .padding(.vertical, 10)
        .keepsWindow(for: draft)
        .onChange(of: thread?.threadId, initial: true) { sim = device.defaultSIM(for: thread) }
        .onChange(of: device.sims) { if sim == nil { sim = device.defaultSIM(for: thread) } }
    }

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func submit() {
        let text = trimmedDraft
        guard isEnabled, !text.isEmpty else { return }
        send(text, device.sims.count > 1 ? sim : nil)
        draft = ""
        isFocused.wrappedValue = true
    }
}

private struct MessageBubble: View {
    let message: SMSMessage
    var isFound = false

    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 80) }

            VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 4) {
                if !message.attachments.isEmpty {
                    Label("\(message.attachments.count) attachment\(message.attachments.count == 1 ? "" : "s")", systemImage: "paperclip")
                        .font(.caption)
                }
                if !message.body.isEmpty {
                    Text(message.body)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(message.isOutgoing ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(
                message.isOutgoing ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(0.08)),
                in: .rect(cornerRadius: GlassMetrics.panelRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: GlassMetrics.panelRadius + 3, style: .continuous)
                    .strokeBorder(.yellow, lineWidth: 2)
                    .padding(-3)
                    .opacity(isFound ? 1 : 0)
            }
            .scaleEffect(isFound ? 1.03 : 1, anchor: message.isOutgoing ? .trailing : .leading)
            .animation(.spring(response: 0.35, dampingFraction: 0.55), value: isFound)
            .help(message.date.formatted(date: .abbreviated, time: .shortened))

            if !message.isOutgoing { Spacer(minLength: 80) }
        }
    }
}

enum MessageDate {
    /// Time for today, weekday within a week, short date otherwise (like Messages).
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday"
        }
        if let days = calendar.dateComponents([.day], from: date, to: .now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

/// A new message in the conversation pane, as in Messages: a To field that
/// suggests contacts, then the usual composer. Choosing someone you already
/// text shows that conversation, so the reply lands in it.
private struct NewConversationView: View {
    let device: DeviceViewModel
    var wanted: MessageRecipient?
    /// Sent to this number; the pane opens its conversation once the phone has it.
    let onSent: (String) -> Void
    let onCancel: () -> Void

    @State private var query = ""
    @State private var recipient: MessageRecipient?
    @State private var highlighted = 0
    /// Sent to a new number, shown until its conversation arrives from the phone.
    @State private var sent: [SMSMessage] = []
    @FocusState private var isToFocused: Bool
    @FocusState private var isMessageFocused: Bool

    private var suggestions: [(name: String, number: String)] {
        recipient == nil ? device.contacts.search(query) : []
    }

    /// The text in the To field when it's a phone number.
    private var typedNumber: String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return ContactBook.key(for: trimmed) == nil ? nil : trimmed
    }

    /// The one-to-one conversation already held with the recipient.
    private var existingThread: SMSConversation? {
        guard let recipient, let key = ContactBook.key(for: recipient.number) else { return nil }
        return device.smsThreads.first { $0.addresses.count == 1 && ContactBook.key(for: $0.addresses[0]) == key }
    }

    var body: some View {
        VStack(spacing: 0) {
            toField
            Divider()
            ZStack(alignment: .topLeading) {
                if let existingThread {
                    MessageList(thread: existingThread, device: device)
                } else if !sent.isEmpty {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(sent) { MessageBubble(message: $0) }
                        }
                        .padding(GlassMetrics.pagePadding)
                    }
                    .defaultScrollAnchor(.bottom)
                } else {
                    Color.clear
                }
                if !suggestions.isEmpty {
                    suggestionList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            MessageComposer(device: device, thread: existingThread, isEnabled: recipient != nil, isFocused: $isMessageFocused) { text, sim in
                guard let recipient else { return }
                device.sendSMS(to: [recipient.number], message: text, threadId: existingThread?.threadId, subId: sim)
                if existingThread == nil {
                    sent.append(SMSMessage(body: text, addresses: [recipient.number], date: .now, type: 2, threadId: 0, read: true))
                }
                onSent(recipient.number)
            }
        }
        .onAppear { if let wanted { pick(wanted) } else { isToFocused = true } }
        .onChange(of: existingThread?.threadId) { if let id = existingThread?.threadId { device.openThread(id) } }
        .onChange(of: query) { highlighted = 0 }
    }

    private var toField: some View {
        HStack(spacing: 8) {
            Text("To:")
                .foregroundStyle(.secondary)
            if let recipient {
                HStack(spacing: 4) {
                    Text(recipient.name ?? recipient.number)
                        .lineLimit(1)
                    Button("Remove \(recipient.name ?? recipient.number)", systemImage: "xmark.circle.fill") {
                        self.recipient = nil
                        query = ""
                        sent = []
                        isToFocused = true
                    }
                    .labelStyle(.iconOnly)
                    .bareButtons()
                    .foregroundStyle(.secondary)
                    .disabled(!sent.isEmpty)
                }
                .padding(.leading, 7)
                .padding(.trailing, 4)
                .padding(.vertical, 2)
                .background(AnyShapeStyle.wash(0.15), in: .rect(cornerRadius: GlassMetrics.panelRadius))
                .help(recipient.number)
                if let name = recipient.name {
                    Text(recipient.number)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(name.isEmpty)
                }
            } else {
                TextField("Name or phone number", text: $query)
                    .textFieldStyle(.plain)
                    .focused($isToFocused)
                    .onSubmit(choose)
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(suggestions.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, GlassMetrics.pagePadding)
        .frame(height: GlassMetrics.barHeight)
        .onExitCommand(perform: onCancel)
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.offset) { index, match in
                Button {
                    pick(MessageRecipient(name: match.name, number: match.number))
                } label: {
                    HStack(spacing: 7) {
                        InitialsAvatar(name: match.name, size: 26, photo: device.contacts.contact(for: match.number)?.photo)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(match.name)
                                .lineLimit(1)
                            Text(match.number)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(index == highlighted ? AnyShapeStyle.wash(0.18) : AnyShapeStyle(.clear),
                                in: .rect(cornerRadius: GlassMetrics.panelRadius))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { if $0 { highlighted = index } }
            }
        }
        .padding(5)
        .frame(width: 260)
        .floatingPanel(radius: Appearance.shared.corners.bar)
        .padding(.leading, 34)
        .padding(.top, 3)
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    /// Return in the To field: the highlighted contact, or the typed number.
    private func choose() {
        if suggestions.indices.contains(highlighted) {
            let match = suggestions[highlighted]
            pick(MessageRecipient(name: match.name, number: match.number))
        } else if let typedNumber {
            pick(MessageRecipient(name: device.contacts.contact(for: typedNumber)?.name, number: typedNumber))
        }
    }

    private func pick(_ chosen: MessageRecipient) {
        recipient = chosen
        query = ""
        isMessageFocused = true
    }
}

/// Which SIM a message goes out on, for phones with more than one. The phone
/// doesn't say which carrier each SIM is, so they can be named here.
private struct SIMPicker: View {
    let device: DeviceViewModel
    @Binding var selection: Int64?
    @AppStorage(SIMNames.key) private var names = "{}"
    @State private var renaming: PhoneSIM?
    @State private var newName = ""

    var body: some View {
        if device.sims.count > 1 {
            Menu {
                Picker("Send From", selection: $selection) {
                    ForEach(device.sims) { sim in
                        Text("\(label(sim)) · \(sim.networkType)").tag(Optional(sim.id))
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Menu("Rename SIM") {
                    ForEach(device.sims) { sim in
                        Button("\(label(sim))…") {
                            newName = SIMNames.name(for: sim, deviceId: device.id, in: names)
                            renaming = sim
                        }
                    }
                }
            } label: {
                Label(selectedLabel, systemImage: "simcard")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Choose which SIM sends this message")
            .alert("Rename \(renaming.map(label) ?? "SIM")", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let renaming {
                        names = SIMNames.setting(newName, for: renaming, deviceId: device.id, in: names)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Name it after its carrier, for example. Leave it empty to go back to its number.")
            }
        }
    }

    private var selectedLabel: String {
        device.sims.first { $0.id == selection }.map(label) ?? "SIM"
    }

    private func label(_ sim: PhoneSIM) -> String {
        SIMNames.label(for: sim, deviceId: device.id, in: names)
    }
}
