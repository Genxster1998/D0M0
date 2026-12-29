//
//  CommandsPane.swift
//  Domo
//
//  Shell commands the paired phone may run on this Mac.
//

import SwiftUI

struct CommandsPane: View {
    let device: DeviceViewModel
    @State private var editing: RemoteCommand?
    @State private var commandToDelete: RemoteCommand?
    @AppStorage(RunCommandPlugin.shortcutsKey) private var shareShortcuts = false

    var body: some View {
        GlassPage("Commands", subtitle: "\(device.name) can run these on this Mac, from Run Command in \(device.phoneApp).") {
            Button("Add Command…") {
                editing = RemoteCommand(name: "", command: "")
            }
            .glassButton()
        } content: {
            GlassSection("On this Mac", footer: "Commands run as your user account, so only add ones you trust.") {
                if device.commands.isEmpty {
                    Label("No commands yet.", systemImage: "terminal")
                        .foregroundStyle(.secondary)
                        .glassRow()
                } else {
                    ForEach(Array(device.commands.enumerated()), id: \.element.id) { index, command in
                        if index > 0 { RowDivider() }
                        row(for: command)
                            .glassRow()
                    }
                }
            }

            GlassSection("Shortcuts") {
                Toggle(isOn: $shareShortcuts) {
                    Text("Show my Shortcuts on the phone")
                    Text("Lists every shortcut from the Shortcuts app in Run Command, so \(device.name) can run them on this Mac.")
                }
                .toggleStyle(CompactToggleStyle())
                .onChange(of: shareShortcuts) {
                    DomoService.shared.runCommandPlugin.refreshShortcuts()
                }
                .glassRow()
            }
        }
        .sheet(item: $editing) { command in
            CommandEditor(command: command) { device.saveCommand($0) }
        }
        .confirmationDialog(
            "Delete “\(commandToDelete?.name ?? "")”?",
            isPresented: Binding(get: { commandToDelete != nil }, set: { if !$0 { commandToDelete = nil } }),
            presenting: commandToDelete
        ) { command in
            Button("Delete", role: .destructive) { device.deleteCommand(id: command.id) }
        }
    }

    private func row(for command: RemoteCommand) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(command.name)
                Text(command.command)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Run") { device.executeCommand(id: command.id) }
                .glassButton()
            Menu {
                Button("Edit…") { editing = command }
                Button("Delete…", role: .destructive) { commandToDelete = command }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .bareButtons()
            .fixedSize()
            .accessibilityLabel("More for \(command.name)")
        }
        .contextMenu {
            Button("Run") { device.executeCommand(id: command.id) }
            Button("Edit…") { editing = command }
            Divider()
            Button("Delete…", role: .destructive) { commandToDelete = command }
        }
    }
}

private struct CommandEditor: View {
    @State var command: RemoteCommand
    let onSave: (RemoteCommand) -> Void
    @Environment(\.dismiss) private var dismiss

    private var isNew: Bool { command.name.isEmpty && command.command.isEmpty }
    private var canSave: Bool {
        !command.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !command.command.trimmingCharacters(in: .whitespaces).isEmpty
    }

    init(command: RemoteCommand, onSave: @escaping (RemoteCommand) -> Void) {
        _command = State(initialValue: command)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(isNew ? "New Command" : "Edit Command")
                    .font(.headline)
                TextField("Name", text: $command.name, prompt: Text("Name, such as Sleep Display"))
                    .compactField()
                TextField("Command", text: $command.command, prompt: Text("pmset displaysleepnow"), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(4...10)
                    .padding(8)
                    .glassCapsule()
                if command.opensScriptEditor {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("macOS opens Script Editor when you click a notification from osascript.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                        if let better = command.withoutScript {
                            Button("Show It from Domo Instead") { command = better }
                                .glassButton()
                        } else {
                            Text("“\(BuiltInCommand.notify("Your text").text)” shows one from Domo.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption)
                }
            }
            .padding(16)

            HStack {
                Text(BuiltInCommand(command.command) == nil ? "Runs with /bin/sh" : "Done by Domo itself")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(command)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .mainButton()
                .disabled(!canSave)
            }
            .padding([.horizontal, .bottom], 16)
        }
        .frame(width: 420)
        .compactControls()
    }
}

#if DEBUG
#Preview {
    CommandsPane(device: .mockConnectedPhone())
        .frame(width: 760, height: 480)
}
#endif
