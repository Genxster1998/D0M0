//
//  QuietSettings.swift
//  Domo
//

import AppKit
import SwiftUI

/// Do Not Disturb on both.
struct QuietSettings: View {
    @AppStorage(QuietSync.mutesKey) private var mutes = true
    @AppStorage(QuietSync.syncKey) private var isInStep = false
    private let quiet = QuietSync.shared

    var body: some View {
        Section {
            Toggle(isOn: $mutes) {
                Text("Stay quiet while the phone does")
                Text("Its notifications still come to the list, but without a banner and sound, while Do Not Disturb is on there.")
            }
            Toggle(isOn: $isInStep) {
                Text("Turn it on and off on both")
                Text("macOS leaves this to the Shortcuts app, so it takes a few minutes to set up, once.")
            }
            if isInStep {
                step(1, "In Shortcuts, make two shortcuts with the action Set Focus: one that turns Do Not Disturb on, one that turns it off.",
                     copies: [("Name for On", QuietSync.shortcutOn), ("Name for Off", QuietSync.shortcutOff)])
                step(2, "Under Automation, make one for when Do Not Disturb is turned on, and one for off. Each opens a URL without asking.",
                     copies: [("URL for On", QuietSync.linkOn), ("URL for Off", QuietSync.linkOff)])
                LabeledContent {
                    Button("Open Shortcuts") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")) }
                    Button("Check") { quiet.look() }
                } label: {
                    if let has = quiet.hasShortcuts {
                        Label(has ? "Both shortcuts are there" : "The two shortcuts aren't there yet", systemImage: has ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(has ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    }
                }
            }
        } header: {
            Text("Do Not Disturb")
        } footer: {
            Text("For phones with Domo for Android.")
        }
        .onChange(of: isInStep, initial: true) { if isInStep { quiet.look() } }
    }

    private func step(_ number: Int, _ text: String, copies: [(title: String, text: String)]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(number). \(text)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(copies, id: \.text) { copy in
                    Button("Copy \(copy.title)", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copy.text, forType: .string)
                    }
                    .help(copy.text)
                }
            }
            .controlSize(.small)
        }
    }
}
