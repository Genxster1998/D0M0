//
//  DeviceScan.swift
//  Domo
//
//  Looking for devices, as something with a beginning and an end that windows
//  can show. Announcements in the background go on besides that.
//

import Foundation
import Observation

@Observable
final class DeviceScan {
    static let usualLength: TimeInterval = 15

    let length: TimeInterval
    /// Nil while nothing is being looked for.
    private(set) var began: Date?
    /// It ran out, and nobody has put its result away yet.
    private(set) var hasEnded = false

    @ObservationIgnored private let ask: () -> Void
    @ObservationIgnored private let finish: (_ began: Date) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    /// `ask` calls out to devices, and `finish` hears when the scan began.
    init(length: TimeInterval = DeviceScan.usualLength, ask: @escaping () -> Void, finish: @escaping (Date) -> Void) {
        (self.length, self.ask, self.finish) = (length, ask, finish)
    }

    var isRunning: Bool { began != nil }

    /// Starts over if one is running.
    func start(at now: Date = Date()) {
        task?.cancel()
        began = now
        hasEnded = false
        ask()
        task = Task { [weak self, length] in
            // A phone whose app was just opened may have missed the first call.
            try? await Task.sleep(for: .seconds(length / 2))
            guard !Task.isCancelled else { return }
            self?.ask()
            try? await Task.sleep(for: .seconds(length / 2))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    private func end() {
        guard let began else { return }
        finish(began)
        self.began = nil
        hasEnded = true
    }

    /// Ends it without a result, or puts the result away.
    func stop() {
        task?.cancel()
        task = nil
        if began != nil { began = nil }
        if hasEnded { hasEnded = false }
    }

    /// From 0 to 1.
    func progress(at now: Date) -> Double {
        guard let began else { return hasEnded ? 1 : 0 }
        return min(max(now.timeIntervalSince(began) / length, 0), 1)
    }

    /// Whole seconds that are left, as a countdown shows them.
    func seconds(at now: Date) -> Int { Int((length * (1 - progress(at: now))).rounded(.up)) }
}

/// The window's way to a new device: what the phone needs, finding it, done.
@Observable
final class DeviceSetup {
    enum Page: Equatable {
        case welcome, find
        /// With the new device's id.
        case done(String)
    }

    var page: Page
    /// Instead of the devices nearby.
    var showsCode = false
    /// Paired already when it began, so they aren't what it's waiting for.
    let before: Set<String>
    /// In the order they were found, so none moves when another turns up.
    private(set) var found: [String] = []

    init(page: Page, before: Set<String>) { (self.page, self.before) = (page, before) }

    func note(_ ids: [String]) {
        let new = ids.filter { !found.contains($0) }
        if !new.isEmpty { found += new }
    }
}
