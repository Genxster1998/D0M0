//
//  MirrorCover.swift
//  Domo
//
//  What a mirror window says while there is no picture, and small notes over
//  the picture when there is.
//

import AppKit
import SwiftUI

struct MirrorCover: View {
    let model: MirrorWindowModel

    private var session: MirrorSession { model.session }

    var body: some View {
        ZStack(alignment: .bottom) {
            switch session.phase {
            case .live:
                if delay != nil { Rectangle().fill(.black.opacity(0.45)) }
            case .connecting:
                message(waiting, isBusy: true)
            case .reconnecting:
                Rectangle().fill(.black.opacity(0.45))
            case .appClosed:
                message("\(session.title) closed", button: "Open Again")
            case .failed(let reason):
                message(reason, button: "Try Again")
            }
            VStack(spacing: 6) {
                if let note = model.note {
                    Button {
                        if !note.files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(note.files) }
                    } label: {
                        NoteLabel(text: note.text, symbol: note.isBusy ? nil : note.symbol)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
                if let delay { NoteLabel(text: delay, symbol: nil) }
            }
            .padding(10)
            if let numbers = session.numbers {
                NumbersLabel(numbers: numbers, latency: session.link.latency)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
            // The title bar has it otherwise.
            if let since = session.recordingSince, model.bar != .beside {
                RecordingMark(since: since) { model.perform(.record) }
                    .modifier(NoteBox())
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.settings.railSide == .left ? .topTrailing : .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: model.note)
    }

    /// Why the picture stands still.
    private var delay: String? {
        switch session.phase {
        case .live where session.content.app != nil && session.link.waker.isAsleep: "Waking the phone…"
        case .reconnecting: waiting
        default: nil
        }
    }

    private var waiting: String {
        let link = session.link
        if !link.isOnline { return DomoService.shared.shizukuPlugin.request(for: link) ?? PhoneLinkCenter.shared.obstacle ?? link.problem ?? "Looking for \(link.name)…" }
        if session.phase == .reconnecting { return "Reconnecting…" }
        return session.content.app.map { "Opening \($0.name)…" } ?? "Starting…"
    }

    private func message(_ text: String, isBusy: Bool = false, button: String? = nil) -> some View {
        VStack(spacing: 10) {
            if let app = session.content.app {
                AppIcon(app: app, catalog: MirrorCenter.shared.catalog(for: session.link), size: 44)
            } else {
                Group {
                    if isBusy { WaitingMascot() } else { Mascot() }
                }
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 64, height: 38)
                .accessibilityHidden(true)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if isBusy { ProgressView().controlSize(.small) }
            if let button {
                Button(button, action: model.startOver)
                    .mainButton()
                    .compactControls()
            }
        }
        .tint(Appearance.shared.tintColor)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: Appearance.shared.isBlack ? 0 : 0.09))
        // Dark like a phone that is off, in light windows too.
        .environment(\.colorScheme, .dark)
    }
}

/// A line of text over the picture.
struct NoteLabel: View {
    let text: String
    /// Nil shows that something is going on.
    let symbol: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(text).lineLimit(2)
        }
        .font(.caption.weight(.medium))
        .padding(.vertical, 6)
        .modifier(NoteBox())
    }
}

/// What the picture is like right now, for whoever tries out settings.
private struct NumbersLabel: View {
    let numbers: MirrorRun.Numbers
    let latency: TimeInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(numbers.lines(latency: latency), id: \.self) { Text($0) }
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .lineLimit(1)
        .padding(.vertical, 5)
        .modifier(NoteBox())
    }
}

/// Keeps white text readable on whatever the phone shows.
struct NoteBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .background(.black.opacity(0.78), in: .rect(cornerRadius: GlassMetrics.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: GlassMetrics.panelRadius).strokeBorder(.white.opacity(0.16)))
            .environment(\.colorScheme, .dark)
    }
}
