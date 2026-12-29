//
//  AnnexB.swift
//  Domo
//
//  Android's encoders mark where each unit of video begins with a start code
//  (00 00 01). Apple's decoder wants each unit's length in front instead.
//

import Foundation

nonisolated enum AnnexB {
    /// The units between start codes.
    static func units(in bytes: UnsafeBufferPointer<UInt8>) -> [Range<Int>] {
        var units: [Range<Int>] = []
        var body: Int?
        var index = 0

        func finish(at end: Int) {
            guard let start = body else { return }
            var end = end
            // A longer start code leaves a zero behind; a unit never ends in one.
            while end > start, bytes[end - 1] == 0 { end -= 1 }
            if end > start { units.append(start..<end) }
        }

        while index + 2 < bytes.count {
            switch bytes[index + 2] {
            case 0:
                index += 1
            case 1 where bytes[index] == 0 && bytes[index + 1] == 0:
                finish(at: index)
                body = index + 3
                index += 3
            default:
                // No start code can overlap these three bytes.
                index += 3
            }
        }
        finish(at: bytes.count)
        return units
    }

    static func units(in data: Data) -> [Data] {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            return units(in: bytes).map { Data(bytes[$0]) }
        }
    }

    /// The same units, each with its length in four bytes in front.
    static func lengthPrefixed(_ data: Data) -> Data {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var result = Data(capacity: data.count + 16)
            for unit in units(in: bytes) {
                result.appendBigEndian(UInt32(unit.count))
                result.append(contentsOf: bytes[unit])
            }
            return result
        }
    }
}
