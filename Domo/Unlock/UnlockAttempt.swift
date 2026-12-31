//
//  UnlockAttempt.swift
//  Domo
//
//  One go at unlocking a phone, from the question for its PIN until it's open.
//  Its window shows what this says, and passes on what somebody does there.
//

import Foundation
import Observation

@Observable
final class UnlockAttempt {
    enum Phase: Equatable {
        case asking, checking, open, failed, closed
    }

    enum Move: Equatable {
        /// Somebody has started to type.
        case typing
        case code(String)
        /// It's open, or nobody wants it to be anymore.
        case over
    }

    let name: String
    let canSave: Bool
    private(set) var phase = Phase.asking
    /// How many didn't open it. The window shakes at each of them.
    private(set) var refusals = 0
    /// What went wrong.
    private(set) var problem: String?
    /// Below the good news.
    var note: String?
    var saves = false
    /// It's the saved one, so there's nothing to type.
    private(set) var usesSaved = false
    @ObservationIgnored var isShown = false
    @ObservationIgnored private var hasTyped = false
    @ObservationIgnored private let moves: AsyncStream<Move>
    @ObservationIgnored private let making: AsyncStream<Move>.Continuation

    init(name: String, canSave: Bool) {
        self.name = name
        self.canSave = canSave
        (moves, making) = AsyncStream.makeStream(of: Move.self)
    }

    // MARK: - From the window

    func type() {
        guard phase == .asking, !hasTyped else { return }
        hasTyped = true
        making.yield(.typing)
    }

    func submit(_ code: String) {
        guard phase == .asking, !code.isEmpty else { return }
        check()
        making.yield(.code(code))
    }

    func close() {
        phase = .closed
        making.yield(.over)
    }

    // MARK: - From the phone

    func next() async -> Move {
        for await move in moves { return move }
        return .over
    }

    func check(saved: Bool = false) {
        guard phase == .asking else { return }
        usesSaved = saved
        problem = nil
        phase = .checking
    }

    /// Connected, and there's no saved one.
    func ask() {
        guard phase == .checking else { return }
        usesSaved = false
        phase = .asking
    }

    func refuse(_ reason: String? = nil) {
        guard phase == .checking else { return }
        refusals += 1
        hasTyped = false
        problem = reason ?? (refusals < 3 ? "That didn't open it. Try again."
            : "Still not right. After a few wrong ones, the phone makes you wait.")
        phase = .asking
    }

    func open() {
        guard phase == .asking || phase == .checking else { return }
        problem = nil
        phase = .open
        making.yield(.over)
    }

    func fail(_ reason: String) {
        guard phase == .asking || phase == .checking else { return }
        problem = reason
        phase = .failed
        making.yield(.over)
    }
}
