//
//  PanelButtons.swift
//  Domo
//
//  The row of buttons under the phone in the menu bar panel, and the choice of
//  them in the settings.
//

import SwiftUI

nonisolated enum PanelButton: String, CaseIterable, Identifiable, Sendable {
    case screen, ring, clipboard, files, lock, scan, photo

    static let key = "domo_panel_buttons"
    /// More of them wouldn't leave room for their names.
    static let most = 5
    static let usual = store([.screen, .ring, .clipboard, .files, .lock])

    var id: Self { self }

    var title: String {
        switch self {
        case .screen: "Screen"
        case .ring: "Ring"
        case .clipboard: "Clipboard"
        case .files: "Files"
        case .lock: "Lock"
        case .scan: "Scan"
        case .photo: "Photo"
        }
    }

    /// Where there's room for it.
    var name: String {
        switch self {
        case .screen: "Phone Screen"
        case .ring: "Ring Phone"
        case .clipboard: "Send Clipboard"
        case .files: "Send Files"
        case .lock: "Lock Phone"
        case .scan: "Scan Document"
        case .photo: "Take Photo"
        }
    }

    var symbol: String {
        switch self {
        case .screen: "iphone.gen3"
        case .ring: "speaker.wave.3"
        case .clipboard: "doc.on.clipboard"
        case .files: "paperplane"
        case .lock: "lock"
        case .scan: "doc.viewfinder"
        case .photo: "camera"
        }
    }

    /// Always in the same order, whichever was chosen first.
    static func chosen(in stored: String) -> [PanelButton] {
        let names = Set(stored.split(separator: ",").map(String.init))
        return Array(allCases.filter { names.contains($0.rawValue) }.prefix(most))
    }

    static func store(_ buttons: [PanelButton]) -> String { buttons.map(\.rawValue).joined(separator: ",") }

    /// What's stored after a click on it. Nothing changes when the row is full.
    static func toggled(_ button: PanelButton, in stored: String) -> String {
        let old = chosen(in: stored)
        if old.contains(button) { return store(old.filter { $0 != button }) }
        return old.count < most ? store(chosen(in: store(old + [button]))) : stored
    }
}

/// Settings › General › Menu bar panel.
struct PanelSettings: View {
    @AppStorage(MenuPanel.settingKey) private var panelCloses = true
    @AppStorage(PanelButton.key) private var stored = PanelButton.usual

    var body: some View {
        let chosen = PanelButton.chosen(in: stored), isFull = chosen.count >= PanelButton.most
        Section("Menu bar panel") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Buttons")
                    Spacer()
                    Text("\(chosen.count) of \(PanelButton.most)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(PanelButton.allCases) { button in
                        let isShown = chosen.contains(button)
                        ChoiceTile(name: button.name, symbol: button.symbol, isShown: isShown) { stored = PanelButton.toggled(button, in: stored) }
                            .disabled(isFull && !isShown)
                    }
                }
                Text(isFull ? "To show another one, leave one out first." : "Those that a phone can't do are left out by themselves.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            Toggle(isOn: $panelCloses) {
                Text("Close it when something is done")
                Text("After a call, a message, a copied code, or when something opens in a window. Music buttons and dismissing single notifications leave it open.")
            }
        }
    }
}
