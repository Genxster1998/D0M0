//
//  PhotosPane.swift
//  Domo
//
//  The phone's photos and videos. Only small pictures of what's on the screen
//  are sent, until somebody opens, saves or drags one. Opening one leaves
//  nothing on the disk.
//

import AppKit
import SwiftUI

struct PhotosPane: View {
    let device: DeviceViewModel
    let store: PhotoStore
    @AppStorage("domo_photo_size") private var cell = 118.0
    @State private var filter = PhotoFilter.all
    @State private var months: [PhotoMonth] = []
    @State private var albums: [(name: String, count: Int)] = []
    @State private var shown: AnyHashable = 0
    @State private var selection: Set<PhonePhoto.ID> = []
    @State private var viewed: PhonePhoto?
    @State private var note: String?
    @State private var search = ""
    @State private var isSearching = false
    @FocusState private var isTyping: Bool

    init(device: DeviceViewModel) {
        self.device = device
        store = DomoService.shared.photosPlugin.store(for: device.id)
    }

    private struct Question: Hashable {
        let version: Int
        let filter: PhotoFilter
        let search: String
    }

    private var question: Question { Question(version: store.version, filter: filter, search: search) }
    private var chosen: [PhonePhoto] { store.photos.filter { selection.contains($0.id) } }

    var body: some View {
        Group {
            if !store.photos.isEmpty {
                ZStack {
                    VStack(spacing: 0) {
                        bar
                        Divider()
                        PhotoGrid(months: months, version: shown, store: store, cell: cell, selection: $selection, open: open, save: save)
                    }
                    // The grid stays where it was.
                    .opacity(viewed == nil ? 1 : 0)
                    .disabled(viewed != nil)
                    if months.isEmpty, !search.isEmpty { ContentUnavailableView.search(text: search) }
                    if viewed != nil { PhotoViewer(store: store, photos: months.flatMap(\.photos), shown: $viewed) { save([$0]) } }
                }
            } else {
                nothing
            }
        }
        .onChange(of: store.version) { if let viewed, !store.photos.contains(viewed) { self.viewed = nil } }
        .task { await store.watch() }
        .task(id: question) {
            let question = self.question, photos = store.photos
            guard let new = try? await Background.run({ (months: PhotoMonth.months(of: photos, in: question.filter, matching: SearchWords(question.search)), albums: PhotoMonth.albums(of: photos)) }),
                  !Task.isCancelled else { return }
            months = new.months
            albums = new.albums
            shown = question
            // The album may be gone.
            if new.months.isEmpty, question.filter != .all, question.search.isEmpty { filter = .all }
        }
    }

    @ViewBuilder
    private var nothing: some View {
        switch store.state {
        case .loading, .away:
            ProgressView().controlSize(.small)
        case .ready:
            ContentUnavailableView("No Photos", systemImage: "photo.on.rectangle", description: Text("There are none on \(device.name)."))
        case .unsupported:
            ContentUnavailableView("Needs Domo on the Phone", systemImage: "photo.on.rectangle",
                                   description: Text("Domo for Android 1.5 or newer sends small pictures of your photos, and whole ones when you open them."))
        case .silent:
            ContentUnavailableView {
                Label("No Answer", systemImage: "photo.on.rectangle")
            } description: {
                Text("Open Domo on \(device.name), and allow it to see your photos and videos.")
            } actions: {
                Button("Try Again") { store.refresh() }
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Show", selection: $filter) {
                    Text("All Photos").tag(PhotoFilter.all)
                    Text("Videos").tag(PhotoFilter.videos)
                }
                .pickerStyle(.inline)
                Picker("Albums", selection: $filter) {
                    ForEach(albums, id: \.name) { Text("\($0.name) (\($0.count))").tag(PhotoFilter.album($0.name)) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(filter.title)
            }
            .fixedSize()

            Text(note ?? status)
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if isSearching {
                SearchField(text: $search, prompt: "Name, album, month or year")
                    .focused($isTyping)
                    .frame(minWidth: 90, maxWidth: 210)
                    .onExitCommand(perform: endSearch)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            IconButton(title: isSearching ? "End the search" : "Search", symbol: isSearching ? "xmark" : "magnifyingglass") {
                if isSearching { endSearch() } else { startSearch() }
            }
            .background { Button("Search", action: startSearch).keyboardShortcut("f").hidden() }
            Slider(value: $cell, in: 70...240)
                .frame(width: 90)
                .controlSize(.mini)
                .accessibilityLabel("Size")
                .help("Size of the pictures")
            Button("Save") { save(chosen) }
                .disabled(selection.isEmpty || !store.progress.isEmpty)
                .help("Save to Downloads. You can also drag them to the Finder.")
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .frame(height: GlassMetrics.barHeight)
    }

    private var status: String {
        if !store.progress.isEmpty {
            let part = store.progress.values.reduce(0, +) / Double(store.progress.count)
            return "Getting \(store.progress.count == 1 ? "it" : "\(store.progress.count)")… \(part.formatted(.percent.precision(.fractionLength(0))))"
        }
        if !selection.isEmpty { return "\(selection.count) selected" }
        return months.reduce(0) { $0 + $1.photos.count }.formatted()
    }

    // MARK: - What's done

    private func startSearch() {
        withAnimation(.snappy(duration: 0.22)) { isSearching = true }
        // The field is there only after that.
        Task { isTyping = true }
    }

    private func endSearch() {
        search = ""
        withAnimation(.snappy(duration: 0.22)) { isSearching = false }
    }

    private func open(_ photos: [PhonePhoto]) {
        guard store.hasPreviews else { return tell("Update Domo on the phone to open photos.") }
        viewed = photos.first
    }

    private func save(_ photos: [PhonePhoto]) {
        Task {
            var last: URL?, failed: (any Error)?
            for photo in photos {
                do { last = try await store.save(photo) } catch { failed = error }
            }
            if let last { NSWorkspace.shared.activateFileViewerSelecting([last]) }
            tell(failed?.localizedDescription ?? (photos.count == 1 ? "Saved to Downloads" : "Saved \(photos.count) to Downloads"))
        }
    }

    private func tell(_ text: String) {
        note = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if note == text { note = nil }
        }
    }
}
