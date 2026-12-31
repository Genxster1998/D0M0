//
//  FakePhone.swift
//  DomoTests
//
//  The adb server and a phone behind it, on a port of this Mac: enough of both
//  to run the real client against, and to take the connection away from it.
//

import Darwin
import Foundation
@testable import Domo

final class FakePhone: @unchecked Sendable {
    private let listener: Int32
    let port: UInt16

    private let lock = NSRecursiveLock()
    /// adb's view: serials and their state.
    private var devices: [(serial: String, details: String)] = []
    private var trackers: [ByteSocket] = []
    private var connections: [(serial: String, socket: ByteSocket)] = []
    private var servers: [Server] = []
    private var hasHelper = false, hasIconProgram = false
    private var nextDisplay = 2
    private var nextTask = 100
    private var videos: [String: SampleVideo] = [:]
    private var scene: SampleVideo?

    // What the tests look at.
    private var requestLog: [String] = []
    private var messageLog: [Data] = []
    private var stackList: [(id: Int, display: Int, package: String)] = []
    /// Ports of the phone that lead to this Mac, by their number.
    private var reversed: [UInt16: PortRelay] = [:]

    /// Awake for Android, which knows nothing of a screen that was turned off
    /// behind its back.
    private var awake = true, lit = true
    private var wokeAt = Date(timeIntervalSinceNow: -3600), sleptAt = Date(timeIntervalSinceNow: -7200)
    private var sleepReason = "timeout"
    private var wakeNumber = 1000
    private var screenLogs: [ByteSocket] = []
    private var buttonListeners: [ByteSocket] = []

    // What the tests set.
    /// Where the phone's own ports are really found. Others are the same here.
    var ports: [UInt16: UInt16] = [:]
    /// The addresses `adb connect` works with.
    var reachable: Set<String> = []
    /// macOS keeps the server out of the local network.
    var isBlocked = false
    /// adb's server came up without its key, and no phone lets it in.
    var isKeyless = false
    /// Runs as long as that server does.
    var serverProcess: Process?
    /// Swallows heartbeats, as a phone that left the Wi-Fi does.
    var isSilent = false
    var hasRoot = false
    /// Its servers run, and never send a picture.
    var isBlank = false
    var makeVideo: (Int, Int) throws -> SampleVideo = { try SampleVideo(width: $0, height: $1, count: 3) }
    /// Its PIN, as long as it's locked.
    var pin: String?
    /// What was typed on its lock screen.
    var typed: [String] = []
    /// What it says to commands with something in them.
    var answers: [(part: String, answer: String)] = []
    /// What the program for names and icons says.
    var appIcons = Data()
    /// What it finds when it's asked to do something about a call.
    var callAnswers: [CallControl.Order: String] = [:]
    var facts = """
    @@serial
    A1B2C3D4E5F
    @@name
    Test Phone
    @@model
    Test Phone
    @@android
    36
    @@size
    Physical size: 1080x2400
    @@density
    Physical density: 420
    @@addresses
    24: wlan0    inet 192.168.1.20/24 brd 192.168.1.255 scope global wlan0
    31: tun0    inet 100.90.1.2/32 scope global tun0
    """

    var requests: [String] { lock.withLock { requestLog } }
    /// Control messages of one type, without the type.
    func messages(_ type: UInt8) -> [Data] { lock.withLock { messageLog.filter { $0[0] == type }.map { Data($0.dropFirst()) } } }
    /// The phone's open apps and the displays they are on.
    var stacks: [(id: Int, display: Int, package: String)] { lock.withLock { stackList } }
    var runningServers: Int { lock.withLock { servers.count } }
    var reversedPorts: Set<UInt16> { lock.withLock { Set(reversed.keys) } }
    func options(ofServer index: Int) -> [String: String] { lock.withLock { servers[index].options } }
    /// The options of the server that was started last.
    var newestOptions: [String: String]? { lock.withLock { servers.last?.options } }
    /// The options of the server that shows apps, and of the one that only
    /// keeps the phone awake.
    var appOptions: [String: String]? { lock.withLock { servers.first { $0.display > 0 }?.options } }
    var helperOptions: [String: String]? { lock.withLock { servers.first { $0.options["video"] == "false" }?.options } }
    var isAwake: Bool { lock.withLock { awake } }
    /// Its own screen shows something.
    var isLit: Bool { lock.withLock { lit } }

    private final class Server {
        let id: String
        let serial: String
        let options: [String: String]
        let shell: ByteSocket
        var display = 0
        var width: Int, height: Int
        var video: ByteSocket?, audio: ByteSocket?, control: ByteSocket?
        /// Its display is off, and so nothing was sent yet.
        var isWaiting = false
        /// It turned the phone's screen off last.
        var isDark = false
        /// Shows what the camera sees, picture after picture.
        var isCamera: Bool { options["video_source"] == "camera" }
        let start = Date()

        init(id: String, serial: String, options: [String: String], shell: ByteSocket) {
            self.id = id
            self.serial = serial
            self.options = options
            self.shell = shell
            let size = (options["new_display"] ?? (options["video_source"] == "camera" ? "1280x960" : "360x800")).split(separator: "/")[0].split(separator: "x").compactMap { Int($0) }
            (width, height) = (size[0], size[1])
        }
    }

    init() {
        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        self.listener = listener
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                _ = Darwin.bind(listener, $0, length)
                _ = getsockname(listener, $0, &length)
            }
        }
        Darwin.listen(listener, 32)
        port = UInt16(bigEndian: address.sin_port)
        let thread = Thread { [self] in
            while case let descriptor = Darwin.accept(listener, nil, nil), descriptor >= 0 {
                let socket = ByteSocket(adopting: descriptor)
                Thread { [self] in serve(socket) }.start()
            }
        }
        thread.start()
    }

    var client: ADBClient { ADBClient(port: port) }

    /// Ends everything, adb included.
    func shutDown() {
        lock.withLock {
            Darwin.shutdown(listener, SHUT_RDWR)
            Darwin.close(listener)
            (trackers + connections.map(\.socket)).forEach { $0.close() }
            reversed.removeAll()
        }
    }

    // MARK: - Cables and networks

    func plugIn(_ serial: String, usb: Bool = false, state: String = "device") {
        lock.withLock {
            devices.removeAll { $0.serial == serial }
            devices.append((serial, "\(state) \(usb ? "usb:1-1 " : "")product:x model:Test_Phone device:x"))
            announce()
        }
    }

    /// The connection is gone, and with it everything that used it.
    func unplug(_ serial: String) {
        lock.withLock {
            devices.removeAll { $0.serial == serial }
            connections.filter { $0.serial == serial }.forEach { $0.socket.close() }
            connections.removeAll { $0.serial == serial }
            announce()
        }
    }

    private var deviceList: String { devices.map { "\($0.serial)  \($0.details)\n" }.joined() }

    private func announce() {
        for tracker in trackers { try? tracker.write(message(deviceList)) }
    }

    private func message(_ text: String) -> Data { ADBClient.frame(text) }

    // MARK: - adb

    private func serve(_ socket: ByteSocket) {
        do {
            let request = try nextRequest(socket)
            switch request {
            case "host:version":
                try socket.write(Data("OKAY".utf8) + message("0029"))
            case "host:devices-l":
                try socket.write(Data("OKAY".utf8) + message(lock.withLock { deviceList }))
            case "host:track-devices-l":
                try lock.withLock {
                    try socket.write(Data("OKAY".utf8) + message(deviceList))
                    trackers.append(socket)
                }
            case _ where request.hasPrefix("host:connect:"):
                let address = String(request.dropFirst("host:connect:".count))
                let answer = lock.withLock { () -> String in
                    if isBlocked { return "failed to connect to '\(address)': No route to host" }
                    guard reachable.contains(address) else { return "failed to connect to \(address)" }
                    let isListed = devices.contains { $0.serial == address }
                    plugIn(address, state: isKeyless ? "unauthorized" : "device")
                    // adb says so whether the phone let it in or not.
                    return isListed ? "already connected to \(address)" : isKeyless ? "failed to authenticate to \(address)" : "connected to \(address)"
                }
                try socket.write(Data("OKAY".utf8) + message(answer))
            case "host:kill":
                try socket.write(Data("OKAY".utf8))
                serverProcess?.terminate()
                serverProcess?.waitUntilExit()
                // The next one is up at once, and has found the key.
                lock.withLock {
                    isKeyless = false
                    isBlocked = false
                    devices = []
                    trackers.forEach { $0.close() }
                    trackers = []
                }
                socket.close()
            case _ where request.hasPrefix("host:disconnect:"):
                let address = String(request.dropFirst("host:disconnect:".count))
                try socket.write(Data("OKAY".utf8) + message("disconnected \(address)"))
                unplug(address)
            case _ where request.hasPrefix("host:transport:"):
                let serial = String(request.dropFirst("host:transport:".count))
                let isThere = lock.withLock { () -> Bool in
                    guard devices.contains(where: { $0.serial == serial && $0.details.hasPrefix("device") }) else { return false }
                    connections.append((serial, socket))
                    return true
                }
                guard isThere else {
                    try socket.write(Data("FAIL".utf8) + message("device '\(serial)' not found"))
                    return
                }
                try socket.write(Data("OKAY".utf8))
                try serveService(try nextRequest(socket), on: serial, socket)
            default:
                try socket.write(Data("FAIL".utf8) + message("unknown host service"))
            }
        } catch {}
    }

    private func nextRequest(_ socket: ByteSocket) throws -> String {
        let length = Int(String(decoding: try socket.read(4), as: UTF8.self), radix: 16) ?? 0
        let request = String(decoding: try socket.read(length), as: UTF8.self)
        lock.withLock { requestLog.append(request) }
        return request
    }

    // MARK: - The phone's services

    private func serveService(_ service: String, on serial: String, _ socket: ByteSocket) throws {
        if service.hasPrefix("localabstract:scrcpy_") {
            try join(socket, server: String(service.dropFirst("localabstract:scrcpy_".count)))
        } else if service == "sync:" {
            try socket.write(Data("OKAY".utf8))
            try receiveFile(socket)
        } else if service.hasPrefix("tcp:"), let port = UInt16(service.dropFirst("tcp:".count)) {
            guard let target = try? connect(toOwn: lock.withLock { ports[port] ?? port }) else {
                return try socket.write(Data("FAIL".utf8) + message("closed"))
            }
            try socket.write(Data("OKAY".utf8))
            PortRelay.join(socket, target)
        } else if service.hasPrefix("reverse:forward:tcp:0;tcp:"), let port = UInt16(service.dropFirst("reverse:forward:tcp:0;tcp:".count)) {
            let relay = try PortRelay { [self] in try connect(toOwn: port) }
            lock.withLock { reversed[relay.port] = relay }
            try socket.write(Data("OKAYOKAY".utf8) + message("\(relay.port)"))
            socket.close()
        } else if service.hasPrefix("reverse:killforward:tcp:"), let port = UInt16(service.dropFirst("reverse:killforward:tcp:".count)) {
            let wasThere = lock.withLock { reversed.removeValue(forKey: port) != nil }
            try socket.write(Data("OKAY".utf8) + (wasThere ? Data("OKAY".utf8) : Data("FAIL".utf8) + message("listener 'tcp:\(port)' not found")))
            socket.close()
        } else if service.hasPrefix("tcpip:") {
            try socket.write(Data("OKAY".utf8) + Data("restarting in TCP mode port: \(service.dropFirst("tcpip:".count))\n".utf8))
            socket.close()
        } else if service.hasPrefix("shell,v2,pty:") {
            try socket.write(Data("OKAY".utf8))
            guard service.contains("getevent") else { return try finish(socket, status: 127) }
            lock.withLock { buttonListeners.append(socket) }
        } else if service.hasPrefix("shell,v2,raw:") {
            try socket.write(Data("OKAY".utf8))
            try runCommand(String(service.dropFirst("shell,v2,raw:".count)), on: serial, socket)
        } else {
            try socket.write(Data("FAIL".utf8) + message("closed"))
        }
    }

    private func connect(toOwn port: UInt16) throws -> ByteSocket { try ByteSocket.connect(host: "127.0.0.1", port: port, timeout: 3) }

    private func packet(_ id: UInt8, _ data: Data) -> Data {
        var packet = Data([id])
        withUnsafeBytes(of: UInt32(data.count).littleEndian) { packet.append(contentsOf: $0) }
        return packet + data
    }

    private func finish(_ socket: ByteSocket, _ output: String = "", data: Data = Data(), status: UInt8 = 0, hasInput: Bool = false) throws {
        if !output.isEmpty { try socket.write(packet(1, Data(output.utf8))) }
        if !data.isEmpty { try socket.write(packet(1, data)) }
        try socket.write(packet(3, Data([status])))
        if hasInput {
            // Closing with something unread would take back what was just sent.
            socket.setReadTimeout(1)
            while (try? socket.read(1)) != nil {}
        }
        socket.close()
    }

    private func runCommand(_ command: String, on serial: String, _ socket: ByteSocket) throws {
        if command == "cat" {
            while true {
                let head = try socket.read(5)
                let body = try socket.read(Int(head[1]) | Int(head[2]) << 8)
                if !lock.withLock({ isSilent }) { try socket.write(packet(1, body)) }
            }
        } else if command.contains("app_process / com.genymobile.scrcpy.Server") {
            guard lock.withLock({ hasHelper }) else { return try finish(socket, status: 42, hasInput: true) }
            if command.contains("|| input keyevent KEYCODE_POWER") { wakeUp() }
            let words = command.split(separator: " ").filter { $0.contains("=") }.map { $0.split(separator: "=", maxSplits: 1).map(String.init) }
            let options = Dictionary(words.filter { $0.count == 2 }.map { ($0[0], $0[1]) }, uniquingKeysWith: { $1 })
            if options["list_encoders"] == "true" { return try finish(socket, Self.encoderList) }
            try startServer(options, on: serial, socket)
        } else if command.contains("/data/local/tmp/domo-scrcpy"), command.hasPrefix("mv ") {
            lock.withLock { hasHelper = true }
            try finish(socket)
        } else if command.contains("app_process / domo.AppIcons") {
            guard lock.withLock({ hasIconProgram }) else { return try finish(socket, status: 42) }
            try finish(socket, data: lock.withLock { appIcons })
        } else if command.hasPrefix("mv /data/local/tmp/domo-app-icons") {
            lock.withLock { hasIconProgram = true }
            try finish(socket)
        } else if command.hasPrefix("su -c ") {
            guard lock.withLock({ hasRoot }) else { return try finish(socket, status: 1) }
            // adb starting over ends the shell that asked for it.
            if command.contains("ctl.restart adbd") { return socket.close() }
            try finish(socket, command.contains("getprop persist.adb.tcp.port") ? "5555\n" : "")
        } else if command == PhoneUnlockSteps.enter {
            let head = try socket.read(5)
            let code = String(decoding: try socket.read(Int(head[1])), as: UTF8.self).trimmingCharacters(in: .newlines)
            let isLocked = lock.withLock { () -> Bool in
                typed.append(code)
                if code == pin { pin = nil }
                return pin != nil
            }
            try finish(socket, "typed\ndeviceLocked=\(isLocked ? 1 : 0)\n", hasInput: true)
        } else if command == PhoneUnlockSteps.wake {
            try finish(socket, "deviceLocked=\(lock.withLock { pin } == nil ? 0 : 1)\n")
        } else if let known = lock.withLock({ answers.first { command.contains($0.part) } }) {
            try finish(socket, known.answer)
        } else if command.hasPrefix("echo @@") {
            try finish(socket, lock.withLock { facts })
        } else if command == PowerReport.command {
            try finish(socket, powerReport)
        } else if command == "input keyevent KEYCODE_SLEEP" {
            fallAsleep("sleep_button")
            try finish(socket)
        } else if command.contains("logcat -b events") {
            lock.withLock { screenLogs.append(socket) }
        } else if let order = CallControl.Order.allCases.first(where: { $0.command == command }) {
            guard let answer = lock.withLock({ callAnswers[order] }) else { return try finish(socket, status: 1) }
            try finish(socket, answer + "\n")
        } else if command == "am stack list" {
            let list = stacks.map {
                "RootTask id=\($0.id) bounds=[0,0][800,1560] displayId=\($0.display) userId=0\n  taskId=\($0.id): \($0.package)/.Main bounds=[0,0][800,1560]\n"
            }
            try finish(socket, list.joined(separator: "\n"))
        } else if command.hasPrefix("am stack remove ") {
            let ids = command.split(separator: ";").compactMap { $0.split(separator: " ").last.flatMap { Int($0) } }
            lock.withLock { stackList.removeAll { ids.contains($0.id) } }
            try finish(socket)
        } else {
            try finish(socket)
        }
    }

    private func receiveFile(_ socket: ByteSocket) throws {
        while true {
            let head = try socket.read(8)
            let length = Int(head[4]) | Int(head[5]) << 8 | Int(head[6]) << 16 | Int(head[7]) << 24
            switch String(decoding: head.prefix(4), as: UTF8.self) {
            case "SEND", "DATA": _ = try socket.read(length)
            case "DONE": try socket.write(Data("OKAY".utf8) + Data(count: 4))
            default: return socket.close()
            }
        }
    }

    /// What its camera sees from now on.
    func point(at scene: SampleVideo) { lock.withLock { self.scene = scene } }

    /// Somebody presses a button on the phone, such as "KEY_VOLUMEUP".
    func press(_ button: String) {
        let lines = ["DOWN", "UP"].map { "/dev/input/event2: EV_KEY       \(button)         \($0)\r\n/dev/input/event2: EV_SYN       SYN_REPORT           00000000\r\n" }
        lock.withLock { buttonListeners.forEach { try? $0.write(packet(1, Data(lines.joined().utf8))) } }
    }

    var hasButtonListener: Bool { lock.withLock { !buttonListeners.isEmpty } }

    /// The app on a window's display closes itself.
    func closeApps() { lock.withLock { stackList.removeAll() } }

    // MARK: - Sleep

    /// An app's display is off while the phone sleeps, as on newer Androids.
    private var sleepsWithApps: Bool { facts.contains(#/separate_timeouts: +true/#) }

    func fallAsleep(_ reason: String = "timeout") {
        lock.withLock {
            guard awake else { return }
            (awake, lit, sleptAt, sleepReason) = (false, false, Date(), reason)
            tellScreenLogs("0\n")
        }
    }

    func wakeUp() {
        lock.withLock {
            guard !awake else { return }
            (awake, lit, wokeAt) = (true, true, Date())
            wakeNumber += 1
            tellScreenLogs("1\n")
            for server in servers where server.isWaiting && server.video != nil { try? sendVideo(server, withCodec: false, requested: false) }
        }
    }

    func pressPowerButton() { if isAwake { fallAsleep("power_button") } else { wakeUp() } }

    private func tellScreenLogs(_ line: String) {
        for socket in screenLogs { try? socket.write(packet(1, Data(line.utf8))) }
    }

    /// Some of the names come up again further down, with another meaning.
    private var powerReport: String {
        lock.withLock {
            func ago(_ date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }
            return """
              mWakefulness=\(awake ? "Awake" : "Dozing")
              mLastWakeTime=\(wakeNumber) (\(ago(wokeAt)) ms ago)
              mLastSleepTime=\(wakeNumber - 1) (\(ago(sleptAt)) ms ago)
              mLastSleepReason=\(sleepReason)
                mWakefulness=Awake
                mLastWakeTime=5

            """
        }
    }

    // MARK: - scrcpy's server

    /// As LogUtils.buildVideoEncoderListMessage and its twin for sound print it.
    static let encoderList = """
    [server] INFO: List of video encoders:
        --video-codec=h264 --video-encoder=c2.qti.avc.encoder                       (hw) [vendor]
        --video-codec=h264 --video-encoder=OMX.qcom.video.encoder.avc               (hw) [vendor] (alias for c2.qti.avc.encoder)
        --video-codec=h264 --video-encoder=c2.android.avc.encoder                   (sw)
        --video-codec=h265 --video-encoder=c2.qti.hevc.encoder                      (hw) [vendor]
    [server] INFO: List of audio encoders:
        --audio-codec=opus --audio-encoder=c2.android.opus.encoder                  (sw)
        --audio-codec=aac --audio-encoder=c2.android.aac.encoder                    (sw)

    """

    private func startServer(_ options: [String: String], on serial: String, _ socket: ByteSocket) throws {
        let server = Server(id: options["scid"] ?? "", serial: serial, options: options, shell: socket)
        lock.withLock {
            if options["new_display"] != nil {
                nextDisplay += 1
                server.display = nextDisplay
            }
            servers.append(server)
        }
        if server.display > 0 { try socket.write(packet(1, Data("[server] INFO: New display: \(server.width)x\(server.height)/272 (id=\(server.display))\n".utf8))) }
    }

    /// In the order the real one takes them: video, audio, control.
    private func join(_ socket: ByteSocket, server id: String) throws {
        let found = lock.withLock { () -> (Server, Bool)? in
            guard let server = servers.first(where: { $0.id == id }) else { return nil }
            if server.options["video"] != "false", server.video == nil {
                server.video = socket
            } else if server.options["audio"] != "false", server.audio == nil {
                server.audio = socket
            } else {
                server.control = socket
            }
            return (server, server.control != nil)
        }
        guard let (server, isComplete) = found else {
            try socket.write(Data("FAIL".utf8) + message("closed"))
            return
        }
        try socket.write(Data("OKAY".utf8))
        guard isComplete else { return }
        do {
            try sendVideo(server, withCodec: true, requested: false)
            if server.isCamera { Thread { [self] in film(server) }.start() }
            while true { try take(try nextMessage(socket), for: server) }
        } catch {
            end(server)
        }
    }

    private func end(_ server: Server) {
        lock.withLock {
            servers.removeAll { $0 === server }
            if server.isDark, awake, server.options["cleanup"] != "false" { lit = true }
            // What was on its display moves to the phone's own.
            for index in stackList.indices where stackList[index].display == server.display { stackList[index].display = 0 }
        }
        for socket in [server.video, server.audio, server.control] { socket?.close() }
        try? finish(server.shell, hasInput: true)
    }

    private func sendVideo(_ server: Server, withCodec: Bool, requested: Bool) throws {
        guard let socket = server.video else { return }
        let isOn = try lock.withLock { () -> Bool in
            server.isWaiting = isBlank || (server.display > 0 && !awake && sleepsWithApps)
            if server.isWaiting, withCodec { try socket.write(Data("h264".utf8)) }
            return !server.isWaiting
        }
        guard isOn else { return }
        let video = try lock.withLock { () -> SampleVideo in
            if server.isCamera, let scene { return scene }
            let key = "\(server.width)x\(server.height)"
            if let video = videos[key] { return video }
            let video = try makeVideo(server.width, server.height)
            videos[key] = video
            return video
        }
        let time = Int(Date().timeIntervalSince(server.start) * 1e6)
        try lock.withLock { try socket.write((withCodec ? Data("h264".utf8) : Data()) + video.stream(requested: requested, from: server.isCamera ? time : 0)) }
    }

    /// A camera's pictures never end, whether something moves or not.
    private func film(_ server: Server) {
        var setup = Data()
        while lock.withLock({ servers.contains { $0 === server } }), let socket = server.video {
            Thread.sleep(forTimeInterval: 0.1)
            do {
                try lock.withLock {
                    guard !isBlank, let video = scene ?? videos["\(server.width)x\(server.height)"] else { return }
                    let time = Int(Date().timeIntervalSince(server.start) * 1e6)
                    try socket.write(video.config == setup ? video.pictures(from: time) : video.stream(from: time))
                    setup = video.config
                }
            } catch { return }
        }
    }

    private func take(_ message: Data, for server: Server) throws {
        lock.withLock { messageLog.append(message) }
        switch message[0] {
        case 16:   // start an app: on this server's display, wherever it is now
            var package = String(decoding: message.dropFirst(2), as: UTF8.self)
            let isAfresh = package.hasPrefix("+")
            if isAfresh { package.removeFirst() }
            lock.withLock {
                if isAfresh { stackList.removeAll { $0.package == package } }
                if let index = stackList.firstIndex(where: { $0.package == package }) {
                    stackList[index].display = server.display
                } else {
                    nextTask += 1
                    stackList.append((nextTask, server.display, package))
                }
            }
        case 10:   // Android doesn't notice this
            lock.withLock {
                server.isDark = message[1] == 0
                if awake { lit = !server.isDark }
            }
        case 17:
            try sendVideo(server, withCodec: false, requested: false)
        case 21:
            (server.width, server.height) = (Int(message.bigEndian(UInt16.self, at: 1)), Int(message.bigEndian(UInt16.self, at: 3)))
            try sendVideo(server, withCodec: false, requested: true)
        default: break
        }
    }

    private func nextMessage(_ socket: ByteSocket) throws -> Data {
        let type = try socket.read(1)
        let body: Data
        switch type[0] {
        case 0: body = try socket.read(13)
        case 1:
            let length = try socket.read(4)
            body = length + (try socket.read(Int(length.bigEndian(UInt32.self))))
        case 2: body = try socket.read(31)
        case 3: body = try socket.read(20)
        case 4, 8, 10, 18: body = try socket.read(1)
        case 9:
            let head = try socket.read(13)
            body = head + (try socket.read(Int(head.bigEndian(UInt32.self, at: 9))))
        case 12:
            let head = try socket.read(7), name = try socket.read(Int(head[6])), length = try socket.read(2)
            body = head + name + length + (try socket.read(Int(length.bigEndian(UInt16.self))))
        case 13:
            let head = try socket.read(4)
            body = head + (try socket.read(Int(head.bigEndian(UInt16.self, at: 2))))
        case 14: body = try socket.read(2)
        case 16:
            let length = try socket.read(1)
            body = length + (try socket.read(Int(length[0])))
        case 21: body = try socket.read(4)
        case 22:
            let length = try socket.read(4)
            body = length + (try socket.read(Int(length.bigEndian(UInt32.self))))
        default: body = Data()
        }
        return type + body
    }
}
