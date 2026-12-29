//
//  ADBClient.swift
//  Domo
//
//  Speaks to the adb server on this Mac directly (the "smart socket" protocol
//  on 127.0.0.1:5037) instead of running the adb tool for every command. Each
//  service on the phone (a shell, a file push, a socket of the scrcpy server)
//  is one connection.
//
//  Everything here blocks; call it through `Background`.
//

import Foundation

nonisolated enum ADBFailure: LocalizedError, Equatable {
    /// No adb server is running, and none could be started.
    case noServer
    /// adb or the phone said no, in its own words.
    case refused(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .noServer: "adb isn't running on this Mac."
        case .refused(let detail), .commandFailed(let detail): detail
        }
    }
}

/// A phone as the adb server lists it.
nonisolated struct ADBDevice: Hashable, Sendable, Identifiable {
    nonisolated enum State: Hashable, Sendable {
        case ready, unauthorized, offline
    }

    let serial: String
    let state: State
    let model: String
    let isUSB: Bool

    var id: String { serial }

    /// The address part of a network serial such as "192.168.1.20:5555".
    var host: String? { isUSB ? nil : Self.host(in: serial) }

    static func host(in serial: String) -> String? {
        guard let colon = serial.lastIndex(of: ":"), UInt16(serial[serial.index(after: colon)...]) != nil else { return nil }
        return String(serial[..<colon])
    }

    /// Parses `adb devices -l`.
    static func parse(_ list: String) -> [ADBDevice] {
        list.split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard words.count >= 2 else { return nil }
            let state: State = switch words[1] {
            case "device": .ready
            case "unauthorized", "authorizing": .unauthorized
            default: .offline
            }
            func field(_ name: String) -> String? {
                words.first { $0.hasPrefix(name + ":") }.map { String($0.dropFirst(name.count + 1)) }
            }
            // Only USB devices have a "usb:" port. Older servers leave it out,
            // so a serial that isn't an address or an mDNS name counts too.
            let isNetwork = words[0].contains(":") || words[0].contains("._adb")
            return ADBDevice(serial: words[0], state: state,
                             model: (field("model") ?? "").replacingOccurrences(of: "_", with: " "),
                             isUSB: field("usb") != nil || !isNetwork && !words[0].hasPrefix("emulator-"))
        }
    }
}

nonisolated struct ShellResult: Sendable {
    var output = Data()
    var errors = Data()
    var status: UInt8 = 0

    var text: String { String(decoding: output, as: UTF8.self) }
    var errorText: String { String(decoding: errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
}

nonisolated struct ADBClient: Sendable {
    static let usualPort: UInt16 = 5037
    var port = ADBClient.usualPort

    // MARK: - Server requests

    private func dial() throws -> ByteSocket {
        do {
            let socket = try ByteSocket.connect(host: "127.0.0.1", port: port, timeout: 3)
            socket.setReadTimeout(15)
            return socket
        } catch is SocketFailure {
            throw ADBFailure.noServer
        }
    }

    /// A request is its length in four hex digits, then its text.
    static func frame(_ request: String) -> Data {
        let body = Data(request.utf8)
        return Data(String(format: "%04x", body.count).utf8) + body
    }

    private func send(_ request: String, to socket: ByteSocket) throws {
        try socket.write(Self.frame(request))
        try confirm(socket)
    }

    /// "OKAY", or "FAIL" and why.
    private func confirm(_ socket: ByteSocket) throws {
        let status = String(decoding: try socket.read(4), as: UTF8.self)
        guard status == "OKAY" else {
            let reason = status == "FAIL" ? (try? message(from: socket)) ?? "" : status
            throw ADBFailure.refused(reason.isEmpty ? "adb refused the request." : reason)
        }
    }

    /// Text preceded by its length in four hex digits.
    private func message(from socket: ByteSocket) throws -> String {
        guard let length = Int(String(decoding: try socket.read(4), as: UTF8.self), radix: 16) else {
            throw ADBFailure.refused("adb sent something unexpected.")
        }
        return String(decoding: try socket.read(length), as: UTF8.self)
    }

    private func query(_ request: String, timeout: TimeInterval = 15) throws -> String {
        let socket = try dial()
        defer { socket.close() }
        socket.setReadTimeout(timeout)
        try send(request, to: socket)
        return try message(from: socket)
    }

    var isServerRunning: Bool { (try? query("host:version", timeout: 3)) != nil }

    /// Ends the server, for everybody who uses it.
    func stopServer() {
        guard let socket = try? dial() else { return }
        defer { socket.close() }
        try? send("host:kill", to: socket)
        // Its end of the connection closes when it's gone.
        socket.setReadTimeout(3)
        _ = try? socket.read(1)
    }

    func devices() throws -> [ADBDevice] { ADBDevice.parse(try query("host:devices-l")) }

    /// Calls `onChange` with the full list now and after every change, until
    /// the server goes away or the socket handed to `onOpen` is closed.
    func trackDevices(onOpen: (ByteSocket) -> Void = { _ in }, onChange: ([ADBDevice]) -> Void) throws {
        let socket = try dial()
        defer { socket.close() }
        onOpen(socket)
        try send("host:track-devices-l", to: socket)
        socket.setReadTimeout(nil)
        while true { onChange(ADBDevice.parse(try message(from: socket))) }
    }

    /// Connects the server to a phone over the network.
    func connect(to address: String) throws {
        let answer = try query("host:connect:\(address)", timeout: 20)
        guard answer.hasPrefix("connected") || answer.hasPrefix("already connected") else {
            throw ADBFailure.refused(answer.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func disconnect(from address: String) { _ = try? query("host:disconnect:\(address)", timeout: 5) }

    // MARK: - Phone services

    /// Opens a service on the phone. The socket then carries its raw bytes.
    func open(_ service: String, on serial: String, timeout: TimeInterval = 15) throws -> ByteSocket {
        let isAnotherWay = ShizukuDoor.deviceId(in: serial) != nil
        let socket: ByteSocket
        if isAnotherWay {
            guard let door = ShizukuDoor.find(serial) else { throw ADBFailure.refused("The device isn't connected through Shizuku anymore.") }
            socket = try door.dial(timeout: min(timeout, 10))
        } else {
            socket = try dial()
        }
        socket.setReadTimeout(timeout)
        do {
            if !isAnotherWay { try send("host:transport:\(serial)", to: socket) }
            try send(service, to: socket)
        } catch {
            socket.close()
            throw error
        }
        socket.setReadTimeout(nil)
        return socket
    }

    /// Has adb on the phone start over, listening on the network, until the
    /// phone restarts.
    func listenOnNetwork(port: Int, on serial: String) throws {
        let socket = try open("tcpip:\(port)", on: serial)
        defer { socket.close() }
        socket.setReadTimeout(5)
        _ = try? socket.readAvailable()
    }

    /// Has the phone listen on a port of its choosing, at its 127.0.0.1, whose
    /// connections lead to a port of this Mac.
    func reverse(to port: UInt16, on serial: String) throws -> UInt16 {
        let socket = try open("reverse:forward:tcp:0;tcp:\(port)", on: serial)
        defer { socket.close() }
        socket.setReadTimeout(10)
        // The first "OKAY" was for the question, this one is the answer.
        try confirm(socket)
        guard let chosen = UInt16(try message(from: socket)) else { throw ADBFailure.refused("adb sent something unexpected.") }
        return chosen
    }

    func removeReverse(_ port: UInt16, on serial: String) {
        guard let socket = try? open("reverse:killforward:tcp:\(port)", on: serial) else { return }
        defer { socket.close() }
        socket.setReadTimeout(5)
        try? confirm(socket)
    }

    /// Runs a shell command and waits for it to end. It can read `input`, which
    /// other than the command is never shown anywhere.
    func shell(_ command: String, on serial: String, input: String? = nil, timeout: TimeInterval = 20) throws -> ShellResult {
        let shell = ShellStream(try open("shell,v2,raw:\(command)", on: serial))
        defer { shell.close() }
        shell.socket.setReadTimeout(timeout)
        if let input { try shell.write(input) }
        var result = ShellResult()
        while let packet = try shell.next() {
            switch packet {
            case .output(let data): result.output.append(data)
            case .errors(let data): result.errors.append(data)
            case .exit(let status):
                result.status = status
                return result
            }
        }
        throw SocketFailure.closed
    }

    /// The same, throwing when the command reports failure.
    @discardableResult
    func run(_ command: String, on serial: String, input: String? = nil, timeout: TimeInterval = 20) throws -> ShellResult {
        let result = try shell(command, on: serial, input: input, timeout: timeout)
        guard result.status == 0 else {
            let said = result.errorText.isEmpty ? result.text.trimmingCharacters(in: .whitespacesAndNewlines) : result.errorText
            throw ADBFailure.commandFailed(said.isEmpty ? "The phone answered with error \(result.status)." : said)
        }
        return result
    }

    /// Single-quotes text for the phone's shell.
    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Pushing files

    private static let chunkSize = 64 * 1024

    /// Writes a file on the phone from chunks, which end with nil.
    func push(to path: String, mode: Int = 0o644, on serial: String, next chunk: () throws -> Data?) throws {
        let socket = try open("sync:", on: serial)
        defer { socket.close() }
        socket.setReadTimeout(60)

        func header(_ id: String, _ value: Int) -> Data {
            var data = Data(id.utf8)
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
            return data
        }

        // The mode is written in decimal, with the "regular file" bit.
        let target = Data("\(path),\(0o100000 | mode)".utf8)
        try socket.write(header("SEND", target.count) + target)
        while let data = try chunk() {
            var rest = data[...]
            while !rest.isEmpty {
                let part = rest.prefix(Self.chunkSize)
                try socket.write(header("DATA", part.count) + part)
                rest = rest.dropFirst(part.count)
            }
        }
        try socket.write(header("DONE", Int(Date().timeIntervalSince1970)))

        let answer = try socket.read(8)
        guard String(decoding: answer.prefix(4), as: UTF8.self) == "OKAY" else {
            // Little-endian here, unlike everything else in this protocol's neighbourhood.
            let length = answer.suffix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            let reason = String(decoding: (try? socket.read(min(length, 4096))) ?? Data(), as: UTF8.self)
            throw ADBFailure.commandFailed(reason.isEmpty ? "The phone didn't accept the file." : reason)
        }
        try? socket.write(header("QUIT", 0))
    }

    func push(_ data: Data, to path: String, mode: Int = 0o644, on serial: String) throws {
        var pending: Data? = data
        try push(to: path, mode: mode, on: serial) {
            defer { pending = nil }
            return pending
        }
    }

    func push(contentsOf file: URL, to path: String, on serial: String, progress: (Int64) -> Void = { _ in }) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sent: Int64 = 0
        try push(to: path, on: serial) {
            guard let data = try handle.read(upToCount: 1 << 20), !data.isEmpty else { return nil }
            progress(sent)
            sent += Int64(data.count)
            return data
        }
        progress(sent)
    }
}

/// adb's shell protocol: a byte saying what it is, a little-endian length, data.
nonisolated final class ShellStream: Sendable {
    nonisolated enum Packet: Equatable, Sendable {
        case output(Data)
        case errors(Data)
        case exit(UInt8)
    }

    let socket: ByteSocket

    init(_ socket: ByteSocket) { self.socket = socket }

    /// The next packet; nil when the phone closed the shell without saying goodbye.
    func next() throws -> Packet? {
        while true {
            let header: Data
            do { header = try socket.read(5) } catch SocketFailure.closed { return nil }
            let length = Int(header[1]) | Int(header[2]) << 8 | Int(header[3]) << 16 | Int(header[4]) << 24
            guard length <= 1 << 24 else { throw ADBFailure.refused("The phone's shell sent something unexpected.") }
            let data = try socket.read(length)
            switch header[0] {
            case 1: return .output(data)
            case 2: return .errors(data)
            case 3: return .exit(data.first ?? 0)
            default: continue
            }
        }
    }

    /// Writes to the command's standard input.
    func write(_ text: String) throws {
        let body = Data(text.utf8)
        var packet = Data([0])
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { packet.append(contentsOf: $0) }
        try socket.write(packet + body)
    }

    func close() { socket.close() }
}
