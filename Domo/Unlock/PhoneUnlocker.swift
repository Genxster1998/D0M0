//
//  PhoneUnlocker.swift
//  Domo
//
//  Wakes a phone and opens it, through Shizuku or over adb. Android lets nobody
//  past a PIN, so its owner types it here, or has saved it for Touch ID. It's
//  entered once for each click: a phone locks up after a few wrong ones.
//

import AppKit
import Combine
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
    /// is where the PIN goes. Phones overlook the first call for it while their
    /// screen is still turning on, so it comes twice.
    private static let light = """
    awake() { dumpsys power 2>/dev/null | grep -q 'mWakefulness=Awake'; }
    # That alone takes over a second on old phones, which is time enough.
    again() { [ "$(getprop ro.build.version.sdk)" -lt 26 ] || wm dismiss-keyguard; }
    light() {
      if ! awake; then
        # Some phones have a setting of their own that allows this.
        input keyevent KEYCODE_WAKEUP || exit 1
        try=0
        while [ $try -lt 10 ] && ! awake; do sleep 0.05; try=$((try + 1)); done
      fi
      wm dismiss-keyguard
      [ "$(state)" = deviceLocked=0 ] && return
      sleep 0.4
      again
      sleep 0.4
    }

    """

    static let wake = ask + light + """
    light
    state
    """

    /// The code comes from the input, so it's in no command that might be logged.
    /// It's only typed where it belongs, and not into an app that is open.
    static let enter = ask + light + """
    IFS= read -r code
    if awake; then again; sleep 0.3; else light; fi
    if [ "$(state)" != deviceLocked=0 ]; then
      input text "$code" && input keyevent KEYCODE_ENTER || exit 1
      echo typed
      try=0
      while [ $try -lt 25 ] && [ "$(state)" != deviceLocked=0 ]; do
        sleep 0.1
        try=$((try + 1))
      done
    fi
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

    /// Whether it was this code that opened it.
    static func isRight(_ text: String) -> Bool { isLocked(text) == false && text.contains("typed") }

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
    @ObservationIgnored private let safe: PhoneCodeSafe
    /// Puts the window for an attempt on the screen.
    @ObservationIgnored private let present: (UnlockAttempt) -> Void
    /// What phones tell about their lock by themselves, whenever it changes.
    @ObservationIgnored private let locks: AnyPublisher<[String: Bool], Never>
    /// How often in a row the saved code of a phone didn't open it.
    @ObservationIgnored private var doubts: [String: Int] = [:]

    init(safe: PhoneCodeSafe = .shared,
         locks: AnyPublisher<[String: Bool], Never> = DomoService.shared.lockDevicePlugin.$isLocked.eraseToAnyPublisher(),
         present: @escaping (UnlockAttempt) -> Void = { UnlockWindow.open($0) }) {
        self.safe = safe
        self.locks = locks
        self.present = present
    }

    func hasCode(for deviceId: String) -> Bool { saved.contains(deviceId) || safe.hasCode(for: deviceId) }

    func forget(_ deviceId: String) {
        safe.forget(deviceId)
        saved.remove(deviceId)
        doubts[deviceId] = nil
    }

    /// Whoever knows that the phone is locked needn't wait for it to say so.
    func unlock(_ link: PhoneLink, deviceId: String, isLocked: Bool = false) {
        guard busy.insert(deviceId).inserted else { return }
        Task {
            let attempt = UnlockAttempt(name: link.name, canSave: PhoneCodeSafe.isAvailable)
            defer { busy.remove(deviceId) }
            do {
                try await unlock(link, deviceId, isLocked, attempt)
            } catch {
                DomoLog("[Unlock] \(link.name): \(type(of: error))")
                if attempt.phase == .closed { return }
                if !attempt.isShown { present(attempt) }
                attempt.fail(Self.explain(error, link.name))
            }
        }
    }

    private static func explain(_ error: Error, _ name: String) -> String {
        let said = error.localizedDescription
        guard said.contains("INJECT_EVENTS") || said.contains("SecurityException") else { return said }
        return "\(name) doesn't let Domo type. On Xiaomi phones, turn on “USB debugging (Security settings)” in the developer options."
    }

    private func unlock(_ link: PhoneLink, _ deviceId: String, _ isLocked: Bool, _ attempt: UnlockAttempt) async throws {
        let shizuku = DomoService.shared.shizukuPlugin
        if !link.takesCommands {
            // Something happens, even if it takes a moment.
            attempt.check(saved: true)
            present(attempt)
            shizuku.askIfNeeded(for: link)
            // Nothing else is worth looking for while the phone is on Bluetooth.
            if shizuku.isSlow(deviceId) {
                for _ in 0..<40 where !link.takesCommands { try? await Task.sleep(for: .milliseconds(50)) }
            } else {
                _ = await link.connects(within: 8)
            }
            guard attempt.phase == .checking else { return }
            guard link.takesCommands else { throw ADBFailure.refused(shizuku.obstacle(for: link)) }
        }
        // Not asleep again before the code is typed here.
        let isHeld = link.isOnline
        if isHeld { link.hold() }
        defer { if isHeld { link.release() } }

        let start = Date()
        func seconds() -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }
        var enteredAfter = ""
        // Nobody knows sooner than the phone, whoever opens it.
        let telling = locks.map { $0[deviceId] }.removeDuplicates().dropFirst().filter { $0 == false }.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated {
                if attempt.phase == .asking || attempt.phase == .checking { DomoLog("[Unlock] \(link.name) says it's open after \(seconds())") }
                attempt.open()
            }
        }
        defer { telling.cancel() }

        // The phone gets ready while its owner looks for the right key.
        var waking = wake(link)
        var lastWake = Date()
        if !isLocked, try await waking.value == false { return attempt.isShown ? attempt.open() : () }
        // Before anybody types it.
        try link.check(.secret)

        var isSaved = false, code: String?, refused: String?
        if safe.hasCode(for: deviceId) {
            switch await savedCode(for: link, deviceId) {
            case .code(let known): (code, isSaved) = (known, true)
            case .broken: forget(deviceId)
            case .refused: return attempt.close()
            }
        }
        if code != nil { attempt.check(saved: true) } else { attempt.ask() }
        if !attempt.isShown { present(attempt) }

        let watch = Task { [waking] in
            // Something else has opened it, or it can't be reached.
            do {
                if try await waking.value == false { attempt.open() }
            } catch { attempt.fail(Self.explain(error, link.name)) }
        }
        defer { watch.cancel() }
        Task { [waking] in
            if (try? await waking.value) != nil { DomoLog("[Unlock] \(link.name) is awake after \(seconds())\(link.isOnline ? "" : ", over Bluetooth")") }
        }

        while true {
            if code == nil {
                switch await attempt.next() {
                case .typing:
                    // Phones go dark again soon.
                    if Date().timeIntervalSince(lastWake) > 4 { (waking, lastWake) = (wake(link), Date()) }
                    continue
                case .code(let typed): code = typed
                case .over: return
                }
            }
            guard let entered = code else { return }
            enteredAfter = seconds()
            code = nil
            guard PhoneUnlockSteps.canType(entered) else {
                attempt.refuse("Domo can only type letters, digits and signs that are on an English keyboard.")
                continue
            }
            if try await waking.value == false { return attempt.open() }
            guard attempt.phase == .checking else { return }
            let isReady = seconds(), answer: String
            do {
                answer = try await link.runShort(PhoneUnlockSteps.enter, input: entered + "\n", .secret).text
            } catch {
                // The connection broke, but maybe not before it was typed.
                guard try await wake(link).value == false else { throw error }
                return attempt.open()
            }
            guard let isLocked = PhoneUnlockSteps.isLocked(answer) else { throw ADBFailure.refused("\(link.name) doesn't say whether it's unlocked.") }
            DomoLog("[Unlock] \(link.name): \(isLocked ? "still locked" : "open"), PIN after \(enteredAfter), ready after \(isReady), done after \(seconds())")
            lastWake = Date()
            if !isLocked {
                let isRight = PhoneUnlockSteps.isRight(answer)
                // The saved one was right all along, or there's another now.
                if isRight, !isSaved, refused != nil, refused != entered { forget(deviceId) }
                if isRight { doubts[deviceId] = nil }
                if isRight, attempt.phase != .closed, attempt.saves, !isSaved {
                    do {
                        try safe.save(entered, for: deviceId)
                        saved.insert(deviceId)
                    } catch { attempt.note = "Its PIN couldn't be saved: \(error.localizedDescription)" }
                }
                attempt.open()
                return
            }
            if isSaved {
                // It may not have been the code's fault, but only once.
                isSaved = false
                refused = entered
                doubts[deviceId, default: 0] += 1
                let isOver = doubts[deviceId, default: 0] > 1
                if isOver { forget(deviceId) }
                attempt.refuse(isOver ? "The saved PIN didn't open it again, so Domo has forgotten it." : "The saved PIN didn't open it. Enter it here.")
            } else {
                attempt.refuse()
            }
        }
    }

    /// Whether the phone still wants its code once it's awake.
    private func wake(_ link: PhoneLink) -> Task<Bool?, Error> {
        Task {
            do {
                return PhoneUnlockSteps.isLocked(try await link.runShort(PhoneUnlockSteps.wake, timeout: 8).text)
            } catch is SocketFailure {
                // Phones are slow to answer when they've just gone to sleep.
                return PhoneUnlockSteps.isLocked(try await link.runShort(PhoneUnlockSteps.wake).text)
            }
        }
    }

    private enum Saved { case code(String), broken, refused }

    private func savedCode(for link: PhoneLink, _ deviceId: String) async -> Saved {
        let context = LAContext()
        context.localizedReason = "unlock \(link.name)"
        let safe = self.safe
        do {
            return .code(try await Background.run { try safe.code(for: deviceId, with: context) })
        } catch PhoneCodeSafe.Failure.broken {
            return .broken
        } catch {
            // Cancelled, or not the right finger.
            DomoLog("[Unlock] Touch ID: \((error as NSError).code)")
            return .refused
        }
    }
}
