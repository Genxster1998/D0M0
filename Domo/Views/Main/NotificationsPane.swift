//
//  NotificationsPane.swift
//  Domo
//

import SwiftUI

struct NotificationsPane: View {
    let device: DeviceViewModel

    /// Notifications grouped by app, the app with the newest one first.
    private var groups: [(app: String, items: [PhoneNotification])] {
        let byApp = Dictionary(grouping: device.notifications, by: \.appName)
        return byApp
            .map { (app: $0.key, items: $0.value.sorted { $0.date > $1.date }) }
            .sorted { ($0.items.first?.date ?? .distantPast) > ($1.items.first?.date ?? .distantPast) }
    }

    var body: some View {
        if device.notifications.isEmpty {
            ContentUnavailableView(
                "No Notifications",
                systemImage: "bell.slash",
                description: Text("Notifications on \(device.name) show up here and in Notification Center. Turn on notification sync in \(device.phoneApp) on your phone if they don't.")
            )
        } else {
            GlassPage("Notifications", subtitle: "\(device.notifications.count) on \(device.name)") {
                if device.notifications.contains(where: \.isDismissable) {
                    Button("Clear All") {
                        for notification in device.notifications where notification.isDismissable {
                            device.dismiss(notification)
                        }
                    }
                    .glassButton()
                }
            } content: {
                ForEach(groups, id: \.app) { group in
                    GlassSection(group.app) {
                        Text(group.items.count, format: .number)
                            .foregroundStyle(.secondary)
                    } content: {
                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, notification in
                            if index > 0 { RowDivider() }
                            NotificationRow(notification: notification, device: device)
                        }
                    }
                }
            }
            .animation(.default, value: device.notifications)
        }
    }
}

private struct NotificationRow: View {
    let notification: PhoneNotification
    let device: DeviceViewModel

    @State private var isReplying = false
    @State private var reply = ""
    @FocusState private var isReplyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                NotificationIcon(notification: notification, size: 22)
                Text(notification.title.isEmpty ? notification.appName : notification.title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                if let detail = notification.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(notification.date, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !notification.text.isEmpty {
                // The message is the content, so it isn't greyed out.
                Text(notification.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let progress = notification.progress { ProgressLine(value: progress) }
            if let photo = notification.photo.flatMap(NSImage.init(data:)) {
                Image(nsImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 320, maxHeight: 180, alignment: .leading)
                    .clipShape(.rect(cornerRadius: GlassMetrics.innerRadius))
                    .accessibilityLabel("Picture from \(notification.appName)")
            }

            if isReplying {
                HStack(spacing: 6) {
                    TextField("Reply to \(notification.title.isEmpty ? notification.appName : notification.title)", text: $reply)
                        .compactField()
                        .focused($isReplyFocused)
                        .onSubmit(sendReply)
                        .keepsWindow(for: reply)
                    Button("Cancel") { isReplying = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Send", action: sendReply)
                        .keyboardShortcut(.defaultAction)
                        .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.top, 2)
                .onAppear { isReplyFocused = true }
            } else if notification.offersSomething {
                NotificationLinks {
                    if let code = notification.code {
                        CopyCodeButton(code: code)
                    }
                    if notification.replyId != nil {
                        Button("Reply") { isReplying = true }
                    }
                    PhoneButtons(notification: notification, device: device)
                    if notification.isDismissable {
                        Button("Dismiss") { device.dismiss(notification) }
                    }
                    OpenAppButton(notification: notification, deviceId: device.id)
                }
            }
        }
        .glassRow()
        .contentShape(.rect)
        .contextMenu {
            if let code = notification.code {
                Button("Copy Code \(code)") { NotificationPlugin.copyToPasteboard(code) }
            }
            if notification.replyId != nil {
                Button("Reply") { isReplying = true }
            }
            PhoneMenuItems(notification: notification, device: device)
            if notification.isDismissable {
                Button("Dismiss on Phone") { device.dismiss(notification) }
            }
            Button("Copy Text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(notification.text, forType: .string)
            }
        }
    }

    private func sendReply() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        device.reply(to: notification, text: text)
        reply = ""
        isReplying = false
    }
}

/// The picture that came with a notification, or its app's icon.
struct NotificationIcon: View {
    let notification: PhoneNotification
    let size: CGFloat

    var body: some View {
        let image = notification.imageData.flatMap(NSImage.init(data:))
        if image == nil || notification.imageIsGlyph || notification.imageKind == .app, let appIcon = notification.appIcon {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityLabel("\(notification.appName) icon")
        } else if let image, notification.imageIsGlyph {
            // Drawn like Android's status bar: the app's symbol in the text colour.
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundStyle(.secondary)
                .frame(width: size * 0.6, height: size * 0.6)
                .frame(width: size, height: size)
                .background(.quaternary, in: .rect(cornerRadius: GlassMetrics.innerRadius))
                .accessibilityLabel("\(notification.appName) icon")
        } else if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: GlassMetrics.innerRadius))
                .accessibilityLabel("Image from \(notification.appName)")
        } else {
            Image(systemName: "app.dashed")
                .font(.system(size: size * 0.6))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

extension PhoneNotification {
    /// The app it's from. KDE Connect passes on Android's own key for each
    /// notification: "0|com.example.app|12|tag|10123".
    var package: String? {
        if let packageName, !packageName.isEmpty { return packageName }
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        return parts.count >= 4 && parts[1].contains(".") ? String(parts[1]) : nil
    }

    /// The app's own icon, once the phone's app or adb told it.
    var appIcon: NSImage? {
        guard let package else { return nil }
        return DomoService.shared.appListPlugin.apps(of: deviceId).icon(for: package) ?? catalog?.icon(for: package)
    }

    /// The same for a banner.
    var appPicture: CGImage? {
        guard let package else { return nil }
        let picture = DomoService.shared.appListPlugin.apps(of: deviceId).picture(for: package) ?? catalog?.picture(for: package)
        return picture.map(AppCatalog.shaped)
    }

    private var catalog: AppCatalog? {
        guard MirrorSettings.shared.isEnabled, let link = PhoneLinkCenter.shared.link(for: deviceId) else { return nil }
        return MirrorCenter.shared.catalog(for: link)
    }
}

extension PhoneNotification {
    /// There's something to press under it.
    var offersSomething: Bool { code != nil || replyId != nil || isDismissable || !actions.isEmpty || package != nil }
}

/// What can be done with a notification, under its text.
struct NotificationLinks<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        FlowRow(spacing: 10, lineSpacing: 3) { content }
            .buttonStyle(.textLink)
            .font(.caption)
            .lineLimit(1)
    }
}

/// The notification's own buttons, which the phone presses.
struct PhoneButtons: View {
    let notification: PhoneNotification
    let device: DeviceViewModel

    var body: some View {
        ForEach(notification.actions, id: \.self) { title in
            ConfirmingButton {
                device.perform(title, on: notification)
            } label: { isDone in
                Text(title)
                    .opacity(isDone ? 0 : 1)
                    .overlay {
                        if isDone { Image(systemName: "checkmark").fontWeight(.bold) }
                    }
            }
            .help("\(title), on the phone")
            .accessibilityLabel(title)
        }
    }
}

/// The same in a menu.
struct PhoneMenuItems: View {
    let notification: PhoneNotification
    let device: DeviceViewModel

    var body: some View {
        ForEach(notification.actions, id: \.self) { title in
            Button(title) { device.perform(title, on: notification) }
        }
    }
}

/// Opens the notification's app in a window, when the phone's screen can be
/// reached and the app is one that can be opened.
struct OpenAppButton: View {
    let notification: PhoneNotification
    let deviceId: String

    var body: some View {
        if MirrorSettings.shared.isEnabled, let link = PhoneLinkCenter.shared.link(for: deviceId), let package = notification.package,
           let app = MirrorCenter.shared.catalog(for: link).app(package) {
            Button("Open App") { MirrorCenter.shared.open(.app(app), on: link) }
                .help("Open \(app.name) in a window")
        }
    }
}

/// A button that says for a moment that it did something, as nothing else on
/// the Mac tells.
struct ConfirmingButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: (_ isDone: Bool) -> Label
    @State private var isDone = false

    var body: some View {
        Button {
            action()
            isDone = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                isDone = false
            }
        } label: {
            label(isDone)
        }
    }
}

/// Copies a verification code.
struct CopyCodeButton: View {
    let code: String

    var body: some View {
        ConfirmingButton {
            NotificationPlugin.copyToPasteboard(code)
        } label: { isDone in
            Text(isDone ? "Copied" : "Copy Code \(code)")
                .monospacedDigit()
                .accessibilityLabel(isDone ? "Copied" : "Copy code \(code.map(String.init).joined(separator: " "))")
        }
    }
}

#if DEBUG
#Preview {
    NotificationsPane(device: .mockConnectedPhone())
        .frame(width: 640, height: 520)
}
#endif
