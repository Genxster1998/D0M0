//
//  DockIcons.swift
//  Domo
//
//  A phone's windows are in the Dock with icons of their own, and ⌘Tab goes to
//  them like to other apps. Behind each icon is a small app that does nothing
//  but that: it tells Domo when it's clicked, and ends with its window.
//

import AppKit
import Observation

final class DockIcons: NSObject {
    static let shared = DockIcons()

    private final class Stand {
        let controller: MirrorWindowController
        let app: DockApp
        var running: NSRunningApplication?
        var isGone = false

        init(controller: MirrorWindowController, app: DockApp) {
            self.controller = controller
            self.app = app
        }
    }

    private var stands: [Stand] = []
    private let settings: MirrorSettings
    private var isListening = false

    init(settings: MirrorSettings = .shared) { self.settings = settings }

    /// From when Domo starts, to know what was in front before.
    func start() {
        guard !isListening else { return }
        isListening = true
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(wasCalled), name: Notification.Name("com.genx.domo.Dock"),
                                                            object: "\(getpid())", suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appCame), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(windowCame), name: NSWindow.didBecomeKeyNotification, object: nil)
        watchSetting()
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        stands.forEach(end)
        stands = []
        isListening = false
    }

    private func watchSetting() {
        withObservationTracking { _ = settings.hasDockIcons } onChange: { [weak self] in
            Background.main { [weak self] in
                guard let self, isListening else { return }
                stands.forEach(end)
                stands = []
                if settings.hasDockIcons { MirrorCenter.shared.windows.forEach(windowOpened) }
                watchSetting()
            }
        }
    }

    // MARK: - Icons

    /// The apps behind the icons that are there.
    var running: [NSRunningApplication] { stands.compactMap(\.running) }

    func windowOpened(_ controller: MirrorWindowController) {
        guard settings.hasDockIcons, !stands.contains(where: { $0.controller === controller }) else { return }
        let session = controller.session
        let stand = Stand(controller: controller, app: DockApp(phone: session.link.id, package: session.content.app?.package, name: session.title))
        stands.append(stand)
        let subject = Self.subject(for: session)
        Task {
            do {
                let app = stand.app
                let place = try await Background.run { try app.make(showing: DockArt.icns(of: subject) ?? Data()) }
                guard !stand.isGone else { return }
                stand.running = try await Self.launch(place)
                if stand.isGone { end(stand) }
            } catch {
                DomoLog("[Dock] No icon for a window: \(error.localizedDescription)")
            }
        }
    }

    func windowClosed(_ controller: MirrorWindowController) {
        recent.removeAll { $0 == .window(ObjectIdentifier(controller.window)) }
        guard let index = stands.firstIndex(where: { $0.controller === controller }) else { return }
        end(stands.remove(at: index))
    }

    private func end(_ stand: Stand) {
        stand.isGone = true
        // It has nothing to save, and asking nicely would have it ask back.
        stand.running?.forceTerminate()
        stand.running = nil
    }

    private static func subject(for session: MirrorSession) -> DockArt.Subject {
        guard let app = session.content.app else { return .phone }
        if let icon = MirrorCenter.shared.catalog(for: session.link).picture(for: app.package) { return .icon(icon) }
        return .letter(app.name.prefix(1).uppercased(), hue: AppIcon.hue(for: app))
    }

    /// Without taking the front from the window it's for. One that runs already
    /// is just returned.
    static func launch(_ app: URL) async throws -> NSRunningApplication {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = ["-DomoPid", "\(getpid())"]
        return try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    // MARK: - Clicks

    @objc private func wasCalled(_ notification: Notification) {
        guard let info = notification.userInfo as? [String: String], let address = info["window"] else { return }
        let stand = stands.first { $0.app.window.absoluteString == address }
        switch info["wish"] {
        case "front":
            guard let stand else {
                // Its window is gone, and it's about to follow.
                if let url = URL(string: address) { DomoLink(url)?.follow() }
                return
            }
            if info["switch"] == "yes", let other = placeBehind(stand.controller.window) {
                go(to: other, from: info["pid"] ?? "")
            } else {
                MirrorCenter.shared.show(stand.controller)
            }
        case "close": stand?.controller.window.close()
        default: break
        }
    }

    // MARK: - What was in front

    nonisolated enum Place: Hashable { case app(pid_t), window(ObjectIdentifier) }
    /// The newest first.
    private(set) var recent: [Place] = []

    private func came(_ place: Place) {
        recent.removeAll { $0 == place }
        recent.insert(place, at: 0)
        if recent.count > 30 { recent.removeLast() }
    }

    @objc private func appCame(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if app.processIdentifier == getpid() {
            if let window = NSApp.keyWindow, AppPresence.counts(window) { came(.window(ObjectIdentifier(window))) }
        } else if app.bundleIdentifier?.hasPrefix(DockApp.kind) != true {
            came(.app(app.processIdentifier))
        }
    }

    @objc private func windowCame(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, AppPresence.counts(window) else { return }
        came(.window(ObjectIdentifier(window)))
    }

    /// Whoever presses ⌘Tab in a phone's window would get to its icon, which
    /// leads right back to it. They mean what they had in front before.
    private func placeBehind(_ window: NSWindow) -> Place? {
        guard window.isVisible, !window.isMiniaturized else { return nil }
        return Self.place(behind: .window(ObjectIdentifier(window)), in: recent) { place in
            switch place {
            case .app(let pid): NSRunningApplication(processIdentifier: pid).map { !$0.isTerminated && $0.activationPolicy == .regular } ?? false
            case .window(let id): NSApp.windows.contains { ObjectIdentifier($0) == id && $0.isVisible }
            }
        }
    }

    /// Nil when the place wasn't in front.
    nonisolated static func place(behind place: Place, in recent: [Place], isThere: (Place) -> Bool) -> Place? {
        recent.first == place ? recent.dropFirst().first(where: isThere) : nil
    }

    private func go(to place: Place, from icon: String) {
        switch place {
        case .app(let pid):
            // The icon's app has the front, and only it can pass that on.
            DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.genx.domo.Dock.leave"), object: icon,
                                                                         userInfo: ["pid": "\(pid)"], deliverImmediately: true)
        case .window(let id):
            NSApp.activate()
            NSApp.windows.first { ObjectIdentifier($0) == id }?.makeKeyAndOrderFront(nil)
        }
    }
}
