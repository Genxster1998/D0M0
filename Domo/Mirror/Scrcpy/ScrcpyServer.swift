//
//  ScrcpyServer.swift
//  Domo
//
//  Starts scrcpy's server on the phone and opens its connections, all through
//  the adb server on this Mac. Nothing is installed: the server is one file in
//  the phone's temporary folder that Android runs directly.
//
//  Everything here blocks; call it through `Background`.
//

import Foundation

nonisolated enum ScrcpyFailure: LocalizedError, Equatable {
    /// The server file isn't on the phone, or isn't the right one.
    case notInstalled
    case missingFromApp
    case stopped(String)
    case noAnswer
    /// It runs, and shows nothing.
    case noPicture

    var errorDescription: String? {
        switch self {
        case .notInstalled, .missingFromApp: "The mirroring helper is missing."
        case .stopped(let detail): detail
        case .noAnswer: "The phone didn't start mirroring in time."
        case .noPicture: "The phone sent no picture."
        }
    }
}

nonisolated final class ScrcpyServer: Sendable {
    /// Has to match the file in Resources: the server refuses another version.
    static let version = "5.2"
    static let checksum = "24c077cb675b72adfa759e9d46a561585201a999fba172e196de85c71aae7e56"
    static let jar = "/data/local/tmp/domo-scrcpy-\(version).jar"
    private static let file = PhoneProgram(resource: "scrcpy-server", path: jar, checksum: checksum)
    static var bundledFile: URL? { file.bundledFile }

    let video: ByteSocket?
    let audio: ByteSocket?
    let control: ByteSocket
    private let shell: ShellStream
    private let log: ServerLog

    /// The Android display an app window runs on, once it exists.
    var displayId: Int? { log.displayId }
    /// What went wrong, in the server's own words.
    var complaint: String? { log.complaint }
    var hasEnded: Bool { log.hasEnded }

    private init(video: ByteSocket?, audio: ByteSocket?, control: ByteSocket, shell: ShellStream, log: ServerLog) {
        self.video = video
        self.audio = audio
        self.control = control
        self.shell = shell
        self.log = log
    }

    static func start(_ options: ScrcpyOptions, on serial: String, adb: ADBClient = ADBClient()) throws -> ScrcpyServer {
        try file.installing(on: serial, adb: adb) { try launch(options, on: serial, adb: adb) }
    }

    /// Every app's name by package. Only Android itself can tell, and it takes
    /// its time.
    static func appNames(on serial: String, adb: ADBClient = ADBClient()) throws -> [String: String] {
        parseAppNames(try list("list_apps=true", on: serial, adb: adb))
    }

    /// What the phone can encode with.
    static func encoders(on serial: String, adb: ADBClient = ADBClient()) throws -> PhoneEncoders {
        PhoneEncoders.parse(try list("list_encoders=true", on: serial, adb: adb))
    }

    private static func list(_ option: String, on serial: String, adb: ADBClient) throws -> String {
        try file.installing(on: serial, adb: adb) {
            let result = try adb.shell(command([option], id: newId()), on: serial, timeout: 60)
            if result.status == PhoneProgram.isMissing { throw ScrcpyFailure.notInstalled }
            return result.text
        }
    }

    /// " * Clock                          com.android.deskclock", or the package
    /// on a line of its own after a long name.
    static func parseAppNames(_ text: String) -> [String: String] {
        var names: [String: String] = [:]
        var pending: String?
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix(" * ") || line.hasPrefix(" - ") {
                let body = line.dropFirst(3)
                pending = nil
                if let gap = body.range(of: "  ", options: .backwards), body[gap.upperBound...].contains(".") {
                    names[String(body[gap.upperBound...])] = body[..<gap.lowerBound].trimmingCharacters(in: .whitespaces)
                } else {
                    pending = body.trimmingCharacters(in: .whitespaces)
                }
            } else if let name = pending {
                names[line.trimmingCharacters(in: .whitespaces)] = name
                pending = nil
            }
        }
        return names
    }

    private static func newId() -> String { String(format: "%08x", UInt32.random(in: 1..<(1 << 31))) }

    /// The server deletes the file it runs from as it cleans up, so each run
    /// gets a copy.
    private static func copy(for id: String) -> String {
        let copy = "/data/local/tmp/domo-\(id).jar"
        return "cp \(jar) \(copy) || exit 1; export CLASSPATH=\(copy); "
    }

    private static func program(_ arguments: [String]) -> String {
        "app_process / com.genymobile.scrcpy.Server \(version) \(arguments.map(word).joined(separator: " "))"
    }

    /// Some of it was typed in Settings, and the phone's shell reads it.
    private static func word(_ argument: String) -> String {
        argument.contains(#/[^A-Za-z0-9_=.,:\/@+\-]/#) ? ADBClient.quote(argument) : argument
    }

    static func command(_ arguments: [String], id: String) -> String { file.check + copy(for: id) + "exec " + program(arguments) }

    /// Seconds between this Mac's signs of life, and how long the phone waits
    /// for one.
    private static let pulse = 10.0
    static let patience = 35

    /// For what goes on until this Mac ends it. A phone can't tell a Mac that
    /// is asleep or out of reach from one that has nothing to say, and could
    /// stay awake for it for hours. So it ends the server when the Mac falls
    /// silent.
    static func command(for options: ScrcpyOptions, id: String) -> String {
        var command = file.check + (options.cleansUp ? copy(for: id) : "export CLASSPATH=\(jar); ")
        if options.wakesPhone {
            // The server can do this itself, but only once it runs, and then
            // it waits for the screen.
            command += "dumpsys power 2>/dev/null | grep -qE 'mWakefulness=(Awake|Dreaming)' || input keyevent KEYCODE_POWER; "
        }
        command += "exec 3<&0; \(program(["scid=\(id)"] + options.arguments)) </dev/null 3<&- & server=$!; "
        // Input that ends right away isn't silence.
        command += "( while since=$SECONDS; read -r -t \(patience) line <&3; do :; done; "
        command += "[ $((SECONDS - since)) -lt \(patience - 5) ] || kill $server ) >/dev/null 2>&1 & watch=$!; "
        command += "wait $server; status=$?; kill $watch 2>/dev/null; exit $status"
        return command
    }

    private static func launch(_ options: ScrcpyOptions, on serial: String, adb: ADBClient) throws -> ScrcpyServer {
        let id = newId()
        let shell = ShellStream(try adb.open("shell,v2,raw:\(command(for: options, id: id))", on: serial))
        let log = ServerLog()
        Background.thread("scrcpy.log") {
            log.follow(shell)
            shell.close()
        }
        Background.thread("scrcpy.pulse") {
            // Until the shell is closed.
            while (try? shell.write("\n")) != nil { Thread.sleep(forTimeInterval: pulse) }
        }

        let deadline = Date().addingTimeInterval(12)
        // The phone refuses the connection until the server listens. The
        // server takes them in this order: video, audio, control.
        func open() throws -> ByteSocket {
            while true {
                do {
                    return try adb.open("localabstract:scrcpy_\(id)", on: serial)
                } catch ADBFailure.refused(let reason) where !reason.contains("device") {
                    try log.throwIfEnded()
                    guard Date() < deadline else { throw ScrcpyFailure.noAnswer }
                    Thread.sleep(forTimeInterval: 0.04)
                }
            }
        }
        var opened: [ByteSocket] = []
        do {
            let video = options.video == nil ? nil : try open()
            if let video { opened.append(video) }
            let audio = options.sound == nil ? nil : try open()
            if let audio { opened.append(audio) }
            let control = try open()
            return ScrcpyServer(video: video, audio: audio, control: control, shell: shell, log: log)
        } catch {
            opened.forEach { $0.close() }
            shell.close()
            throw error
        }
    }

    /// Ends the server. It puts back what it changed on the phone first.
    func stop() {
        control.close()
        video?.close()
        audio?.close()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [shell] in shell.close() }
    }
}

/// The phone's encoders for video and sound, as the server lists them:
///
///     --video-codec=h264 --video-encoder=c2.qti.avc.encoder         (hw) [vendor]
nonisolated struct PhoneEncoders: Equatable, Sendable {
    nonisolated struct Entry: Hashable, Identifiable, Sendable {
        var codec: String
        var name: String
        /// Runs on the phone's processor instead of a chip for it.
        var isSoftware = false

        var id: Self { self }
    }

    var video: [Entry] = []
    var sound: [Entry] = []

    static func parse(_ text: String) -> PhoneEncoders {
        var found = PhoneEncoders()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let match = line.firstMatch(of: #/--(video|audio)-codec=(\S+)\s+--(?:video|audio)-encoder='?([^\s']+)'?(.*)/#) else { continue }
            // The same encoder under another name.
            guard !match.4.contains("alias for") else { continue }
            let entry = Entry(codec: String(match.2), name: String(match.3), isSoftware: match.4.contains("(sw)"))
            if match.1 == "video" { found.video.append(entry) } else { found.sound.append(entry) }
        }
        return found
    }
}

/// What the server prints, read on one thread and asked about from others.
nonisolated final class ServerLog: @unchecked Sendable {
    private let lock = NSLock()
    private var display: Int?
    private var problem: String?
    private var ended = false
    private var status: UInt8?

    var displayId: Int? { lock.withLock { display } }
    var complaint: String? { lock.withLock { problem } }
    var hasEnded: Bool { lock.withLock { ended || status != nil } }

    func follow(_ shell: ShellStream) {
        var pending = Data()
        while let packet = try? shell.next() {
            switch packet {
            case .output(let data), .errors(let data):
                pending.append(data)
                while let end = pending.firstIndex(of: 0x0A) {
                    take(String(decoding: pending[..<end], as: UTF8.self))
                    pending = Data(pending[pending.index(after: end)...])
                }
            case .exit(let code):
                lock.withLock { status = code }
            }
        }
        if !pending.isEmpty { take(String(decoding: pending, as: UTF8.self)) }
        lock.withLock { ended = true }
    }

    func take(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let match = text.firstMatch(of: #/New display: .*\(id=(\d+)\)/#) {
            lock.withLock { display = Int(match.1) }
        }
        if let range = text.range(of: "ERROR: ") {
            // The first error is the cause; what follows is usually fallout.
            lock.withLock { problem = problem ?? String(text[range.upperBound...]) }
        } else if !text.hasPrefix("[server]"), !text.hasPrefix("at "), text.contains("rror") {
            lock.withLock { problem = problem ?? text }
        }
        if let known = Self.forLog(text) { DomoLog("[Mirror] \(known)") }
    }

    /// The server names apps that it opens, and characters it can't type.
    static func forLog(_ text: String) -> String? {
        if text.localizedCaseInsensitiveContains("inject") { return "[server] Something couldn't be typed" }
        return text.contains("Starting app ") ? "[server] Starting an app" : text
    }

    func throwIfEnded() throws {
        try lock.withLock {
            guard ended || status != nil else { return }
            if status == PhoneProgram.isMissing { throw ScrcpyFailure.notInstalled }
            throw ScrcpyFailure.stopped(problem ?? "The mirroring helper stopped right away.")
        }
    }
}
