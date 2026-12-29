//
//  MirrorPlacement.swift
//  Domo
//
//  Where phone windows go: the first in the middle of the screen, and each next
//  one as close to that as it gets without covering another. Plain arithmetic,
//  in screen coordinates (y goes up).
//

import CoreGraphics

nonisolated enum MirrorPlacement {
    /// Between two windows.
    static let gap: CGFloat = 8
    /// Of the top of a covered window that stays in sight, to get it back by.
    static let handle: CGFloat = 28

    nonisolated struct Neighbour: Equatable {
        var frame: CGRect
        /// Somebody chose its place, so it stays there.
        var isFixed = false
    }

    nonisolated struct Plan: Equatable {
        var frame: CGRect
        /// Where other windows go to make room, by their number in the list.
        var moves: [Int: CGRect] = [:]
    }

    /// A place for one more window. `sizes` are the ones it may have, the one
    /// it should have first, and `rooms` are the screens, the one in use first.
    /// `more` is what it only stays clear of if there's a spot for that: it's
    /// better in front of Domo's main window than small or far away.
    static func plan(for sizes: [CGSize], beside others: [Neighbour], sparing more: [CGRect] = [], in rooms: [CGRect]) -> Plan {
        guard let size = sizes.first, let room = rooms.first else { return Plan(frame: .zero) }
        let frames = others.map(\.frame)
        if !more.isEmpty, let frame = spot(for: size, beside: frames + more, in: room) { return Plan(frame: frame) }
        if let frame = spot(for: size, beside: frames, in: room) { return Plan(frame: frame) }
        if let plan = sideBySide(size, with: others, in: room) { return plan }
        for other in rooms.dropFirst() {
            if let frame = spot(for: size, beside: frames, in: other) { return Plan(frame: frame) }
        }
        // Rather a bit smaller than on top of something.
        for size in sizes.dropFirst() {
            if let frame = spot(for: size, beside: frames, in: room) { return Plan(frame: frame) }
        }
        return Plan(frame: leastCovering(size, beside: frames, in: room))
    }

    /// The free spot nearest to a point, which is the middle of the room if not
    /// given. Nil when there's none.
    static func spot(for size: CGSize, near point: CGPoint? = nil, beside others: [CGRect], in room: CGRect) -> CGRect? {
        guard size.width <= room.width, size.height <= room.height else { return nil }
        let point = point ?? CGPoint(x: room.midX, y: room.midY)
        let wanted = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        // Either right there or at the edge of something: no spot in between is
        // any nearer. What's at the right comes first, for two as near.
        var xs = [wanted.x], ys = [wanted.y]
        for other in others {
            xs += [other.maxX + gap, other.minX - gap - size.width]
            ys += [other.maxY + gap, other.minY - gap - size.height]
        }
        xs += [room.minX, room.maxX - size.width]
        ys += [room.minY, room.maxY - size.height]

        var best: (frame: CGRect, distance: CGFloat)?
        for x in xs {
            for y in ys {
                let frame = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
                guard room.insetBy(dx: -1, dy: -1).contains(frame), !others.contains(where: { $0.intersects(frame) }) else { continue }
                // Next to each other rather than on top of each other.
                let distance = hypot(frame.minX - wanted.x, (frame.minY - wanted.y) * 1.5)
                if distance < (best?.distance ?? .infinity) - 1 { best = (frame, distance) }
            }
        }
        return best?.frame
    }

    /// One row around the middle, for windows that nobody chose a place for:
    /// together they may fit where there was no gap wide enough.
    private static func sideBySide(_ size: CGSize, with others: [Neighbour], in room: CGRect) -> Plan? {
        let here = others.indices.filter { others[$0].frame.intersects(room) }.sorted { others[$0].frame.midX < others[$1].frame.midX }
        let width = here.reduce(size.width) { $0 + others[$1].frame.width + gap }
        guard !here.isEmpty, width <= room.width, size.height <= room.height,
              here.allSatisfy({ !others[$0].isFixed && others[$0].frame.height <= room.height }) else { return nil }
        var x = (room.midX - width / 2).rounded()
        func next(_ size: CGSize) -> CGRect {
            defer { x += size.width + gap }
            return CGRect(x: x, y: (room.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
        var moves: [Int: CGRect] = [:]
        for index in here { moves[index] = next(others[index].frame.size) }
        return Plan(frame: next(size), moves: moves)
    }

    /// For a screen that is full: where it hides the least of the others, and
    /// if possible not their title bars.
    static func leastCovering(_ size: CGSize, beside others: [CGRect], in room: CGRect) -> CGRect {
        let size = CGSize(width: min(size.width, room.width), height: min(size.height, room.height))
        var xs = [room.midX - size.width / 2, room.minX, room.maxX - size.width]
        var ys = [room.midY - size.height / 2, room.minY, room.maxY - size.height]
        for other in others {
            xs += [other.maxX + gap, other.minX - gap - size.width, other.minX + handle, other.maxX - handle - size.width]
            ys += [other.maxY + gap, other.minY - gap - size.height, other.maxY - handle - size.height]
        }
        func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
            let shared = a.intersection(b)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        var best: (frame: CGRect, cost: CGFloat)?
        for x in xs {
            for y in ys {
                let frame = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
                guard room.insetBy(dx: -1, dy: -1).contains(frame) else { continue }
                let cost = others.reduce(hypot(frame.midX - room.midX, frame.midY - room.midY)) { sum, other in
                    let title = CGRect(x: other.minX, y: other.maxY - handle, width: other.width, height: handle)
                    return sum + area(frame, other) + area(frame, title) * 8
                }
                if cost < best?.cost ?? .infinity { best = (frame, cost) }
            }
        }
        return best?.frame ?? CGRect(origin: room.origin, size: size)
    }

    /// Rows around the middle of the screen, with windows as large as they can
    /// be. `sizes` tells what they are at a scale of up to 1.
    static func rows(in room: CGRect, sizes: (CGFloat) -> [CGSize]) -> [CGRect] {
        for step in 0...12 {
            let frames = lines(of: sizes(1 - CGFloat(step) * 0.05), in: room)
            if frames.allSatisfy({ room.insetBy(dx: -1, dy: -1).contains($0) }) { return frames }
        }
        // Far too many. The lower ones overlap then, but none is out of reach.
        return lines(of: sizes(0.4), in: room).map { frame in
            CGRect(x: frame.minX, y: min(max(frame.minY, room.minY), max(room.maxY - frame.height, room.minY)), width: frame.width, height: frame.height)
        }
    }

    private static func lines(of sizes: [CGSize], in room: CGRect) -> [CGRect] {
        var rows: [[CGSize]] = []
        var width: CGFloat = 0
        for size in sizes {
            if rows.isEmpty || width + gap + size.width > room.width {
                rows.append([size])
                width = size.width
            } else {
                rows[rows.count - 1].append(size)
                width += gap + size.width
            }
        }
        let heights = rows.map { row in row.map(\.height).max() ?? 0 }
        var top = room.midY + (heights.reduce(0, +) + gap * CGFloat(max(rows.count - 1, 0))) / 2
        var frames: [CGRect] = []
        for (row, height) in zip(rows, heights) {
            let width = row.reduce(gap * CGFloat(row.count - 1)) { $0 + $1.width }
            var x = room.midX - width / 2
            for size in row {
                frames.append(CGRect(x: x.rounded(), y: (top - height / 2 - size.height / 2).rounded(), width: size.width, height: size.height))
                x += size.width + gap
            }
            top -= height + gap
        }
        return frames
    }
}
