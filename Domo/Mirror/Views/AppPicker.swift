//
//  AppPicker.swift
//  Domo
//
//  The phone's apps as a grid of icons, to open one in a window of its own.
//

import SwiftUI

struct AppIcon: View {
    let app: PhoneApp
    let catalog: AppCatalog
    var size: CGFloat = 34

    /// How much of an icon's width its shape has. The rest is a margin.
    nonisolated static let share: CGFloat = 0.88
    /// Of its corners, as a part of the shape's width.
    nonisolated static let roundness: CGFloat = 0.18

    /// The same every time for the same app.
    static func hue(for app: PhoneApp) -> Double {
        Double(app.package.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31 &+ $1.value) % 360 }) / 360
    }

    var body: some View {
        if let image = catalog.icon(for: app.package) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            let side = size * Self.share
            RoundedRectangle(cornerRadius: side * Self.roundness)
                .fill(Color(hue: Self.hue(for: app), saturation: 0.45, brightness: 0.62))
                .frame(width: side, height: side)
                .overlay {
                    Text(app.name.prefix(1).uppercased())
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
        }
    }
}

/// What else can be done with an app, in its menu.
struct AppActions {
    var isEnabled = true
    let open: (PhoneApp) -> Void
    let showSettings: (PhoneApp) -> Void
    let uninstall: (PhoneApp) -> Void
}

/// An icon with its name, lit up under the pointer.
struct AppTile: View {
    let app: PhoneApp
    let catalog: AppCatalog
    var size: CGFloat = 34
    var actions: AppActions?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                AppIcon(app: app, catalog: catalog, size: size)
                Text(app.name)
                    .font(.caption2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity)
            .background(.primary.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: GlassMetrics.panelRadius))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Open \(app.name) in a window")
        .contextMenu {
            if let actions {
                Button("Open", systemImage: "macwindow") { actions.open(app) }
                Button("Show in Settings", systemImage: "gearshape") { actions.showSettings(app) }
                    .disabled(!actions.isEnabled)
                // Those that came with the phone can only be turned off, in its settings.
                if catalog.removable.contains(app.package) {
                    Divider()
                    Button("Uninstall…", systemImage: "trash", role: .destructive) { actions.uninstall(app) }
                        .disabled(!actions.isEnabled)
                }
            }
        }
    }
}

struct AppGrid: View {
    let apps: [PhoneApp]
    let catalog: AppCatalog
    var size: CGFloat = 34
    var actions: AppActions?
    let onPick: (PhoneApp) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: size * 1.95, maximum: size * 2.6), spacing: 2)], spacing: 2) {
            ForEach(apps) { app in
                AppTile(app: app, catalog: catalog, size: size, actions: actions) { onPick(app) }
            }
        }
    }
}

extension AppCatalog {
    func matching(_ search: String) -> [PhoneApp] {
        let words = search.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return apps }
        let found = apps.filter { $0.name.localizedStandardContains(words) || $0.package.localizedCaseInsensitiveContains(words) }
        // What starts with it is most likely meant.
        return found.filter { $0.name.lowercased().hasPrefix(words.lowercased()) } + found.filter { !$0.name.lowercased().hasPrefix(words.lowercased()) }
    }
}

/// The grid with a search field, in the popover of a mirror window.
struct AppPicker: View {
    let link: PhoneLink
    let onPick: (PhoneApp) -> Void
    @State private var search = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        let catalog = MirrorCenter.shared.catalog(for: link)
        let found = catalog.matching(search)
        VStack(spacing: 0) {
            SearchField(text: $search, prompt: "Open an app")
                .focused($isSearching)
                .onSubmit { if let first = found.first { onPick(first) } }
                .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if search.isEmpty, !catalog.recentApps.isEmpty {
                        AppGrid(apps: Array(catalog.recentApps.prefix(4)), catalog: catalog, onPick: onPick)
                        Divider()
                    }
                    AppGrid(apps: found, catalog: catalog, onPick: onPick)
                }
                .padding(8)
            }
            .overlay {
                if found.isEmpty {
                    if catalog.isLoading { ProgressView().controlSize(.small) } else {
                        Text(search.isEmpty ? catalog.problem ?? "No apps yet" : "No app is called that")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(width: 350, height: 400)
        .compactControls()
        .tint(Appearance.shared.tintColor)
        .onAppear {
            isSearching = true
            catalog.refresh()
        }
    }
}

/// A compact, squared-off search field.
struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 7)
        .frame(height: 24)
        .glassCapsule()
    }
}
