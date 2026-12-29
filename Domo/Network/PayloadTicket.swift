//
//  PayloadTicket.swift
//  Domo
//
//  Where a payload goes, and whether anybody still waits for it.
//

import Foundation
import os

nonisolated final class PayloadTicket: Sendable {
    /// Never touches the disk.
    let inMemory: Bool
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    init(inMemory: Bool) { self.inMemory = inMemory }

    var isCancelled: Bool { cancelled.withLock { $0 } }
    /// The transfer ends with the next bytes, on both sides.
    func cancel() { cancelled.withLock { $0 = true } }
}

/// What arrives, in a file or in memory.
nonisolated final class PayloadSink {
    let file: URL?
    private(set) var data = Data()
    private var output: FileHandle?

    init(file: URL?) { self.file = file }

    /// Once it's clear who sends it.
    func open(for size: Int64) -> Bool {
        guard let file else {
            data.reserveCapacity(Int(size))
            return true
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
        output = try? FileHandle(forWritingTo: file)
        return output != nil
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        if let output { try output.write(contentsOf: Data(bytes)) } else { data.append(contentsOf: bytes) }
    }

    func close() { try? output?.close() }
}
