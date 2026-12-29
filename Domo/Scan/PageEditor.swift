//
//  PageEditor.swift
//  Domo
//
//  One page on the stage: how it will be saved, or the photo behind it with
//  its corners to be moved.
//

import SwiftUI

struct PageStage: View {
    let model: ScanModel
    let page: ScanPage
    /// Shown pixel by pixel, to see whether it can be read.
    @State private var isLarge = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let face = model.faces[page.id] {
                let picture = Image(decorative: face.image, scale: 1).resizable().interpolation(.high)
                if isLarge {
                    ScrollView([.horizontal, .vertical]) {
                        picture.frame(width: face.size.width / scale, height: face.size.height / scale)
                    }
                    .defaultScrollAnchor(.center)
                } else {
                    picture
                        .aspectRatio(contentMode: .fit)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                        .padding(14)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .onTapGesture(count: 2) { isLarge.toggle() }
        .contextMenu { PageMenu(model: model, page: page) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.mode == .photo ? "Photo" : "Page \(model.number(of: page))")
        .accessibilityValue(model.text(of: page.id))
    }
}

struct PageTools: View {
    let model: ScanModel
    let page: ScanPage

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                ForEach(PageLook.allCases) { look in
                    IconButton(title: look.title, symbol: look.symbol, isOn: page.look == look, size: .medium, labelEdge: .top) {
                        model.setLook(look, of: page.id)
                    }
                }
            }
            line
            HStack(spacing: 1) {
                IconButton(title: "Turn Left", symbol: "rotate.left", size: .medium, labelEdge: .top) { model.turn(page.id, by: -1) }
                IconButton(title: "Turn Right (⌘R)", symbol: "rotate.right", size: .medium, labelEdge: .top) { model.turn(page.id, by: 1) }
                IconButton(title: "Set Corners", symbol: "crop", size: .medium, labelEdge: .top) { model.startCrop() }
            }
            line
            HStack(spacing: 1) {
                IconButton(title: "Copy (⌘C)", symbol: "doc.on.doc", size: .medium, labelEdge: .top) { model.copy() }
                IconButton(title: "Copy Text", symbol: "text.viewfinder", size: .medium, labelEdge: .top) { model.copyText() }
                IconButton(title: "Delete (⌫)", symbol: "trash", size: .medium, labelEdge: .top) { model.delete(page.id) }
            }
        }
        .toolPanel()
    }

    private var line: some View { Rectangle().fill(.separator).frame(width: 1, height: 20) }
}

// MARK: - Corners

struct CropTools: View {
    let model: ScanModel

    var body: some View {
        HStack(spacing: 6) {
            Button("Find the Page") { model.findCrop() }
                .disabled(model.crop?.image == nil || model.crop?.isLooking == true)
            Button("Whole Photo") { model.setCrop(.whole) }
            Spacer().frame(width: 14)
            Button("Cancel") { model.endCrop(keeping: false) }
            Button("Done") { model.endCrop(keeping: true) }
                .mainButton()
        }
        .controlSize(.regular)
        .toolPanel()
    }
}

struct CropStage: View {
    let model: ScanModel
    /// The corner that is being moved, and how far the pointer is from it.
    @State private var held: (corner: Int, offset: CGSize)?

    private static let space = "photo"

    var body: some View {
        GeometryReader { geometry in
            if let crop = model.crop {
                let size = fitted(crop.shape, into: geometry.size)
                photo(crop, size: size)
                    .frame(width: size.width, height: size.height)
                    .coordinateSpace(.named(Self.space))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private func photo(_ crop: ScanModel.Crop, size: CGSize) -> some View {
        if let image = crop.image {
            ZStack {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
                PageShape(corners: crop.corners, isInverted: true).fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                PageShape(corners: crop.corners).stroke(AnyShapeStyle.outline, lineWidth: 1.5)
                ForEach(0..<4, id: \.self) { index in
                    CornerHandle(isHeld: held?.corner == index)
                        .position(x: crop.corners[index].x * size.width, y: crop.corners[index].y * size.height)
                        .gesture(drag(index, size: size))
                        .accessibilityLabel(["Top left", "Top right", "Bottom right", "Bottom left"][index] + " corner")
                }
                if let held {
                    Loupe(image: image, corners: crop.corners, corner: held.corner, size: size)
                        .allowsHitTesting(false)
                }
            }
        } else {
            ProgressView().controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func drag(_ index: Int, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard var corners = model.crop?.corners else { return }
                if held == nil {
                    held = (index, CGSize(width: corners[index].x * size.width - value.startLocation.x, height: corners[index].y * size.height - value.startLocation.y))
                }
                let offset = held?.offset ?? .zero
                corners[index] = CGPoint(x: min(max((value.location.x + offset.width) / size.width, 0), 1), y: min(max((value.location.y + offset.height) / size.height, 0), 1))
                // Not across the others.
                if corners.isConvex { model.setCrop(corners) }
            }
            .onEnded { _ in held = nil }
    }
}

private struct CornerHandle: View {
    let isHeld: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: GlassMetrics.panelRadius)
            .fill(.white)
            .overlay { RoundedRectangle(cornerRadius: GlassMetrics.panelRadius).strokeBorder(AnyShapeStyle.mark, lineWidth: 2) }
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .scaleEffect(isHeld ? 0.7 : 1)
            .opacity(isHeld ? 0.6 : 1)
            // Easier to catch than it looks.
            .frame(width: 34, height: 34)
            .contentShape(.rect)
            .pointerStyle(isHeld ? .grabActive : .grabIdle)
    }
}

/// What's under a corner, larger, and beside it so that the pointer isn't in
/// the way.
private struct Loupe: View {
    let image: CGImage
    let corners: PageCorners
    let corner: Int
    /// Of the photo as it's shown.
    let size: CGSize

    private static let side: CGFloat = 116, power: CGFloat = 3.5

    var body: some View {
        let point = corners[corner], full = CGSize(width: size.width * Self.power, height: size.height * Self.power)
        let shape = RoundedRectangle(cornerRadius: Appearance.shared.corners.bar)
        // Toward the middle of the photo.
        let away = CGSize(width: point.x < 0.5 ? 84 : -84, height: point.y < 0.5 ? 84 : -84)
        ZStack(alignment: .topLeading) {
            Color.black
            Image(decorative: image, scale: 1).resizable()
                .overlay { PageShape(corners: corners).stroke(AnyShapeStyle.outline, lineWidth: 1.5) }
                .frame(width: full.width, height: full.height)
                .offset(x: Self.side / 2 - point.x * full.width, y: Self.side / 2 - point.y * full.height)
        }
        .frame(width: Self.side, height: Self.side, alignment: .topLeading)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.7), lineWidth: 1.5) }
        .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
        .position(x: point.x * size.width + away.width, y: point.y * size.height + away.height)
    }
}
