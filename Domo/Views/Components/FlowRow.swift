//
//  FlowRow.swift
//  Domo
//

import SwiftUI

/// Puts views next to each other, and goes on below when a row is full.
nonisolated struct FlowRow: Layout {
    var spacing: CGFloat = 4
    /// Between rows, if it isn't the same.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, arrange(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        Self.places(for: subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing, lineSpacing: lineSpacing)
    }

    static func places(for sizes: [CGSize], width: CGFloat, spacing: CGFloat, lineSpacing: CGFloat? = nil) -> [CGRect] {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += height + (lineSpacing ?? spacing)
                height = 0
            }
            // Something wider than the row has to do with its width.
            places.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            height = max(height, size.height)
        }
        return places
    }
}
