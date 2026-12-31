//
//  ADBMonitor.swift
//  Domo
//
//  Follows adb's list of devices for as long as the app runs. Starts adb once
//  its key is there, and again when it goes away.
//

import Foundation

nonisolated final class ADBMonitor: @unchecked Sendable {
    nonisolated enum Event: Sendable {
        /// Without its key, adb is a stranger to every phone.
        case devices([ADBDevice], isKeyless: Bool)
        /// It went away, and is started again.
        case starting
        /// adb isn't on this Mac.
        case noTool
        /// It is, but doesn't run.
        case noServer
    }

    private let client: ADBClient
    private let key: ADBKey
    private let onEvent: @Sendable (Event) -> Void
    private let condition = NSCondition()
    private var socket: ByteSocket?
    private var isStopped = false
    private var isWoken = false
    /// Held while the server is replaced.
    private let replacing = NSLock()
    /// The servers that were.
    private var replaced = Set<pid_t>()
    private var lastBlocked: Date?

    init(client: ADBClient, key: ADBKey = ADBKey(), onEvent: @escaping @Sendable (Event) -> Void) {
        self.client = client
        self.key = key
        self.onEvent = onEvent
    }

    func start() { Background.thread("adb.devices") { [self] in follow() } }

    func stop() {
        condition.withLock {
            isStopped = true
            socket?.close()
            condition.signal()
        }
    }

    private func opened(_ new: ByteSocket) {
        condition.withLock {
            socket = new
            if isStopped { new.close() }
        }
    }

    /// Tries again now, such as after adb was installed.
    func retry() {
        condition.withLock {
            isWoken = true
            condition.signal()
        }
    }

    private var isActive: Bool { condition.withLock { !isStopped } }

    /// If the server came up without its key, and that's there by now, another
    /// server takes its place. Blocking.
    @discardableResult
    func replaceServer() -> Bool {
        replacing.withLock {
            guard key.isThere, ADBTool.path != nil, let server = key.keylessServer(for: client), replaced.insert(server).inserted else { return false }
            DomoLog("[ADB] Replacing the adb server, which came up without its key")
            condition.withLock { isWoken = true }
            client.stopServer()
            try? ADBTool.startServer(for: client)
            return true
        }
    }

    /// macOS lets a server into the local network on behalf of the app that
    /// started it. One that outlives that app, such as Domo before an update,
    /// only gets as far as the router. The next one belongs to this Domo.
    /// Blocking. For when Domo itself reaches a phone that adb has no route to.
    func replaceBlockedServer(now: Date = Date()) -> Bool {
        replacing.withLock {
            // If that doesn't help, it isn't tried all the time.
            guard ADBTool.path != nil, lastBlocked.map({ now.timeIntervalSince($0) > 600 }) != false else { return false }
            lastBlocked = now
            DomoLog("[ADB] Replacing the adb server, which macOS keeps out of the local network")
            condition.withLock { isWoken = true }
            client.stopServer()
            try? ADBTool.startServer(for: client)
            return true
        }
    }

    static func isBlocked(_ error: Error) -> Bool {
        guard case ADBFailure.refused(let reason)? = error as? ADBFailure else { return false }
        return reason.localizedCaseInsensitiveContains("no route to host")
    }

    /// How often a server without its key was replaced. Waits while it's being done.
    var replacements: Int { replacing.withLock { replaced.count } }

    private func follow() {
        waitForKey()
        var pause = 1.0
        while isActive {
            do {
                replaceServer()
                try ADBTool.startServer(for: client)
                try client.trackDevices(onOpen: opened) { devices in
                    pause = 1
                    guard isActive else { return }
                    let isRefused = devices.contains { $0.state == .unauthorized }
                    // The list goes away with the server.
                    if isRefused, replaceServer() { return }
                    onEvent(.devices(devices, isKeyless: isRefused && key.keylessServer(for: client) != nil))
                }
            } catch {
                guard isActive else { return }
                switch error {
                case ADBFailure.noServer: onEvent(ADBTool.path == nil ? .noTool : .noServer)
                default: onEvent(.starting)
                }
            }
            rest(pause)
            pause = min(pause * 1.7, 15)
        }
    }

    private func rest(_ seconds: Double) {
        condition.withLock {
            if !isWoken, !isStopped { _ = condition.wait(until: Date().addingTimeInterval(seconds)) }
            isWoken = false
        }
    }

    /// A server that has read the key doesn't need it any more. Any other isn't
    /// worth much, whoever started it.
    private func waitForKey() {
        let end = Date().addingTimeInterval(key.patience)
        var isFirst = true
        while isActive, Date() < end, key.isOnItsWay, !client.isServerRunning || key.keylessServer(for: client) != nil {
            if isFirst { DomoLog("[ADB] Waiting for adb's key, which should be in \(key.folder)") }
            isFirst = false
            rest(1)
        }
    }
}

/// Has the phone echo a line every other second. adb can take minutes to
/// notice that a phone left the network; this takes seconds, and shows how
/// quick the connection is.
nonisolated final class Heartbeat: @unchecked Sendable {
    let serial: String
    private let client: ADBClient
    private let patience: TimeInterval
    private let condition = NSCondition()
    private var shell: ShellStream?
    private var isStopped = false
    private var isWoken = false

    init(serial: String, patience: TimeInterval, client: ADBClient) {
        self.serial = serial
        self.patience = patience
        self.client = client
    }

    func start(onBeat: @escaping @Sendable (TimeInterval) -> Void, onLost: @escaping @Sendable () -> Void) {
        Background.thread("heartbeat") { [self] in
            try? listen(onBeat)
            if condition.withLock({ !isStopped }) { onLost() }
            shell?.close()
        }
    }

    func stop() {
        condition.withLock {
            isStopped = true
            condition.signal()
        }
    }

    /// Checks now rather than at the next beat.
    func check() {
        condition.withLock {
            isWoken = true
            condition.signal()
        }
    }

    private func listen(_ onBeat: (TimeInterval) -> Void) throws {
        let shell = ShellStream(try client.open("shell,v2,raw:cat", on: serial, timeout: patience))
        self.shell = shell
        shell.socket.setReadTimeout(patience)
        while condition.withLock({ !isStopped }) {
            let start = DispatchTime.now().uptimeNanoseconds
            try shell.write("\n")
            guard case .output? = try shell.next() else { return }
            onBeat(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9)
            condition.withLock {
                if !isWoken, !isStopped { _ = condition.wait(until: Date().addingTimeInterval(2)) }
                isWoken = false
            }
        }
    }
}
