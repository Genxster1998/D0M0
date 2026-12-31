//
//  ShizukuOffer.swift
//  Domo
//
//  The way to a phone's screen and apps that needs no adb.
//

import SwiftUI

struct ShizukuOffer: View {
    let deviceId: String
    /// Then it's the owner's turn.
    private var hasAsked: Bool { DomoService.shared.shizukuPlugin.asked.contains(deviceId) }

    var body: some View {
        let state = DomoService.shared.shizukuPlugin.states[deviceId]
        GlassSection("Without adb, through Shizuku") {
            HStack(spacing: 8) {
                Image(systemName: RouteKind.shizuku.symbol)
                    .foregroundStyle(AnyShapeStyle.mark)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(advice(state))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let state, state.isWorthAsking {
                    Button(hasAsked ? "Ask Again" : "Ask the Phone") {
                        DomoService.shared.shizukuPlugin.ask(deviceId)
                    }
                    .fixedSize()
                }
            }
            .glassRow()
        }
    }

    private func advice(_ state: ShizukuState?) -> String {
        guard let state else { return "Needs Domo on the phone, in place of the KDE Connect app, and Shizuku." }
        return hasAsked && state.isWorthAsking ? "Look at the phone, and allow it there." : state.advice
    }
}
