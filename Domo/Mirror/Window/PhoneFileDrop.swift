//
//  PhoneFileDrop.swift
//  Domo
//
//  Files dropped on a mirror window: apps are installed, anything else goes to
//  the phone's Downloads. KDE Connect sends them when it is connected, as it
//  shows progress on both sides; adb does otherwise.
//

import AppKit

enum PhoneFileDrop {
    static func take(_ files: [URL], in session: MirrorSession, note: @escaping (MirrorWindowModel.Note?) -> Void) {
        let apps = files.filter { $0.pathExtension.lowercased() == "apk" }
        let others = files.filter { !apps.contains($0) }
        if !others.isEmpty { send(others, in: session, note: note) }
        if !apps.isEmpty { install(apps, in: session, note: note) }
    }

    private static func count(_ files: [URL]) -> String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) files" }

    private static func send(_ files: [URL], in session: MirrorSession, note: @escaping (MirrorWindowModel.Note?) -> Void) {
        let link = session.link
        if let device = DomoAppModel.shared.connectedDevices.first(where: { $0.id == link.known.deviceId }) {
            device.sendFiles(files)
            note(.init(text: "Sending \(count(files))", symbol: "paperplane"))
            return
        }
        guard let serial = link.route?.serial else { return }
        let client = PhoneLinkCenter.shared.client
        note(.init(text: "Copying \(count(files))…", symbol: "paperplane", isBusy: true))
        Task {
            do {
                try await MacPower.awake(for: .files) {
                    for file in files {
                        let path = "/sdcard/Download/\(file.lastPathComponent)"
                        try await Background.run { try client.push(contentsOf: file, to: path, on: serial) }
                        session.send(.scanFile(path))
                    }
                }
                note(.init(text: "Copied to Downloads", symbol: "checkmark"))
            } catch {
                note(.init(text: "Couldn't copy: \(error.localizedDescription)", symbol: "exclamationmark.triangle"))
            }
        }
    }

    private static func install(_ files: [URL], in session: MirrorSession, note: @escaping (MirrorWindowModel.Note?) -> Void) {
        let alert = NSAlert()
        alert.messageText = files.count == 1 ? "Install “\(files[0].lastPathComponent)” on \(session.link.name)?" : "Install \(files.count) apps on \(session.link.name)?"
        alert.informativeText = "Only install apps from sources you trust."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, let serial = session.link.route?.serial else { return }

        let client = PhoneLinkCenter.shared.client
        note(.init(text: "Installing \(count(files))…", symbol: "square.and.arrow.down", isBusy: true))
        Task {
            do {
                for file in files {
                    try await Background.run {
                        let path = "/data/local/tmp/domo-\(UInt32.random(in: 0 ... .max)).apk"
                        defer { _ = try? client.shell("rm -f \(path)", on: serial) }
                        try client.push(contentsOf: file, to: path, on: serial)
                        try client.run("pm install -r \(path)", on: serial, timeout: 180)
                    }
                }
                note(.init(text: "Installed \(count(files))", symbol: "checkmark"))
                MirrorCenter.shared.catalog(for: session.link).refresh(force: true)
            } catch {
                note(.init(text: "Couldn't install: \(error.localizedDescription)", symbol: "exclamationmark.triangle"))
            }
        }
    }
}
