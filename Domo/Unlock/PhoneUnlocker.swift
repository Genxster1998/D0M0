//
//  PhoneUnlocker.swift
//  Domo
//
//  Wakes a phone and opens it, over adb or through Shizuku. Android lets nobody
//  past a PIN, so its owner types it here, or has saved it for Touch ID. It's
//  entered once for each click: a phone locks up after a few wrong ones.
//

import AppKit
import LocalAuthentication
import Observation

nonisolated enum PhoneUnlockSteps {
    /// Android's own word for whoever uses the phone right now. Older versions
    /// only tell what the lock screen is like.
    private static let ask = """
    state() {
      locked=$(dumpsys trust 2>/dev/null | tr '\\n' ' ' | sed 's/.*(current)//' | grep -o 'deviceLocked=[01]' | head -n 1)
      if [ -z "$locked" ]; then
        policy=$(dumpsys window policy 2>/dev/null | tr '\\n' ' ')
        case "$policy" in *showing=true*secure=true*) locked=deviceLocked=1 ;; *) locked=deviceLocked=0 ;; esac
      fi
      echo "$locked"
    }

    """

    /// Turns on the screen and gets rid of what can be swiped away. What's left
    /// is where the PIN goes.
    static let wake = ask + """
    # Some phones have a setting of their own that allows this.
    input keyevent KEYCODE_WAKEUP || exit 1
    wm dismiss-keyguard
    sleep 0.7
    state
    """

    /// The code comes from the input, so it's in no command that might be logged.
    static let enter = ask + """
    IFS= read -r code
    input text "$code"
    input keyevent KEYCODE_ENTER
    for try in 1 2 3 4 5 6 7 8 9 10; do
      sleep 0.3
      [ "$(state)" = deviceLocked=0 ] && break
    done
    state
    """

    /// Whether it still wants its code. Nil if it said something else.
    static func isLocked(_ text: String) -> Bool? {
        let line = text.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) }
        return switch line {
        case "deviceLocked=1": true
        case "deviceLocked=0": false
        default: nil
        }
    }

    /// Whether Android can be made to type it. It takes "%s" for a space.
    static func canType(_ code: String) -> Bool {
        !code.isEmpty && code.count <= 64 && !code.contains("%s") && code.unicodeScalars.allSatisfy { (0x20...0x7e).contains($0.value) }
    }
}

@Observable
final class PhoneUnlocker {
    static let shared = PhoneUnlocker()

    /// Phones that are being unlocked.
    private(set) var busy: Set<String> = []
    /// Phones whose code is saved.
    private(set) var saved: Set<String> = []
    @ObservationIgnored private let safe = PhoneCodeSafe.shared

    func hasCode(for deviceId: String) -> Bool { saved.contains(deviceId) || safe.hasCode(for: deviceId) }

    func forget(_ deviceId: String) {
        safe.forget(deviceId)
        saved.remove(deviceId)
    }

    func unlock(_ link: PhoneLink, deviceId: String) {
        guard busy.insert(deviceId).inserted else { return }
        Task {
            defer { busy.remove(deviceId) }
            do {
                try await unlock(link, deviceId)
            } catch {
                DomoLog("[Unlock] \(link.name): \(type(of: error))")
                await tell("\(link.name) couldn't be unlocked", error.localizedDescription)
            }
        }
    }

    private func unlock(_ link: PhoneLink, _ deviceId: String) async throws {
        guard await link.connects(within: 8) else {
            throw ADBFailure.refused("This needs adb, or Shizuku with full control allowed on the phone.")
        }
        // Not asleep again before the code is typed here.
        link.hold()
        defer { link.release() }
        guard PhoneUnlockSteps.isLocked(try await link.run(PhoneUnlockSteps.wake).text) != false else { return }

        // Before anybody types it.
        try await link.run("true", .secret)
        guard let (code, isSaved) = try await code(for: link, deviceId) else { return }
        // It may have gone dark while somebody looked for the right key.
        guard PhoneUnlockSteps.isLocked(try await link.run(PhoneUnlockSteps.wake).text) != false else { return }
        let isLocked = PhoneUnlockSteps.isLocked(try await link.run(PhoneUnlockSteps.enter, input: code + "\n", .secret).text)
        DomoLog("[Unlock] \(link.name): \(isLocked == false ? "open" : "still locked")")
        guard isLocked != false else { return }
        // Never the same one again by itself.
        if isSaved { forget(deviceId) }
        await tell("\(link.name) is still locked", isSaved
            ? "The saved PIN didn't open it, so Domo has forgotten it. Unlock the phone by hand if you aren't sure of its PIN: after a few wrong ones it makes you wait."
            : "That PIN didn't open it. After a few wrong ones, the phone makes you wait. Domo doesn't try again by itself.")
    }

    /// Nil if whoever was asked thought better of it.
    private func code(for link: PhoneLink, _ deviceId: String) async throws -> (String, isSaved: Bool)? {
        if safe.hasCode(for: deviceId) {
            let context = LAContext()
            context.localizedReason = "unlock \(link.name)"
            let safe = self.safe
            do {
                let code = try await Background.run { try safe.code(for: deviceId, with: context) }
                return (code, true)
            } catch PhoneCodeSafe.Failure.broken {
                forget(deviceId)
            } catch {
                // Cancelled, or not the right finger.
                DomoLog("[Unlock] Touch ID: \((error as NSError).code)")
                return nil
            }
        }
        guard let (code, isToBeSaved) = await askForCode(link.name) else { return nil }
        guard PhoneUnlockSteps.canType(code) else {
            throw ADBFailure.refused("Domo can only type letters, digits and signs that are on an English keyboard.")
        }
        if isToBeSaved {
            try safe.save(code, for: deviceId)
            saved.insert(deviceId)
        }
        return (code, isToBeSaved)
    }

    // MARK: - Windows

    /// From the run loop itself: the main queue has to go on while they're open.
    private func show<Answer: Sendable>(_ work: @escaping @MainActor () -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform { MainActor.assumeIsolated { continuation.resume(returning: work()) } }
        }
    }

    private func askForCode(_ name: String) async -> (String, Bool)? {
        await show {
            let alert = NSAlert()
            alert.messageText = "Unlock \(name)"
            alert.informativeText = "Enter the phone's PIN or password. A pattern can't be entered from here."
            alert.addButton(withTitle: "Unlock")
            alert.addButton(withTitle: "Cancel")
            let field = NSSecureTextField(frame: NSRect(x: 0, y: PhoneCodeSafe.isAvailable ? 26 : 0, width: 230, height: 24))
            field.placeholderString = "PIN or password"
            let box = NSButton(checkboxWithTitle: "Save it and use Touch ID from now on", target: nil, action: nil)
            box.setFrameOrigin(.zero)
            box.state = .off
            let content = NSView(frame: NSRect(x: 0, y: 0, width: max(230, box.frame.width), height: field.frame.maxY))
            content.addSubview(field)
            if PhoneCodeSafe.isAvailable { content.addSubview(box) }
            alert.accessoryView = content
            alert.window.initialFirstResponder = field
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
            return (field.stringValue, box.state == .on)
        }
    }

    private func tell(_ title: String, _ text: String) async {
        await show {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            NSApp.activate()
            alert.runModal()
        }
    }
}
