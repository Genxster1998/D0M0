//
//  LockToggle.swift
//  Domo
//
//  What the lock button does next, depending on how the phone is.
//

import SwiftUI

enum LockToggle {
    case lock, wake, unlock

    /// Only Domo for Android tells whether its screen is on, and keeps on
    /// telling. What others said once may not be true anymore.
    init(isLocked: Bool?, isAwake: Bool?, canUnlock: Bool) {
        self = switch (canUnlock, isLocked, isAwake) {
        case (true, true, .some): .unlock
        case (true, _, false): .wake
        default: .lock
        }
    }

    var title: String {
        switch self {
        case .lock: "Lock"
        case .wake: "Wake"
        case .unlock: "Unlock"
        }
    }

    /// How the phone is, not what will happen.
    var symbol: String {
        switch self {
        case .lock: "lock.open"
        case .wake: "powersleep"
        case .unlock: "lock.fill"
        }
    }
}

extension DeviceViewModel {
    var linkForUnlocking: PhoneLink? {
        guard canBeMirrored, MirrorSettings.shared.isEnabled else { return nil }
        return PhoneLinkCenter.shared.link(for: id)
    }

    var lockToggle: LockToggle { LockToggle(isLocked: isLocked, isAwake: isAwake, canUnlock: linkForUnlocking != nil) }

    func toggleLock() {
        switch lockToggle {
        case .lock: lockDevice()
        case .wake: linkForUnlocking.map { PhoneUnlocker.shared.unlock($0, deviceId: id) }
        case .unlock: linkForUnlocking.map { PhoneUnlocker.shared.unlock($0, deviceId: id, isLocked: true) }
        }
    }
}

/// In the menu that a right click on the button opens.
struct LockMenu: View {
    let device: DeviceViewModel

    var body: some View {
        if device.lockToggle != .lock {
            Button("Lock \(device.name)") { device.lockDevice() }
        } else if let link = device.linkForUnlocking {
            Button("Unlock \(device.name)") { PhoneUnlocker.shared.unlock(link, deviceId: device.id) }
        }
        if PhoneUnlocker.shared.hasCode(for: device.id) {
            Button("Forget Its Saved PIN", role: .destructive) { PhoneUnlocker.shared.forget(device.id) }
        }
    }
}
