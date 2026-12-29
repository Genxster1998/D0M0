//
//  AndroidIcons.swift
//  Domo
//
//  Every app's name and icon, as Android itself has them. Only a program that
//  runs on the phone can ask for those, and adb may run one without root. This
//  one is phone/AppIcons.java.
//

import CryptoKit
import Foundation

nonisolated enum AndroidIcons {
    /// Nil if the app came without it.
    static let program: PhoneProgram? = {
        let name = "app-icons"
        guard let file = PhoneProgram.bundledFile(name), let data = try? Data(contentsOf: file) else { return nil }
        let sum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return PhoneProgram(resource: name, path: "/data/local/tmp/domo-app-icons.jar", checksum: sum)
    }()

    /// Of these packages, or of everything that the home screen has.
    static func read(_ packages: [String] = [], from serial: String, adb: ADBClient) throws -> [LauncherIcon] {
        guard let program else { throw ScrcpyFailure.missingFromApp }
        return try program.installing(on: serial, adb: adb) {
            let result = try adb.shell(command(for: packages, with: program), on: serial, timeout: 60)
            if result.status == PhoneProgram.isMissing { throw ScrcpyFailure.notInstalled }
            // Some are better than none.
            let icons = parse(result.output)
            guard result.status == 0 || !icons.isEmpty else {
                let reason = result.errorText.split(whereSeparator: \.isNewline).first.map(String.init)
                throw ADBFailure.commandFailed(reason ?? "The phone answered with error \(result.status).")
            }
            return icons
        }
    }

    static func command(for packages: [String], with program: PhoneProgram) -> String {
        (["\(program.check)export CLASSPATH=\(program.path); exec app_process / domo.AppIcons"] + packages.map(ADBClient.quote)).joined(separator: " ")
    }

    /// The component, the name and the picture of each app, all of them after
    /// their length in four bytes, the highest first.
    static func parse(_ answer: Data) -> [LauncherIcon] {
        var rest = answer[...]
        // Nil at the end, and for something that was cut off.
        func next() -> Data? {
            guard rest.count >= 4 else { return nil }
            let length = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard rest.count - 4 >= length else { return nil }
            let block = Data(rest.dropFirst(4).prefix(length))
            rest = rest.dropFirst(4 + length)
            return block
        }
        var icons: [LauncherIcon] = []
        while let component = next(), let name = next(), let picture = next() {
            let parts = String(decoding: component, as: UTF8.self).split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { break }
            icons.append(LauncherIcon(package: parts[0], activity: PhoneApp.fullName(of: parts[1], in: parts[0]),
                                      name: String(decoding: name, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                                      icon: picture.isEmpty ? nil : picture))
        }
        return icons
    }
}
