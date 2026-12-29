//
//  OneTimeCodeTests.swift
//  DomoTests
//

import Testing
@testable import Domo

struct OneTimeCodeTests {
    @Test(arguments: [
        ("482913 is your verification code.", "482913"),
        ("Your OTP for login is 1234. Do not share it with anyone.", "1234"),
        ("G-123456 is your Google verification code.", "123456"),
        ("Use 123 456 to sign in to Discord.", "123456"),
        ("Your WhatsApp code: 123-456. Don't share this code with others", "123456"),
        ("845201 is the OTP for your transaction of INR 5,000.00 at AMAZON on 14/10/26. Valid for 10 mins.", "845201"),
        ("Dear customer, OTP 739104 for login to NetBanking. Never share OTP. -HDFC Bank", "739104"),
        ("Your Uber code is 4821. Never share this code.", "4821"),
        ("Instagram: 591 284 is your security code.", "591284"),
        ("Login code: 48213. Do not give this code to anyone, even if they say they are from Telegram!", "48213"),
        ("OTP:739104 for card ending 4821", "739104"),
        ("Your card ending 4821 was used. The OTP is 739104.", "739104"),
        ("Your code is 2024", "2024"),
        ("The OTP to log in to your account is 482913.", "482913"),
        ("Your OTP for the card is 48291", "48291"),
        ("Ihr Bestätigungscode lautet 73910", "73910"),
        ("Enter this code to finish signing in. It works for ten minutes.\n739104", "739104"),
    ])
    func findsCodes(text: String, expected: String) {
        #expect(OneTimeCode.find(in: text) == expected)
    }

    @Test(arguments: [
        "Meeting at 4 PM in room 2045",
        "Your order of Rs 1299 has shipped",
        "Are we still on for 4?",
        "Call me on 9876543210",
        "Payment of ₹ 4500 received. Thank you!",
        "Your code review on PR 1234 was approved in 2026",
        // Longer and shorter numbers, however they're written.
        "Your code is 9876543210", "Your code is 1234567", "Your code is 12345678", "Your code is 123",
        "Code help: call +91 98765 43210", "Code help: 1800 123 456", "OTP sent to XX4821", "Your OTP was sent to 98765-43210",
        // Words that only look like it.
        "Shipping 4821 today", "The barcode 482913 is unreadable", "Use promo code 5000 at the checkout", "Delivery to pin code 560001",
        "Confirm your appointment, 4821 Main Street", "Your code expires in 1440 minutes",
    ])
    func ignoresOtherNumbers(text: String) {
        #expect(OneTimeCode.find(in: text) == nil)
    }

    @Test func onlyFromAppsThatGetCodes() {
        let text = "482913 is your verification code."
        for source in [OneTimeCode.Source.codes, .texts, .mail, .chat] { #expect(OneTimeCode.find(title: "Northwind", text: text, from: source) == "482913") }
        #expect(OneTimeCode.find(title: "New comment", text: text, from: .other) == nil)
        // Who it's from is a number, too.
        #expect(OneTimeCode.find(title: "57273", text: "Your OTP for login is 1234.", from: .texts) == "1234")
        #expect(OneTimeCode.find(title: "57273", text: "Your code has expired.", from: .texts) == nil)
        #expect(OneTimeCode.find(title: "Your login code", text: "739104", from: .mail) == "739104")
        #expect(OneTimeCode.find(title: "Northwind", text: "739 104", from: .codes) == "739104")
        #expect(OneTimeCode.find(title: "Northwind", text: "739 104", from: .texts) == nil)
    }

    @Test func appsThatDontTell() {
        func source(_ package: String?, _ name: String, told: String? = nil) -> OneTimeCode.Source { .init(told: told, package: package, appName: name) }
        #expect(source("com.google.android.youtube", "YouTube") == .other)
        #expect(source("com.google.android.apps.messaging", "Messages") == .texts)
        #expect(source("com.google.android.gm", "Gmail") == .mail)
        #expect(source(nil, "Proton Mail") == .mail)
        #expect(source("com.google.android.apps.authenticator2", "Authenticator") == .codes)
        // What the phone says counts.
        #expect(source("com.example.mail.game", "Mail Game", told: "other") == .other)
        #expect(source("com.example.post", "Post", told: "mail") == .mail)
        #expect(source("com.example.post", "Post", told: "something new") == .other)
    }
}
