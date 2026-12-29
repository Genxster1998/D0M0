//
//  CallControl.swift
//  Domo
//
//  Answers, declines and hangs up the phone's calls, and makes new ones. If
//  its KDE Connect can do that, it's asked. The regular one can't, so Domo
//  presses the phone's own call keys through adb then. The conversation itself
//  stays on the phone.
//

import Foundation

enum CallControl {
    /// By what a banner's button for it is called.
    nonisolated enum Order: String, CaseIterable, Sendable {
        case answer = "DOMO_CALL_ANSWER_ACTION"
        case decline = "DOMO_CALL_DECLINE_ACTION"
        case hangUp = "DOMO_CALL_HANG_UP_ACTION"

        /// Android's keys do something else when there's no call for them: one
        /// opens the dialer, the other turns the screen off, and of two calls
        /// it ends the one that's being talked on. So the phone looks first,
        /// and tells what it found.
        var command: String {
            let calls = "calls=$(dumpsys telephony.registry | grep -E 'm(Foreground|Background)?CallState=')"
            let choices = switch self {
            case .answer: "*mCallState=1*) input keyevent KEYCODE_CALL && echo done;;"
            case .decline: "*oundCallState=[1-9]*) echo busy;; *mCallState=1*) input keyevent KEYCODE_ENDCALL && echo done;;"
            case .hangUp: "*mCallState=2*) input keyevent KEYCODE_ENDCALL && echo done;;"
            }
            return "\(calls); case \"$calls\" in '') exit 1;; \(choices) *) echo late;; esac"
        }
    }

    /// What KDE Connect calls it.
    private static func action(_ order: Order) -> String { "\(order)" }

    nonisolated enum Outcome: String, Sendable {
        case done
        /// It stopped ringing, or was hung up already.
        case late
        /// Someone else is on the line, and would be cut off instead.
        case busy
        case unreachable
    }

    /// Whether KDE Connect can do it, or adb reaches the phone, or likely does in a moment. Views that ask
    /// this while drawing follow the connection.
    static func isPossible(for deviceId: String?) -> Bool {
        guard let deviceId else { return false }
        if DomoService.shared.callControlPlugin.ready.contains(deviceId) { return true }
        guard MirrorSettings.shared.isEnabled else { return false }
        return PhoneLinkCenter.shared.link(for: deviceId)?.isWithinReach == true
    }

    @discardableResult
    static func send(_ order: Order, to deviceId: String) async -> Outcome {
        // The phone may tell that the call is over before it answers.
        if order == .decline { declined[deviceId] = Date() }
        if let answer = await DomoService.shared.callAction(action(order), deviceId: deviceId), let outcome = Outcome(rawValue: answer) {
            if order == .decline, outcome != .done { declined[deviceId] = nil }
            DomoLog("[CallControl] \(order) through KDE Connect: \(outcome)")
            return outcome
        }
        if order == .decline { declined[deviceId] = nil }
        guard MirrorSettings.shared.isEnabled, let link = PhoneLinkCenter.shared.link(for: deviceId), link.isWithinReach else { return .unreachable }
        return await send(order, to: deviceId, over: link)
    }

    static func send(_ order: Order, to deviceId: String, over link: PhoneLink) async -> Outcome {
        var outcome = Outcome.unreachable
        // A connection may turn out to be dead only now. Asking twice is safe,
        // as the phone looks for the call each time.
        for _ in 0..<2 where outcome == .unreachable {
            guard await link.connects(within: 8) else { break }
            // The phone may tell of it before the command is through.
            if order == .decline { declined[deviceId] = Date() }
            let answer = try? await link.run(order.command, timeout: 4).text
            outcome = answer.flatMap { Outcome(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? .unreachable
        }
        if order == .decline, outcome != .done { declined[deviceId] = nil }
        DomoLog("[CallControl] \(order): \(outcome)")
        return outcome
    }

    // MARK: - While there's a call

    /// By device, as long as its phone rings or somebody talks. adb is only
    /// connected while something needs it, and answering can't wait for that.
    private static var keeping: [String: Task<Void, Never>] = [:]
    private static var ending: [String: Task<Void, Never>] = [:]

    static func callStarted(on deviceId: String, over link: PhoneLink?) {
        ending.removeValue(forKey: deviceId)?.cancel()
        guard keeping[deviceId] == nil, let link else { return }
        keeping[deviceId] = Task { await link.keep() }
    }

    /// The phone stops ringing just before somebody talks, so that waits a bit.
    static func callEnded(on deviceId: String, grace: Double = 5) {
        guard keeping[deviceId] != nil, ending[deviceId] == nil else { return }
        ending[deviceId] = Task {
            try? await Task.sleep(for: .seconds(grace))
            guard !Task.isCancelled else { return }
            ending[deviceId] = nil
            keeping.removeValue(forKey: deviceId)?.cancel()
        }
    }

    // MARK: - Calling somebody

    nonisolated enum Call: String, Sendable {
        case calling
        /// The number is in the phone's dialer, and the button is still to press.
        case dialing
        /// Somebody talks on the phone already.
        case busy
        case failed

        var text: String {
            switch self {
            case .calling: "Calling on the phone…"
            case .dialing: "It's in the phone's dialer"
            case .busy: "The phone is on a call already"
            case .failed: "The phone can't be reached"
            }
        }
    }

    /// Some phones don't let adb call. There the dialer has to do.
    nonisolated static func command(toCall number: String) -> String? {
        guard let number = PhoneNumber.dialable(number) else { return nil }
        let url = ADBClient.quote("tel:" + number.replacingOccurrences(of: "#", with: "%23"))
        return "case \"$(am start -a android.intent.action.CALL -d \(url) 2>&1)\" in"
            + " *Error*|*Exception*) am start -a android.intent.action.DIAL -d \(url) >/dev/null 2>&1 && echo dialing;;"
            + " *) echo calling;; esac"
    }

    /// Without that and adb, the regular KDE Connect hands the phone a link to the number, and that
    /// opens the dialer.
    static func call(_ number: String, from device: DeviceViewModel?, over link: PhoneLink?) async -> Call {
        if let device, let number = PhoneNumber.dialable(number) {
            // It refuses codes that change settings, which the dialer is for.
            switch await DomoService.shared.callAction("call", number: number, deviceId: device.id) {
            case "done": return .calling
            case "busy": return .busy
            default: break
            }
        }
        if let link, link.isWithinReach, await link.connects(within: 5), let order = command(toCall: number), let answer = try? await link.run(order, timeout: 8).text,
           let outcome = Call(rawValue: answer.trimmingCharacters(in: .whitespacesAndNewlines)) {
            DomoLog("[CallControl] Call: \(outcome)")
            return outcome
        }
        guard let device, device.isConnected, let number = PhoneNumber.dialable(number),
              let url = URL(string: "tel:" + number.replacingOccurrences(of: "#", with: "%23")) else { return .failed }
        device.openURL(url)
        return .dialing
    }

    // MARK: - Declined here

    private static var declined: [String: Date] = [:]

    /// Whether the call that a phone reports as missed was declined from here:
    /// KDE Connect doesn't tell the two apart.
    static func takeDeclined(_ deviceId: String) -> Bool {
        guard let date = declined.removeValue(forKey: deviceId) else { return false }
        return date.timeIntervalSinceNow > -20
    }
}
