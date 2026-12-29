//
//  ScrcpyStream.swift
//  Domo
//
//  What the scrcpy server sends: a codec id, then packets that each start with
//  twelve bytes. Matches Streamer.java and DeviceMessageWriter.java in 5.2.
//

import Foundation

nonisolated protocol ByteSource {
    func read(_ count: Int) throws -> Data
}

nonisolated extension ByteSocket: ByteSource {}

nonisolated enum VideoCodec: String, Codable, Sendable, CaseIterable, Identifiable {
    case h264, h265

    var id: Self { self }
    var title: String { self == .h264 ? "H.264" : "H.265" }

    init?(streamId: UInt32) {
        switch streamId {
        case 0x6832_3634: self = .h264
        case 0x6832_3635: self = .h265
        default: return nil
        }
    }
}

nonisolated enum AudioCodec: String, Codable, Sendable, CaseIterable, Identifiable {
    case raw, aac, opus

    var id: Self { self }

    var title: String {
        switch self {
        case .raw: "Uncompressed"
        case .aac: "AAC"
        case .opus: "Opus"
        }
    }

    init?(streamId: UInt32) {
        switch streamId {
        case 0x0072_6177: self = .raw
        case 0x0061_6163: self = .aac
        case 0x6F70_7573: self = .opus
        default: return nil
        }
    }
}

nonisolated struct MediaPacket: Sendable, Equatable {
    var data: Data
    /// Microseconds on the phone's clock.
    var time: UInt64
    /// Decoder setup rather than a frame.
    var isConfig: Bool
    var isKeyFrame: Bool
}

nonisolated enum ScrcpyStream {
    nonisolated enum Event: Equatable, Sendable {
        /// A new picture size. `requested` is true when it answers a resize we asked for.
        case size(width: Int, height: Int, requested: Bool)
        case packet(MediaPacket)
    }

    static func next(from source: some ByteSource) throws -> Event {
        let header = try source.read(12)
        let first = header.bigEndian(UInt64.self)
        if first >> 63 == 1 {
            return .size(width: Int(header.bigEndian(UInt32.self, at: 4)),
                         height: Int(header.bigEndian(UInt32.self, at: 8)),
                         requested: header.bigEndian(UInt32.self) & 1 == 1)
        }
        let size = Int(header.bigEndian(UInt32.self, at: 8))
        guard size <= 1 << 26 else { throw SocketFailure.failed("The phone sent something that isn't video.") }
        return .packet(MediaPacket(data: try source.read(size),
                                   time: first & ((1 << 61) - 1),
                                   isConfig: first >> 62 & 1 == 1,
                                   isKeyFrame: first >> 61 & 1 == 1))
    }

    /// Messages the phone sends back over the control connection.
    nonisolated enum Reply: Equatable, Sendable {
        case clipboard(String)
        case other
    }

    static func nextReply(from source: some ByteSource) throws -> Reply {
        switch try source.read(1)[0] {
        case 0:
            let length = Int(try source.read(4).bigEndian(UInt32.self))
            guard length <= 1 << 18 else { throw SocketFailure.failed("The phone sent something unexpected.") }
            return .clipboard(String(decoding: try source.read(length), as: UTF8.self))
        case 1:
            _ = try source.read(8)
            return .other
        case 2:
            let head = try source.read(4)
            _ = try source.read(Int(head.bigEndian(UInt16.self, at: 2)))
            return .other
        default:
            throw SocketFailure.failed("The phone sent something unexpected.")
        }
    }
}
