//
//  PageStrip.swift
//  Domo
//
//  The pages of a scan under each other, with the camera at the end, and what
//  they are saved as. A page can be dragged to another place, or to any app.
//

import SwiftUI
import UniformTypeIdentifiers

struct PageStrip: View {
    let model: ScanModel

    static let width: CGFloat = 132

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.pages) { page in
                            PageTile(model: model, page: page, number: model.number(of: page))
                                .onDrag { model.provider(for: page) }
                                .onDrop(of: [.scanPage], delegate: PageDrop(model: model, page: page))
                        }
                        ForEach(0..<model.pending, id: \.self) { _ in WaitingTile() }
                        CameraTile(isOn: model.selection == nil) { model.select(nil) }
                            .id("camera")
                    }
                    .padding(10)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.pages.map(\.id))
                }
                .scrollIndicators(.never)
                // The newest page should be in sight.
                .onChange(of: model.pages.count) { withAnimation { scroller.scrollTo("camera", anchor: .bottom) } }
                .onChange(of: model.selection) {
                    if let selection = model.selection { withAnimation { scroller.scrollTo(selection) } }
                }
            }
            Divider()
            footer
        }
    }

    private var footer: some View {
        @Bindable var model = model
        return HStack(spacing: 4) {
            Picker("Save as", selection: $model.format) {
                ForEach(ScanFormat.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .buttonStyle(.bordered)
            .menuText()
            .fixedSize()
            if model.isSaved {
                Button { model.startNew() } label: { Text("New").frame(maxWidth: .infinity) }
                    .mainButton()
                    .hoverLabel("Start a New Scan (⌘N)", at: .top)
            } else {
                Button { _ = model.press(.save) } label: { Text("Save").frame(maxWidth: .infinity) }
                    .mainButton()
                    .disabled(model.isSaving)
                    .hoverLabel("Save (⌘S)", at: .top)
            }
        }
        .padding(7)
    }
}

/// Moves the page that is dragged to where the pointer is.
private struct PageDrop: DropDelegate {
    let model: ScanModel
    let page: ScanPage

    func validateDrop(info: DropInfo) -> Bool { model.dragged != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropEntered(info: DropInfo) { if let dragged = model.dragged { model.move(dragged, to: page.id) } }

    func performDrop(info: DropInfo) -> Bool {
        model.dragged = nil
        return true
    }
}

private struct PageTile: View {
    let model: ScanModel
    let page: ScanPage
    let number: Int
    @State private var isHovered = false

    var body: some View {
        let isSelected = model.selection == page.id
        VStack(spacing: 3) {
            thumbnail
                .overlay {
                    RoundedRectangle(cornerRadius: GlassMetrics.innerRadius)
                        .strokeBorder(isSelected ? AnyShapeStyle.mark : AnyShapeStyle(.separator), lineWidth: isSelected ? 2 : 1)
                }
                .overlay(alignment: .topTrailing) {
                    if isHovered { deleteButton }
                }
            Text("\(number)")
                .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { model.select(page.id) }
        .contextMenu { PageMenu(model: model, page: page) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.mode == .photo ? "Photo \(number)" : "Page \(number)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(page.id) }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let face = model.faces[page.id] {
            Image(decorative: face.thumbnail, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(.rect(cornerRadius: GlassMetrics.innerRadius))
                .frame(maxHeight: 150)
        } else {
            WaitingTile()
        }
    }

    private var deleteButton: some View {
        Button { model.delete(page.id) } label: {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(.black.opacity(0.7), in: .rect(cornerRadius: GlassMetrics.innerRadius))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(4)
        .hoverLabel("Delete", at: .trailing)
        .accessibilityLabel("Delete")
    }
}

/// A picture that isn't a page yet.
private struct WaitingTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: GlassMetrics.innerRadius)
            .fill(.primary.opacity(0.06))
            .overlay { ProgressView().controlSize(.small) }
            .frame(height: 90)
    }
}

private struct CameraTile: View {
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.innerRadius)
        Button(action: action) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isOn ? AnyShapeStyle.mark : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(.primary.opacity(isHovered ? 0.1 : 0.05), in: shape)
                .overlay {
                    shape.strokeBorder(isOn ? AnyShapeStyle.mark : AnyShapeStyle(.separator),
                                       style: StrokeStyle(lineWidth: isOn ? 2 : 1, dash: isOn ? [] : [4, 3]))
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .hoverLabel("Next Page", at: .trailing)
        .accessibilityLabel("Next page")
    }
}

/// What can be done with one page.
struct PageMenu: View {
    let model: ScanModel
    let page: ScanPage

    var body: some View {
        Section {
            Picker("Looks", selection: Binding(get: { page.look }, set: { model.setLook($0, of: page.id) })) {
                ForEach(PageLook.allCases) { look in
                    Label(look.title, systemImage: look.symbol).tag(look)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if model.pages.count > 1 {
                Button("\(page.look.title) for All Pages", systemImage: "square.stack") { model.setLookOfAll(page.look) }
            }
        }
        Section {
            Button("Turn Left", systemImage: "rotate.left") { model.turn(page.id, by: -1) }
            Button("Turn Right", systemImage: "rotate.right") { model.turn(page.id, by: 1) }
            Button("Set Corners…", systemImage: "crop") {
                model.select(page.id)
                model.startCrop()
            }
        }
        Section {
            Button("Copy", systemImage: "doc.on.doc") {
                model.select(page.id)
                model.copy()
            }
            Button("Copy Text", systemImage: "text.viewfinder") {
                model.select(page.id)
                model.copyText()
            }
        }
        Section {
            Button("Delete", systemImage: "trash", role: .destructive) { model.delete(page.id) }
        }
    }
}
