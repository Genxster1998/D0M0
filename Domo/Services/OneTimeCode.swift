//
//  OneTimeCode.swift
//  Domo
//
//  Finds a one-time login code in a phone notification, so it can be copied
//  with one click. It has to come from an app that gets such codes, talk about
//  one, and have 4 to 6 digits. Amounts, dates, phone, card and order numbers
//  are none.
//

import Foundation

nonisolated enum OneTimeCode {
    /// Settings › General › "Copy login codes automatically". Off by
    /// default: replacing the clipboard unasked can lose what was on it.
    static let autoCopyKey = "domo_copy_codes_automatically"

    // MARK: - Where from

    /// What an app is for. Domo for Android knows it by the links that the app
    /// opens, so no list of apps is needed.
    nonisolated enum Source: String, Sendable {
        case codes, texts, mail, chat, other

        /// Other versions of KDE Connect don't tell, and then its name has to do.
        init(told: String?, package: String?, appName: String) {
            if let told {
                self = Source(rawValue: told) ?? .other
                return
            }
            let package = package?.lowercased() ?? "", name = appName.lowercased()
            func has(_ words: String...) -> Bool { words.contains { package.contains($0) || name.contains($0) } }
            if has("authenticator", "authy", "aegis", "2fas", "otp") {
                self = .codes
            } else if has("sms", ".mms", "messaging", "messages") {
                self = .texts
            } else if has("mail", "outlook", "thunderbird", "k9") || package == "com.google.android.gm" {
                self = .mail
            } else if has("whatsapp", "telegram", "signal", "messenger") {
                self = .chat
            } else {
                self = .other
            }
        }
    }

    // MARK: - What it says

    /// The code in a notification, digits only, or nil.
    static func find(title: String, text: String, from source: Source) -> String? {
        guard source != .other else { return nil }
        // The title is often who it's from, which may be a number as well.
        if let code = find(in: text) ?? find(in: title) { return code }
        // "Your login code" may be the title of nothing but digits.
        if !keywords(in: title).isEmpty, let code = find(in: title + "\n" + text) { return code }
        // An authenticator needn't say what its digits are.
        guard source == .codes else { return nil }
        let codes = Set(candidates(in: text).map(\.code))
        return codes.count == 1 ? codes.first : nil
    }

    static func find(in text: String) -> String? {
        let keywords = keywords(in: text)
        guard !keywords.isEmpty else { return nil }
        let whole = text as NSString

        let found = candidates(in: text).compactMap { candidate -> (candidate: Candidate, isDirect: Bool, distance: Int)? in
            let after = whole.substring(from: candidate.range.upperBound)
            var isDirect = false, nearest = Int.max
            for keyword in keywords {
                let isBefore = keyword.range.upperBound <= candidate.range.location
                let gap = isBefore ? candidate.range.location - keyword.range.upperBound : keyword.range.location - candidate.range.upperBound
                // "Security" and the like are only trusted close to six digits.
                guard gap >= 0, keyword.isStrong ? gap <= 100 : gap <= 40 && candidate.code.count == 6 else { continue }
                nearest = min(nearest, gap)
                guard keyword.isStrong else { continue }
                if isBefore {
                    let between = whole.substring(with: NSRange(location: keyword.range.upperBound, length: gap))
                    if matches(link, in: between) { isDirect = true }
                } else if gap <= 60, matches(says, in: after) {
                    isDirect = true
                }
            }
            guard nearest < Int.max else { return nil }
            // A year is only a code if the text says just that.
            if !isDirect, candidate.code.count == 4, let year = Int(candidate.code), (1950...2099).contains(year) { return nil }
            return (candidate, isDirect, nearest)
        }
        return found.min { first, second in
            if first.isDirect != second.isDirect { return first.isDirect }
            return (first.distance, first.candidate.range.location) < (second.distance, second.candidate.range.location)
        }?.candidate.code
    }

    private nonisolated struct Keyword {
        let range: NSRange
        /// Whether it can only mean a code.
        let isStrong: Bool
    }

    private nonisolated struct Candidate {
        let code: String
        let range: NSRange
    }

    private static func keywords(in text: String) -> [Keyword] {
        let others = ranges(otherCodes, in: text)
        func found(_ expression: NSRegularExpression, isStrong: Bool) -> [Keyword] {
            ranges(expression, in: text).filter { range in !others.contains { NSIntersectionRange($0, range).length > 0 } }.map { Keyword(range: $0, isStrong: isStrong) }
        }
        return found(strong, isStrong: true) + found(weak, isStrong: false)
    }

    private static func candidates(in text: String) -> [Candidate] {
        let whole = text as NSString
        let all = NSRange(location: 0, length: whole.length)
        return [plain, halves, prefixed].flatMap { expression in
            expression.matches(in: text, range: all).compactMap { match -> Candidate? in
                let code = (1..<match.numberOfRanges).map { whole.substring(with: match.range(at: $0)) }.joined()
                let start = max(0, match.range.location - 24)
                let before = whole.substring(with: NSRange(location: start, length: match.range.location - start))
                guard !matches(otherNumber, in: before), !matches(unit, in: whole.substring(from: match.range.upperBound)) else { return nil }
                return Candidate(code: code, range: match.range)
            }
        }
    }

    // MARK: - Patterns

    /// Not a part of a longer number, an amount, a date, a time, or a word.
    private static let start = #"(?<![\p{L}\p{N}+#*•…$€£₹])(?<![$€£₹][ \u00A0])(?<!\p{N}[ \u00A0.,:/()\-])"#
    private static let end = #"(?![\p{L}\p{N}%€£₹])(?![ \u00A0.,:/()\-]\p{N})"#

    private static let plain = expression(start + "([0-9]{4,6})" + end)
    /// "123 456" or "123-456".
    private static let halves = expression(start + #"([0-9]{3})[ \u00A0\-]([0-9]{3})"# + end)
    /// "G-123456": a short prefix that isn't to be typed.
    private static let prefixed = expression(#"(?<![\p{L}\p{N}\-])[A-Z]{1,3}-([0-9]{4,6})"# + end)

    /// "Code" also ends words in other languages.
    private static let strong = expression(#"(?i)(?<!\p{L})(?:t?otp|2fa|[tm]?pin|passcode|verification|one[ \-]?time (?:password|pin)|c[oó]digo|codice|\p{L}*(?<!bar|de|en|post|zip|uni)code)(?!\p{L})"#)
    private static let weak = expression(#"(?i)(?<!\p{L})(?:sign(?:ing)?[ \-]?in|log(?:ging)?[ \-]?in|password|authentication|two-factor|security|verify|confirm(?:ation)?)(?!\p{L})"#)
    /// Codes that are for something else.
    private static let otherCodes = expression(#"(?i)(?<!\p{L})(?:(?:promo|promotion(?:al)?|coupon|discount|voucher|offer|gift|referral|invite|zip|postal|pin|post|area|country|error|status|source|qr|bar|product|dress)[ \-]codes?|code (?:reviews?|of|base))(?!\p{L})"#)
    /// Between "code" and its digits.
    private static let link = expression(#"^(?:\s|is|are|:|=|-|–)*$"#)
    /// Behind the digits.
    private static let says = expression(#"^\s+is\s+(?:your|the|ur)(?!\p{L})"#)
    /// What other numbers have before them, or behind.
    private static let otherNumber = expression(#"(?i)(?<!\p{L})(?:ending(?: in| with)?|card|a/c|acct?|account|order|invoice|ref|reference|room|flat|flight|train|ticket|booking|pnr|policy|case|pr|issue|call|dial|rs|inr|usd|eur|gbp|cad|aud|aed|sgd)\.?\s*(?:no\.?|number|id)?\s*$"#)
    private static let unit = expression(#"(?i)^\s*(?:rs|inr|usd|eur|points?|pts|items?|people|steps|km|kg|mb|gb|views|likes|subscribers|followers|comments|min(?:ute)?s?|sec(?:ond)?s?|h(?:ou)?rs?|days?)(?!\p{L})"#)

    private static func expression(_ pattern: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: pattern) } catch { fatalError("Not a pattern: \(pattern)") }
    }

    private static func ranges(_ expression: NSRegularExpression, in text: String) -> [NSRange] {
        expression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private static func matches(_ expression: NSRegularExpression, in text: String) -> Bool { !ranges(expression, in: text).isEmpty }
}
