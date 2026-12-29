//
//  PhonePhoto.swift
//  Domo
//
//  A photo or video on a phone, and how Domo for Android writes them down.
//

import CryptoKit
import Foundation

nonisolated struct PhonePhoto: Identifiable, Hashable, Sendable {
    /// Android's number for it, with "i" or "v" in front.
    let id: String
    let taken: Date
    /// In milliseconds, as the phone has it. Another one means other pictures.
    let changed: Int64
    let width: Int
    let height: Int
    let size: Int64
    /// In seconds, of a video.
    let duration: Double
    let name: String
    let album: String

    var isVideo: Bool { id.hasPrefix("v") }
    /// For files that belong to just this version of it.
    var key: String { "\(id)-\(changed)" }

    /// Of the file that comes back as it is, since it's small already or moves.
    var isOwnPreview: Bool { !isVideo && size > 0 && (size < 600_000 || name.lowercased().hasSuffix(".gif") && size < 30 << 20) }

    /// Whether the word is in its name or album, or says what it is.
    func isAbout(_ word: String) -> Bool {
        if word.count >= 3, (isVideo ? "videos" : "photos").hasPrefix(word) { return true }
        return [name, album].contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func isID(_ id: String) -> Bool { id.wholeMatch(of: #/[iv][0-9]{1,19}/#) != nil }

    /// The whole list, or nil if it was cut off.
    static func list(in data: Data) -> [PhonePhoto]? {
        var reader = ByteReader(data)
        var photos: [PhonePhoto] = []
        photos.reserveCapacity(data.count / 80)
        while !reader.isAtEnd {
            guard let id = reader.text(), isID(id), let taken = reader.number(Int64.self), let changed = reader.number(Int64.self),
                  let width = reader.number(Int32.self), let height = reader.number(Int32.self), let size = reader.number(Int64.self),
                  let duration = reader.number(Int32.self), let name = reader.text(), let album = reader.text() else { return nil }
            photos.append(PhonePhoto(id: id, taken: Date(timeIntervalSince1970: Double(taken) / 1000), changed: changed, width: Int(width), height: Int(height),
                                     size: size, duration: Double(duration) / 1000, name: name, album: album))
        }
        return photos
    }

    // MARK: Only what's new

    /// The newest first, and always in the same order, as the phone has them.
    static func isBefore(_ a: PhonePhoto, _ b: PhonePhoto) -> Bool { a.taken == b.taken ? a.id < b.id : a.taken > b.taken }

    /// The list after what changed on the phone. It has to be `name`: the phone
    /// calls a list by its checksum. Nil if it's another, and all are needed.
    static func list(_ old: [PhonePhoto], after changes: Data, named name: String) -> (photos: [PhonePhoto], packed: Data)? {
        var reader = ByteReader(changes)
        guard let left = reader.number(Int32.self) else { return nil }
        var kept: Set<Int64>?
        if left >= 0 {
            var numbers = Set<Int64>()
            for _ in 0..<left {
                guard let number = reader.number(Int64.self) else { return nil }
                numbers.insert(number)
            }
            kept = numbers
        }
        guard let rest = reader.rest(), let new = list(in: rest) else { return nil }
        let replaced = Set(new.map(\.id))
        let photos = (old.filter { photo in
            guard !replaced.contains(photo.id) else { return false }
            guard let kept else { return true }
            return Int64(photo.id.dropFirst()).map { kept.contains($0 &* 2 &+ (photo.isVideo ? 1 : 0)) } ?? false
        } + new).sorted(by: isBefore)
        let packed = packed(photos)
        return checksum(packed) == name ? (photos, packed) : nil
    }

    static func checksum(_ list: Data) -> String { SHA256.hash(data: list).prefix(12).map { String(format: "%02x", $0) }.joined() }

    /// As the phone writes it.
    static func packed(_ photos: [PhonePhoto]) -> Data {
        var data = Data(capacity: photos.count * 80)
        func add(_ number: some FixedWidthInteger) { withUnsafeBytes(of: number.bigEndian) { data.append(contentsOf: $0) } }
        func add(_ text: String) {
            add(UInt16(truncatingIfNeeded: text.utf8.count))
            data.append(contentsOf: text.utf8)
        }
        for photo in photos {
            add(photo.id)
            add(Int64((photo.taken.timeIntervalSince1970 * 1000).rounded()))
            add(photo.changed)
            add(Int32(truncatingIfNeeded: photo.width))
            add(Int32(truncatingIfNeeded: photo.height))
            add(photo.size)
            add(Int32((photo.duration * 1000).rounded()))
            add(photo.name)
            add(photo.album)
        }
        return data
    }

    /// JPEGs by id, and nothing for those that have none.
    static func thumbnails(in data: Data) -> [String: Data] {
        var reader = ByteReader(data)
        var pictures: [String: Data] = [:]
        while !reader.isAtEnd {
            guard let id = reader.text(), let count = reader.number(Int32.self), let picture = reader.bytes(Int(count)) else { break }
            if !picture.isEmpty { pictures[id] = picture }
        }
        return pictures
    }
}

/// Reads what Java wrote: the highest byte first, and texts after their length
/// in two bytes.
nonisolated struct ByteReader {
    private let data: Data
    private var place: Data.Index

    init(_ data: Data) {
        self.data = data
        place = data.startIndex
    }

    var isAtEnd: Bool { place >= data.endIndex }

    mutating func bytes(_ count: Int) -> Data? {
        guard count >= 0, count <= data.endIndex - place else { return nil }
        defer { place += count }
        return data[place..<place + count]
    }

    mutating func number<Number: FixedWidthInteger>(_: Number.Type) -> Number? {
        bytes(MemoryLayout<Number>.size).map { $0.reduce(0) { $0 << 8 | Number(truncatingIfNeeded: $1) } }
    }

    /// All that wasn't read yet.
    mutating func rest() -> Data? { bytes(data.endIndex - place) }

    mutating func text() -> String? {
        number(UInt16.self).flatMap { bytes(Int($0)) }.map { String(decoding: $0, as: UTF8.self) }
    }
}

// MARK: - What's shown

/// Which photos to show.
nonisolated enum PhotoFilter: Hashable, Sendable {
    case all, videos, album(String)

    func includes(_ photo: PhonePhoto) -> Bool {
        switch self {
        case .all: true
        case .videos: photo.isVideo
        case .album(let name): photo.album == name
        }
    }

    var title: String {
        switch self {
        case .all: "All Photos"
        case .videos: "Videos"
        case .album(let name): name
        }
    }
}

nonisolated struct PhotoMonth: Identifiable, Equatable, Sendable {
    let start: Date
    var photos: [PhonePhoto]

    var id: Date { start }
    var title: String { start.formatted(.dateTime.month(.wide).year()) }

    /// Of photos that come with the newest first.
    static func months(of photos: [PhonePhoto], in filter: PhotoFilter, matching search: SearchWords = SearchWords(""), calendar: Calendar = .current) -> [PhotoMonth] {
        var months: [PhotoMonth] = [], span: DateInterval?, left: [String] = []
        for photo in photos where filter.includes(photo) {
            if span.map({ photo.taken >= $0.start && photo.taken < $0.end }) != true {
                let new = calendar.dateInterval(of: .month, for: photo.taken) ?? DateInterval(start: photo.taken, duration: 0)
                span = new
                left = search.words.filter { !isWhen($0, new.start, calendar) }
            }
            guard let span, left.allSatisfy({ photo.isAbout($0) }) else { continue }
            if months.last?.start == span.start { months[months.count - 1].photos.append(photo) } else { months.append(PhotoMonth(start: span.start, photos: [photo])) }
        }
        return months
    }

    /// "2025", "october", or the start of it.
    private static func isWhen(_ word: String, _ month: Date, _ calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.year, .month], from: month)
        guard let year = parts.year, let index = parts.month, calendar.monthSymbols.indices.contains(index - 1) else { return false }
        if word == String(year) { return true }
        return word.count >= 3 && SearchWords.folded(calendar.monthSymbols[index - 1]).hasPrefix(word)
    }

    /// Albums with how much is in them, the fullest first.
    static func albums(of photos: [PhonePhoto]) -> [(name: String, count: Int)] {
        Dictionary(photos.lazy.filter { !$0.album.isEmpty }.map { ($0.album, 1) }, uniquingKeysWith: +)
            .map { (name: $0.key, count: $0.value) }
            .sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }
}
