//
//  QuickTilesPanel.swift
//  Domo
//
//  The phone's quick settings on the Overview.
//

import SwiftUI

struct QuickTilesPanel: View {
    let link: PhoneLink
    /// Those that aren't shown, with commas between them.
    @AppStorage("domo_quick_tiles_hidden") private var hidden = "airplane,nfc"
    @State private var question: QuickTile?

    private var quick: QuickSettings { link.quick }
    private var hiddenTiles: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }
    private var known: [QuickTile] { QuickTile.allCases.filter { quick.states[$0] != nil } }

    var body: some View {
        let shown = known.filter { !hiddenTiles.contains($0.rawValue) }
        GlassSection("Quick Tiles", footer: quick.problem) {
            if !known.isEmpty { chooser }
        } content: {
            Group {
                if known.isEmpty {
                    Text(DomoService.shared.shizukuPlugin.request(for: link) ?? (link.isSearching ? "Looking for \(link.name)…" : "Wi-Fi, Bluetooth, the flashlight and more show up here once Domo can reach \(link.name)."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .glassRow()
                } else if shown.isEmpty {
                    Text("All of them are hidden. Choose some with “…”.")
                        .foregroundStyle(.secondary)
                        .glassRow()
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 6)], spacing: 6) {
                        ForEach(shown) { tile($0) }
                    }
                    .padding(8)
                }
            }
        }
        .keepsConnected(link)
        .task(id: link.isOnline) { if link.isOnline { await quick.follow() } }
        .confirmationDialog(question.map { ask(about: $0) } ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                            presenting: question) { tile in
            Button(isOn(tile) ? "Turn Off" : "Turn On", role: .destructive) { toggle(tile) }
        } message: { _ in
            Text("Domo may lose its connection to the phone, and so may everything that is online through it, this Mac included. You'd have to undo it on the phone.")
        }
    }

    private func isOn(_ tile: QuickTile) -> Bool { quick.states[tile] == true }
    private func ask(about tile: QuickTile) -> String { "Turn \(isOn(tile) ? "off" : "on") \(tile.title) on \(link.name)?" }

    private func tile(_ tile: QuickTile) -> some View {
        TileButton(title: tile.shortTitle, symbol: tile.symbol(isOn: isOn(tile)), help: ask(about: tile).replacingOccurrences(of: "?", with: ""),
                   isOn: isOn(tile), isBusy: quick.waiting.contains(tile)) {
            if tile.mayCutOff(turningOn: !isOn(tile), over: link.route?.network) { question = tile } else { toggle(tile) }
        }
        .disabled(!quick.canSwitch(tile))
        .accessibilityValue(isOn(tile) ? "On" : "Off")
    }

    private func toggle(_ tile: QuickTile) {
        let quick = self.quick
        Task { await quick.toggle(tile) }
    }

    private var chooser: some View {
        Menu {
            ForEach(known) { tile in
                Toggle(isOn: Binding(get: { !hiddenTiles.contains(tile.rawValue) }, set: { show($0, tile) })) {
                    Label(tile.title, systemImage: tile.symbol(isOn: true))
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 18, height: 12)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Choose the tiles")
        .accessibilityLabel("Choose the tiles")
    }

    private func show(_ isShown: Bool, _ tile: QuickTile) {
        var new = hiddenTiles
        if isShown { new.remove(tile.rawValue) } else { new.insert(tile.rawValue) }
        hidden = new.sorted().joined(separator: ",")
    }
}
