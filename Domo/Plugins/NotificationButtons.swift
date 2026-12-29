//
//  NotificationButtons.swift
//  Domo
//
//  The buttons under Domo's banners. Notification Center only shows the ones
//  of categories it was told about beforehand, and notifications from the phone
//  bring buttons of their own, so each set of buttons becomes a category.
//

import UserNotifications

/// What a banner offers for a notification of the phone, in this order.
struct NotificationButtons: Hashable {
    static let copyCode = "DOMO_COPY_CODE_ACTION"
    static let reply = "DOMO_REPLY_ACTION"
    static let dismiss = "DOMO_DISMISS_ACTION"
    /// Followed by the button's place among the phone's.
    private static let ofPhone = "DOMO_PHONE_ACTION_"

    var copiesCode: Bool
    var replies: Bool
    /// The titles of the notification's own buttons.
    var phone: [String]
    var dismisses: Bool

    init(for item: PhoneNotification) {
        copiesCode = item.code != nil
        replies = item.replyId != nil
        phone = item.actions
        dismisses = item.isDismissable
    }

    var isEmpty: Bool { !copiesCode && !replies && phone.isEmpty && !dismisses }

    /// The same buttons always go by the same name, so banners from before
    /// Domo's last start find theirs again.
    var name: String {
        "DOMO_BUTTONS\(copiesCode ? "+code" : "")\(replies ? "+reply" : "")\(dismisses ? "+dismiss" : "")"
            + phone.map { "|\($0.utf8.count):\($0)" }.joined()
    }

    var category: UNNotificationCategory {
        var actions: [UNNotificationAction] = []
        if copiesCode { actions.append(UNNotificationAction(identifier: Self.copyCode, title: "Copy Code", options: [])) }
        if replies {
            actions.append(UNTextInputNotificationAction(identifier: Self.reply, title: "Reply", options: [],
                                                         textInputButtonTitle: "Send", textInputPlaceholder: "Type a reply..."))
        }
        actions += phone.enumerated().map { UNNotificationAction(identifier: Self.ofPhone + String($0.offset), title: $0.element, options: []) }
        if dismisses { actions.append(UNNotificationAction(identifier: Self.dismiss, title: "Dismiss on Phone", options: [.destructive])) }
        return UNNotificationCategory(identifier: name, actions: actions, intentIdentifiers: [], options: [])
    }

    /// The title of the phone's button that was pressed in a banner; nil when
    /// it was one of Domo's.
    static func title(pressed identifier: String, among titles: [String]) -> String? {
        guard identifier.hasPrefix(ofPhone), let place = Int(identifier.dropFirst(ofPhone.count)), titles.indices.contains(place) else { return nil }
        return titles[place]
    }
}

/// Tells Notification Center about buttons before the first banner needs them.
final class NotificationCategories {
    /// Of those that notifications brought along. The banners of older ones
    /// are long gone.
    private static let limit = 40

    private let fixed: [UNNotificationCategory]
    /// The one used last is at the end.
    private var brought: [UNNotificationCategory] = []
    private var loading: Task<Void, Never>?

    init(fixed: [UNNotificationCategory]) {
        self.fixed = fixed
        loading = Task { [weak self] in await self?.load() }
    }

    /// Banners that are still in Notification Center since Domo ran the last
    /// time keep their buttons.
    private func load() async {
        let names = Set(fixed.map(\.identifier))
        let known = await UNUserNotificationCenter.current().notificationCategories()
        brought = Array(known.filter { !names.contains($0.identifier) }.prefix(Self.limit))
        tell()
    }

    private func tell() { UNUserNotificationCenter.current().setNotificationCategories(Set(fixed + brought)) }

    /// The category for these buttons, once Notification Center knows it.
    func category(for buttons: NotificationButtons) async -> String {
        guard !buttons.isEmpty else { return "" }
        await loading?.value
        let name = buttons.name
        if let place = brought.firstIndex(where: { $0.identifier == name }) {
            brought.append(brought.remove(at: place))
            return name
        }
        brought = Array((brought + [buttons.category]).suffix(Self.limit))
        tell()
        // It answers one thing after the other, so this came first.
        _ = await UNUserNotificationCenter.current().notificationCategories()
        return name
    }
}
