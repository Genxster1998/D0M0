//
//  PhotoTests.swift
//  DomoTests
//

import AppKit
import Foundation
import Testing
@testable import Domo

@MainActor
struct PhotoTests {
    nonisolated private static func number(_ value: some FixedWidthInteger) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    nonisolated private static func text(_ text: String) -> Data { number(UInt16(text.utf8.count)) + Data(text.utf8) }

    private func entry(_ id: String, taken: Double, name: String = "a.jpg", album: String = "Camera") -> Data {
        Self.text(id) + Self.number(Int64(taken * 1000)) + Self.number(Int64(7000)) + Self.number(Int32(4000)) + Self.number(Int32(3000))
            + Self.number(Int64(5_000_000_000)) + Self.number(Int32(2500)) + Self.text(name) + Self.text(album)
    }

    private func photo(_ id: String, _ date: Date = .now, album: String = "Camera") -> PhonePhoto {
        PhonePhoto(id: id, taken: date, changed: 7, width: 4, height: 3, size: 5, duration: 0, name: "../\(id).jpg", album: album)
    }

    private func picture() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    @Test func readsTheList() throws {
        let data = entry("i12", taken: 1_700_000_000.5, name: "Späti 🎈.jpg") + entry("v3", taken: 5)
        let photos = try #require(PhonePhoto.list(in: data))
        #expect(photos.map(\.id) == ["i12", "v3"] && photos.map(\.isVideo) == [false, true])
        #expect(photos[0].name == "Späti 🎈.jpg" && photos[0].taken == Date(timeIntervalSince1970: 1_700_000_000.5))
        #expect(photos[0].size == 5_000_000_000 && photos[0].duration == 2.5 && photos[0].key == "i12-7000")
        // Cut off, or an id that would be another path.
        #expect(PhonePhoto.list(in: data.dropLast()) == nil)
        #expect(PhonePhoto.list(in: entry("i../1", taken: 5)) == nil)
        #expect(PhonePhoto.list(in: Data())?.isEmpty == true)
        // Lengths that can't be.
        #expect(PhonePhoto.thumbnails(in: Self.text("i1") + Self.number(Int32(-1))).isEmpty)
        #expect(PhonePhoto.thumbnails(in: Self.text("i1") + Self.number(Int32(2)) + Data([1, 2]) + Self.text("i2") + Self.number(Int32(0))) == ["i1": Data([1, 2])])
    }

    @Test func byMonthAndAlbum() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func day(_ month: Int, _ day: Int) throws -> Date { try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day))) }
        let photos = [photo("i4", try day(3, 1)), photo("v3", try day(2, 28), album: "Shared"), photo("i2", try day(2, 1)), photo("i1", try day(1, 5), album: "Shared")]
        #expect(PhotoMonth.months(of: photos, in: .all, calendar: calendar).map { $0.photos.map(\.id) } == [["i4"], ["v3", "i2"], ["i1"]])
        #expect(PhotoMonth.months(of: photos, in: .album("Shared"), calendar: calendar).map { $0.photos.map(\.id) } == [["v3"], ["i1"]])
        func found(_ text: String) -> [String] { PhotoMonth.months(of: photos, in: .all, matching: SearchWords(text), calendar: calendar).flatMap(\.photos).map(\.id) }
        #expect(found("vid") == ["v3"] && found("SHARED") == ["v3", "i1"] && found("shared photo") == ["i1"] && found("nothing like it").isEmpty)
        for month in PhotoMonth.months(of: photos, in: .all, calendar: calendar) {
            let year = calendar.component(.year, from: month.start), name = calendar.monthSymbols[calendar.component(.month, from: month.start) - 1]
            #expect(found("\(name.prefix(3)) \(year)") == month.photos.map(\.id))
        }
        #expect(PhotoMonth.months(of: photos, in: .videos, calendar: calendar).flatMap(\.photos).map(\.id) == ["v3"])
        #expect(PhotoMonth.albums(of: photos).map(\.name) == ["Camera", "Shared"])
    }

    /// Titles are used again for other months while it's scrolled.
    @Test func showsTheWholeMonth() {
        let header = PhotoHeader(frame: NSRect(x: 0, y: 0, width: 400, height: 28))
        for title in ["May 2025", "September 2025", "June 2025", "October 2025"] {
            header.title = title
            header.layoutSubtreeIfNeeded()
            #expect(header.label.frame.width >= header.label.intrinsicContentSize.width)
        }
    }

    /// Together, the last one wanted first, and none that went out of sight.
    @Test func asksForWhatIsSeen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-photos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var asked: [[String]] = []
        let thumbnails = PhotoThumbnails(folder: folder, vault: Vault { Data(repeating: 1, count: 32) }) { ids in
            asked.append(ids)
            return true
        }
        let photos = (0..<60).map { photo("i\($0)") }
        for photo in photos { thumbnails.want(photo) { _ in } }
        for photo in photos.prefix(10) { thumbnails.unwant(photo) }
        for _ in 0..<100 where asked.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(asked.map(\.count) == [24, 24])
        #expect(Set(asked.joined()).isDisjoint(with: photos.prefix(10).map(\.id)))

        // The next go out once there's an answer, also if it's an empty one.
        thumbnails.came(nil, for: asked[0], of: [])
        #expect(asked.count == 3 && asked[2].count == 2)
        #expect(Set(asked.joined()).count == 50)
    }

    /// Those in sight come before what's next, which comes before nothing.
    @Test func getsWhatComesNext() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-photos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var asked: [[String]] = []
        let thumbnails = PhotoThumbnails(folder: folder, vault: Vault { Data(repeating: 1, count: 32) }) { ids in
            asked.append(ids)
            return true
        }
        let photos = (0..<40).map { photo("i\($0)") }
        thumbnails.expect(Array(photos[0..<10]))
        thumbnails.expect(Array(photos[20..<40]))
        for photo in photos[10..<20] { thumbnails.want(photo) { _ in } }
        for _ in 0..<100 where asked.joined().count < 30 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(Set(asked.joined()) == Set(photos[10..<40].map(\.id)))
    }

    /// Nothing that a phone sent is readable on the disk.
    @Test func smallPicturesAreSealed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-photos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = Vault { Data(repeating: 1, count: 32) }, one = photo("i1"), thumbnails = PhotoThumbnails(folder: folder, vault: vault) { _ in true }
        let jpeg = try #require(NSBitmapImageRep(cgImage: try picture()).representation(using: .jpeg, properties: [:]))
        thumbnails.came(Self.text("i1") + Self.number(Int32(jpeg.count)) + jpeg, for: ["i1"], of: [one])
        for _ in 0..<100 where thumbnails.inMemory(one) == nil { try await Task.sleep(for: .milliseconds(20)) }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files == ["i1-7.sealed"])
        let sealed = try Data(contentsOf: folder.appendingPathComponent(files[0]))
        #expect(sealed.range(of: jpeg.prefix(20)) == nil && vault.open(sealed, about: "i1-7.sealed") == jpeg)

        // The next time it's read from there.
        let again = PhotoThumbnails(folder: folder, vault: vault) { _ in false }
        var shown: CGImage?
        again.want(one) { shown = $0 }
        for _ in 0..<100 where shown == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(shown != nil)
    }

    @Test func takesOnlyWhatChanged() throws {
        let old = try #require(PhonePhoto.list(in: entry("i3", taken: 300) + entry("v2", taken: 200) + entry("i1", taken: 100)))
        #expect(PhonePhoto.packed(old) == entry("i3", taken: 300) + entry("v2", taken: 200) + entry("i1", taken: 100))
        // One is new, and none is gone.
        let added = entry("i4", taken: 250), all = entry("i3", taken: 300) + added + entry("v2", taken: 200) + entry("i1", taken: 100)
        let new = try #require(PhonePhoto.list(old, after: Self.number(Int32(-1)) + added, named: PhonePhoto.checksum(all)))
        #expect(new.photos.map(\.id) == ["i3", "i4", "v2", "i1"] && new.packed == all)
        // The video is gone.
        let left = Self.number(Int32(2)) + Self.number(Int64(6)) + Self.number(Int64(2)), rest = entry("i3", taken: 300) + entry("i1", taken: 100)
        #expect(PhonePhoto.list(old, after: left, named: PhonePhoto.checksum(rest))?.photos.map(\.id) == ["i3", "i1"])
        // It isn't the phone's list, or was cut off.
        #expect(PhonePhoto.list(old, after: left, named: "another") == nil && PhonePhoto.list(old, after: left.dropLast(9), named: "") == nil)
    }

    @Test func knowsWhatAnswersIt() {
        func answer(_ body: [String: Any]) -> NetworkPacket { NetworkPacket(type: PhotosPlugin.answerType, body: body) }
        let piece = PhotoWish.piece("v1", from: 5, count: 10)
        #expect(piece.isAnswered(by: answer(["file": "v1", "from": 5, "length": 10])))
        #expect(!piece.isAnswered(by: answer(["file": "v1", "from": 6, "length": 10])) && !piece.isAnswered(by: answer(["file": "v1"])))
        #expect(PhotoWish.file("v1").isAnswered(by: answer(["file": "v1", "name": "a"])))
        #expect(!PhotoWish.file("v1").isAnswered(by: answer(["file": "v1", "from": 5, "length": 10])))
    }

    @Test func keepsWhatFits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("domo-photos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<4 {
            let file = folder.appendingPathComponent("\(index)")
            try Data(count: 100_000).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(index - 4) * 1000)], ofItemAtPath: file.path)
        }
        func left() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
        PhotoStore.tidy(folder, keeping: 250_000)
        #expect(try left() == ["2", "3"])
    }
}
