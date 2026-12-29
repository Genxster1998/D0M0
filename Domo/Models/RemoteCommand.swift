//
//  RemoteCommand.swift
//  Domo
//
//  Data model representing a user-defined command executable from the phone:
//  one for the shell, or something that Domo does itself.
//

import Foundation

public struct RemoteCommand: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var command: String

    public init(id: String = UUID().uuidString, name: String, command: String) {
        self.id = id
        self.name = name
        self.command = command
    }

    public static let defaultCommands: [RemoteCommand] = [
        RemoteCommand(
            id: "cmd_say_hello",
            name: "Say Hello",
            command: BuiltInCommand.notify("Hello from Domo!").text
        ),
        RemoteCommand(
            id: "cmd_sleep_display",
            name: "Sleep Display",
            command: "pmset displaysleepnow"
        ),
        RemoteCommand(
            id: "cmd_mute_audio",
            name: "Toggle Mute",
            command: BuiltInCommand.toggleMute.text
        )
    ]
}

/// What a command may ask of Domo itself instead of the shell.
///
/// macOS credits a notification from `osascript` to Script Editor, and opens
/// that when it's clicked. So Domo shows its own.
nonisolated enum BuiltInCommand: Equatable, Sendable {
    case notify(String)
    case toggleMute

    init?(_ command: String) {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == Self.toggleMute.text {
            self = .toggleMute
        } else if text.hasPrefix(Self.notifyPrefix) {
            let message = text.dropFirst(Self.notifyPrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty else { return nil }
            self = .notify(message)
        } else {
            return nil
        }
    }

    private static let notifyPrefix = "domo:notify "

    /// As it's written in the command's field.
    var text: String {
        switch self {
        case .notify(let message): Self.notifyPrefix + message
        case .toggleMute: "domo:mute"
        }
    }
}

extension RemoteCommand {
    /// Clicking the notification that this one shows would open Script Editor.
    var opensScriptEditor: Bool {
        command.contains("osascript") && command.contains("display notification")
    }

    /// The same as a command of Domo's own, for one that only shows a plain
    /// text or switches the sound off and on.
    var withoutScript: RemoteCommand? {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        var copy = self
        if text == Self.oldMute {
            copy.command = BuiltInCommand.toggleMute.text
        } else if let match = text.wholeMatch(of: #/osascript -e 'display notification "(?<message>[^"'\\]+)"(?: with title "[^"'\\]*")?'/#) {
            copy.command = BuiltInCommand.notify(String(match.message)).text
        } else {
            return nil
        }
        return copy
    }

    private static let oldMute = "osascript -e 'set volume output muted (not (output muted of (get volume settings)))'"

    /// The ready-made ones, as long as nobody has changed them, went through
    /// `osascript` up to build 25.
    static func updated(_ saved: [RemoteCommand]) -> [RemoteCommand] {
        saved.map { command in
            switch command.id {
            case "cmd_mute_audio":
                return command.withoutScript ?? command
            case "cmd_say_hello" where command.command == "osascript -e 'display notification \"Hello from Domo!\" with title \"Domo\"'":
                return defaultCommands.first { $0.id == command.id } ?? command
            default:
                return command
            }
        }
    }
}
