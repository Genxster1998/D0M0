//
//  NotificationPlugin.swift
//  Domo
//

import AppKit
import Combine
import UserNotifications

/// A notification currently showing on the phone, mirrored for the in-app list.
public struct PhoneNotification: Identifiable, Hashable, Sendable {
    public let id: String
    public let deviceId: String
    public let appName: String
    public let title: String
    public let text: String
    public let date: Date
    /// Present when the phone accepts an inline reply (messaging apps).
    public let replyId: String?
    public let isDismissable: Bool
    /// The titles of its own buttons, such as "Mark as read". One that takes a
    /// typed reply isn't among them; that's what `replyId` is for.
    public var actions: [String] = []
    /// A one-time verification code found in the title or text.
    public var code: String? = nil
    /// Artwork supplied by the phone; it may be a contact photo rather than an app logo.
    public var imageData: Data? = nil {
        didSet { imageIsGlyph = isGlyph }
    }
    /// The artwork is the app's flat status-bar icon rather than a picture.
    public private(set) var imageIsGlyph = false
    /// Domo for Android tells what the artwork is. Others leave it to a guess.
    nonisolated enum ImageKind: String, Sendable { case picture, app, symbol }
    var imageKind: ImageKind? {
        didSet { imageIsGlyph = isGlyph }
    }
    /// The same for what KDE Connect doesn't tell: the app, more text, how far
    /// something has got (from 0 to 1), and the photo inside.
    var packageName: String?
    var detail: String?
    var progress: Double?
    var photo: Data?

    private var isGlyph: Bool {
        if let imageKind { return imageKind == .symbol }
        return imageData.map(NotificationImages.isGlyph) ?? false
    }

    public init(id: String, deviceId: String, appName: String, title: String, text: String, date: Date,
                replyId: String?, isDismissable: Bool, code: String? = nil, imageData: Data? = nil, actions: [String] = []) {
        self.id = id
        self.deviceId = deviceId
        self.appName = appName
        self.title = title
        self.text = text
        self.date = date
        self.replyId = replyId
        self.isDismissable = isDismissable
        self.actions = actions
        self.code = code
        self.imageData = imageData
        self.imageIsGlyph = isGlyph
    }
}

public final class NotificationPlugin: NSObject, ObservableObject, DomoPlugin, UNUserNotificationCenterDelegate, @unchecked Sendable {
    /// Active phone notifications per device, newest first.
    @Published public private(set) var notifications: [String: [PhoneNotification]] = [:]

    /// The photo that a notification shows when it's opened up on the phone.
    nonisolated static let pictureType = "kdeconnect.domo.notification.picture"

    public let supportedPacketTypes = [
        "kdeconnect.notification",
        NotificationPlugin.pictureType,
        "kdeconnect.notification.request",
        "kdeconnect.notification.reply"
    ]

    private let images = NotificationImages()
    private var imageTracker = NotificationImageTracker()
    private let categories = NotificationCategories(fixed: [NotificationPlugin.pairCategory] + TelephonyPlugin.categories)

    private var activeConnections: [String: DeviceConnection] = [:]

    public override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        requestPermission()
    }

    private func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            DomoLog("[NotificationPlugin] Notification authorization granted: \(granted)\(error != nil ? ", error: \(error!)" : "")")
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DomoLog("[NotificationPlugin] Current notification authorization status: \(settings.authorizationStatus.rawValue) (0=notDetermined, 1=denied, 2=authorized, 3=provisional)")
        }
    }

    private static var pairCategory: UNNotificationCategory {
        UNNotificationCategory(
            identifier: "DOMO_PAIR_REQUEST_CATEGORY",
            actions: [
                UNNotificationAction(identifier: "DOMO_PAIR_ACCEPT_ACTION", title: "Accept", options: [.foreground]),
                UNNotificationAction(identifier: "DOMO_PAIR_REJECT_ACTION", title: "Reject", options: [.destructive])
            ],
            intentIdentifiers: [],
            options: []
        )
    }

    public func onConnected(connection: DeviceConnection) {
        guard let deviceId = connection.peerDeviceInfo?.deviceId,
              let paired = TrustStore.shared.pairedDevice(for: deviceId),
              paired.isNotificationSyncEnabled else {
            return
        }
        activeConnections[deviceId] = connection

        // Request active notifications from remote phone
        let requestPacket = NetworkPacket(
            type: "kdeconnect.notification.request",
            body: ["request": true]
        )
        connection.send(packet: requestPacket)
    }

    public func onDisconnected(connection: DeviceConnection) {
        if let deviceId = connection.peerDeviceInfo?.deviceId {
            if activeConnections[deviceId] === connection {
                activeConnections.removeValue(forKey: deviceId)
                imageTracker.removeDevice(deviceId)
                images.removeAll()
                // The phone re-sends everything it is still showing on reconnect.
                notifications[deviceId] = nil
            }
        }
    }

    // MARK: - Actions

    /// Sends an inline reply for a notification that offered one.
    public func reply(to notification: PhoneNotification, text: String) {
        guard let replyId = notification.replyId,
              let connection = activeConnections[notification.deviceId] else { return }
        connection.send(packet: NetworkPacket(
            type: "kdeconnect.notification.reply",
            body: ["requestReplyId": replyId, "message": text]
        ))
        DomoLog("[NotificationPlugin] Sent notification reply to \(notification.deviceId)")
    }

    /// Asks the phone to dismiss a notification; the phone confirms with a cancel packet.
    public func dismiss(_ notification: PhoneNotification) {
        if let connection = activeConnections[notification.deviceId] {
            connection.send(packet: NetworkPacket(
                type: "kdeconnect.notification.request",
                body: ["cancel": notification.id]
            ))
        }
        removeLocally(id: notification.id, deviceId: notification.deviceId)
    }

    /// Presses one of the notification's own buttons on the phone.
    public func perform(_ action: String, on notification: PhoneNotification) {
        press(action, id: notification.id, deviceId: notification.deviceId)
    }

    private func press(_ action: String, id: String, deviceId: String) {
        guard let connection = activeConnections[deviceId] else { return }
        // The phone looks for a button with exactly this title.
        connection.send(packet: NetworkPacket(type: "kdeconnect.notification.action", body: ["key": id, "action": action]))
        DomoLog("[NotificationPlugin] Pressed a notification's button on \(deviceId)")
    }

    /// The titles as they came. Of two with the same one, the phone presses the
    /// first.
    static func actions(in packet: NetworkPacket) -> [String] {
        var known = Set<String>()
        return Array(packet.stringArray(for: "actions")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && known.insert($0).inserted }
            .prefix(5))
    }

    /// Puts a verification code on the clipboard.
    public static func copyToPasteboard(_ code: String) {
        DispatchQueue.main.async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
        }
    }

    private func removeLocally(id: String, deviceId: String) {
        imageTracker.remove(.init(deviceId: deviceId, notificationId: id))
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.identifier(deviceId: deviceId, id: id)])
        notifications[deviceId]?.removeAll { $0.id == id }
    }

    public func handlePacket(connection: DeviceConnection, packet: NetworkPacket) {
        guard packet.type == "kdeconnect.notification" else { return }

        guard let deviceId = connection.peerDeviceInfo?.deviceId,
              let paired = TrustStore.shared.pairedDevice(for: deviceId),
              paired.isNotificationSyncEnabled else {
            return
        }

        let isCancel = packet.bool(for: "isCancel")
        guard let notifId = packet.string(for: "id") else { return }

        if isCancel {
            removeLocally(id: notifId, deviceId: deviceId)
            return
        }

        let appName = packet.string(for: "appName") ?? "Notification"
        let title = packet.string(for: "title") ?? ""
        let text = packet.string(for: "text") ?? (packet.string(for: "ticker") ?? "")
        let silent = packet.bool(for: "silent")
        let replyId = packet.string(for: "requestReplyId").flatMap { $0.isEmpty ? nil : $0 }
        let timeMillis = packet.int64(for: "time")

        var item = PhoneNotification(
            id: notifId,
            deviceId: deviceId,
            appName: appName,
            title: title,
            text: text,
            date: timeMillis > 0 ? Date(timeIntervalSince1970: TimeInterval(timeMillis) / 1000) : Date(),
            replyId: replyId,
            isDismissable: packet.bool(for: "isClearable", default: true),
            code: OneTimeCode.find(title: title, text: text, from: .init(told: packet.string(for: "appKind"), package: packet.string(for: "package"), appName: appName)),
            imageData: images.image(deviceId: deviceId, hash: packet.string(for: "payloadHash")),
            actions: Self.actions(in: packet)
        )
        item.imageKind = packet.string(for: "iconKind").flatMap(PhoneNotification.ImageKind.init)
        item.packageName = packet.string(for: "package")
        item.detail = packet.string(for: "subText").flatMap { $0.isEmpty ? nil : $0 }
        item.progress = packet.body["progress"] == nil ? nil : min(max(packet.double(for: "progress"), 0), 1)
        // An update of the same one comes with its own photo, a moment later.
        let earlier = notifications[deviceId]?.first { $0.id == notifId }
        item.photo = earlier?.photo
        var list = notifications[deviceId] ?? []
        list.removeAll { $0.id == notifId }
        list.insert(item, at: 0)
        list.sort { $0.date > $1.date }
        notifications[deviceId] = list

        let key = NotificationImageTracker.Key(deviceId: deviceId, notificationId: notifId)
        let suppressNativeDuplicate = NativeNotificationFilter.shouldSuppress(item)
        let waitForImage = !silent && !suppressNativeDuplicate && item.imageData == nil && Self.expectsImage(packet)
        let token = imageTracker.begin(key, packetId: packet.id, hash: packet.string(for: "payloadHash"), waiting: waitForImage)

        // Silent initial sync still populates the list and image cache.
        // Also keep mirrored WhatsApp items without duplicating native alerts.
        if silent || suppressNativeDuplicate { return }

        // An update of the same one mustn't replace what was copied since.
        if let code = item.code, code != earlier?.code, UserDefaults.standard.bool(forKey: OneTimeCode.autoCopyKey) {
            Self.copyToPasteboard(code)
            DomoLog("[NotificationPlugin] Copied a verification code from \(appName)")
        }

        if waitForImage {
            // Never hold up an alert for a slow/broken image transfer. A late
            // image enriches the in-app list without posting a second banner.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.finishWaiting(key, token: token)
            }
        } else {
            post(item)
        }
    }

    static func expectsImage(_ packet: NetworkPacket) -> Bool {
        guard let size = packet.payloadSize, size > 0,
              size <= NotificationImages.maximumPayloadSize,
              let rawPort = packet.payloadTransferInfo?["port"]?.value else { return false }
        let port: Int?
        switch rawPort {
        case let value as Int: port = value
        case let value as Int64: port = Int(exactly: value)
        case let value as String: port = Int(value)
        default: port = nil
        }
        return port.map { (1...65535).contains($0) } ?? false
    }

    /// Smaller, and only if it's a picture at all.
    private func takePhoto(from file: URL, for id: String, on deviceId: String) {
        guard let index = notifications[deviceId]?.firstIndex(where: { $0.id == id }), let photo = NotificationImages.photo(at: file) else { return }
        notifications[deviceId]?[index].photo = photo
    }

    public func handlePayload(connection: DeviceConnection, packet: NetworkPacket, fileURL: URL) {
        if packet.type == Self.pictureType, let deviceId = connection.peerDeviceInfo?.deviceId, activeConnections[deviceId] === connection,
           let id = packet.string(for: "id") {
            takePhoto(from: fileURL, for: id, on: deviceId)
            return
        }
        guard packet.type == "kdeconnect.notification",
              let deviceId = connection.peerDeviceInfo?.deviceId,
              activeConnections[deviceId] === connection,
              TrustStore.shared.pairedDevice(for: deviceId)?.isNotificationSyncEnabled == true,
              let id = packet.string(for: "id") else { return }
        let key = NotificationImageTracker.Key(deviceId: deviceId, notificationId: id)
        guard let token = imageTracker.token(for: key, packetId: packet.id, hash: packet.string(for: "payloadHash")) else { return }
        if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > 0, size <= NotificationImages.maximumPayloadSize,
           let data = try? Data(contentsOf: fileURL),
           let png = images.store(data, deviceId: deviceId, hash: packet.string(for: "payloadHash")),
           let index = notifications[deviceId]?.firstIndex(where: { $0.id == id }) {
            notifications[deviceId]?[index].imageData = png
        }
        finishWaiting(key, token: token)
    }

    public func handlePayloadFailure(connection: DeviceConnection, packet: NetworkPacket, error: Error) {
        guard packet.type == "kdeconnect.notification", let deviceId = connection.peerDeviceInfo?.deviceId,
              activeConnections[deviceId] === connection,
              let id = packet.string(for: "id") else { return }
        let key = NotificationImageTracker.Key(deviceId: deviceId, notificationId: id)
        if let token = imageTracker.token(for: key, packetId: packet.id) {
            finishWaiting(key, token: token)
        }
    }

    private func finishWaiting(_ key: NotificationImageTracker.Key, token: UUID) {
        guard imageTracker.takeWaiting(key, token: token),
              TrustStore.shared.pairedDevice(for: key.deviceId)?.isNotificationSyncEnabled == true,
              let item = notifications[key.deviceId]?.first(where: { $0.id == key.notificationId }) else { return }
        post(item)
    }

    // Device IDs scope both image revisions and Notification Center identifiers.
    static func identifier(deviceId: String, id: String) -> String {
        "android:\(deviceId.utf8.count):\(deviceId)\(id)"
    }

    private func post(_ item: PhoneNotification) {
        // Recheck after an image wait: WhatsApp may have launched meanwhile.
        guard !NativeNotificationFilter.shouldSuppress(item) else { return }
        guard !QuietSync.mutes(DomoService.shared.quickTilesPlugin.states[item.deviceId]) else { return }
        let content = UNMutableNotificationContent()
        content.title = item.title.isEmpty ? item.appName : "\(item.appName): \(item.title)"
        content.body = item.text
        content.sound = .default
        content.userInfo = [
            "deviceId": item.deviceId,
            "notifId": item.id,
            "appName": item.appName,
            "package": item.package ?? "",
            "replyId": item.replyId ?? "",
            "code": item.code ?? "",
            "actions": item.actions
        ]
        if let code = item.code {
            content.subtitle = UserDefaults.standard.bool(forKey: OneTimeCode.autoCopyKey)
                ? "Code \(code) copied"
                : "Code \(code)"
        }

        let picture = NotificationImages.banner(picture: item.imageData, kind: item.imageKind ?? (item.imageIsGlyph ? .symbol : .picture)) { item.appPicture.flatMap(NotificationImages.png) }
        let prepared = picture.flatMap { NotificationImages.attachment($0) }
        if let prepared { content.attachments = [prepared.attachment] }

        let identifier = Self.identifier(deviceId: item.deviceId, id: item.id)
        let key = NotificationImageTracker.Key(deviceId: item.deviceId, notificationId: item.id)
        let token = imageTracker.currentToken(for: key)
        Task { @MainActor [weak self] in
            // Keep the source until scheduling has finished: the system moves
            // the file when adding the request, not when creating the attachment.
            defer { prepared?.removeSource() }
            content.categoryIdentifier = await self?.categories.category(for: NotificationButtons(for: item)) ?? ""
            guard let self, self.imageTracker.currentToken(for: key) == token,
                  self.notifications[item.deviceId]?.contains(where: { $0.id == item.id }) == true,
                  TrustStore.shared.pairedDevice(for: item.deviceId)?.isNotificationSyncEnabled == true,
                  !NativeNotificationFilter.shouldSuppress(item) else { return }
            do {
                try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                DomoLog("[NotificationPlugin] Failed to display notification: \(error)")
                guard prepared != nil, self.imageTracker.currentToken(for: key) == token,
                      self.notifications[item.deviceId]?.contains(where: { $0.id == item.id }) == true,
                      TrustStore.shared.pairedDevice(for: item.deviceId)?.isNotificationSyncEnabled == true,
                      !NativeNotificationFilter.shouldSuppress(item) else { return }
                // A rejected attachment must not suppress the text notification.
                content.attachments = []
                let fallback = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                do {
                    try await UNUserNotificationCenter.current().add(fallback)
                } catch {
                    DomoLog("[NotificationPlugin] Text fallback failed: \(error)")
                }
            }
        }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == "DOMO_PAIR_ACCEPT_ACTION" {
            let info = response.notification.request.content.userInfo
            let deviceId = info["deviceId"] as? String ?? ""
            let fingerprint = info["fingerprint"] as? String
            DispatchQueue.main.async {
                DomoService.shared.acceptIncomingPairRequest(deviceId: deviceId, fingerprint: fingerprint)
            }
            completionHandler()
            return
        } else if response.actionIdentifier == "DOMO_PAIR_REJECT_ACTION" {
            DispatchQueue.main.async {
                DomoService.shared.rejectIncomingPairRequest()
            }
            completionHandler()
            return
        }

        let userInfo = response.notification.request.content.userInfo
        if response.actionIdentifier == TelephonyPlugin.muteAction {
            if let deviceId = userInfo["deviceId"] as? String {
                TelephonyPlugin.muteRinger(deviceId: deviceId)
            }
            completionHandler()
            return
        }
        if let order = CallControl.Order(rawValue: response.actionIdentifier) {
            Task {
                if let deviceId = userInfo["deviceId"] as? String { await CallControl.send(order, to: deviceId) }
                completionHandler()
            }
            return
        }

        // Copying needs no connection: the code is in the notification.
        if response.actionIdentifier == NotificationButtons.copyCode {
            if let code = userInfo["code"] as? String, !code.isEmpty {
                Self.copyToPasteboard(code)
            }
            completionHandler()
            return
        }

        // A received file, or a recording.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let path = userInfo["filePath"] as? String, !path.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            completionHandler()
            return
        }

        // Opening the Mac app is a local action, so it also works if the
        // phone has disconnected since this notification was delivered.
        if let id = userInfo["notifId"] as? String,
           let bundleIdentifier = NativeNotificationFilter.applicationForDefaultAction(
               response.actionIdentifier,
               appName: userInfo["appName"] as? String ?? "",
               notificationId: id
           ), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            DispatchQueue.main.async {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                    if let error { DomoLog("[NotificationPlugin] Could not open native WhatsApp: \(error)") }
                    completionHandler()
                }
            }
            return
        }

        // The phone's app in a window of its own. Mirroring has its own
        // connection, so this doesn't need KDE Connect's either.
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, userInfo["notifId"] is String,
           let deviceId = userInfo["deviceId"] as? String {
            let package = userInfo["package"] as? String
            DispatchQueue.main.async {
                if !MirrorCenter.shared.open(package: package, of: deviceId) {
                    if let device = DomoAppModel.shared.connectedDevices.first(where: { $0.id == deviceId }) { DomoAppModel.shared.select(device) }
                    DomoWindows.openMain(at: .notifications)
                }
                completionHandler()
            }
            return
        }

        guard let deviceId = userInfo["deviceId"] as? String,
              let connection = activeConnections[deviceId] else {
            completionHandler()
            return
        }

        if let textResponse = response as? UNTextInputNotificationResponse,
           let replyId = userInfo["replyId"] as? String, !replyId.isEmpty {
            let replyText = textResponse.userText
            let replyPacket = NetworkPacket(
                type: "kdeconnect.notification.reply",
                body: [
                    "requestReplyId": replyId,
                    "message": replyText
                ]
            )
            connection.send(packet: replyPacket)
            DomoLog("[NotificationPlugin] Sent notification reply to \(deviceId)")
        } else if let notifId = userInfo["notifId"] as? String,
                  let action = NotificationButtons.title(pressed: response.actionIdentifier, among: userInfo["actions"] as? [String] ?? []) {
            press(action, id: notifId, deviceId: deviceId)
        } else if response.actionIdentifier == NotificationButtons.dismiss {
            if let notifId = userInfo["notifId"] as? String {
                let dismissPacket = NetworkPacket(
                    type: "kdeconnect.notification.request",
                    body: ["cancel": notifId]
                )
                connection.send(packet: dismissPacket)
                removeLocally(id: notifId, deviceId: deviceId)
                DomoLog("[NotificationPlugin] Sent dismiss request to \(deviceId)")
            }
        }

        completionHandler()
    }
}
