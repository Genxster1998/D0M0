//
//  BluetoothChannel.swift
//  Domo
//
//  A Bluetooth channel as a socket, which is what everything else here is made
//  for. Each direction has a thread, so a full one doesn't hold up the other.
//

import CoreBluetooth
import Foundation

nonisolated final class BluetoothChannel: @unchecked Sendable {
    /// This side of it.
    let socket: ByteSocket
    private let far: ByteSocket
    private let channel: CBL2CAPChannel
    private let lock = NSLock()
    private var loops: [CFRunLoop] = []
    private var isDone = false

    init(_ channel: CBL2CAPChannel) throws {
        var ends: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw SocketFailure.failed(String(cString: strerror(errno))) }
        (socket, far) = (ByteSocket(adopting: ends[0]), ByteSocket(adopting: ends[1]))
        self.channel = channel
        Background.thread("bluetooth.in") { self.receive() }
        Background.thread("bluetooth.out") { self.send() }
    }

    private var isOver: Bool { lock.withLock { isDone } }

    private func close() {
        let waiting = lock.withLock {
            isDone = true
            return loops
        }
        far.close()
        waiting.forEach { CFRunLoopStop($0) }
    }

    /// Runs `work` with a stream that tells this thread when there's something to do.
    private func attend(_ stream: Stream, _ work: () throws -> Void) {
        let loop = CFRunLoopGetCurrent()!
        lock.withLock { loops.append(loop) }
        stream.schedule(in: .current, forMode: .default)
        stream.open()
        try? work()
        close()
        stream.close()
        stream.remove(from: .current, forMode: .default)
        lock.withLock { loops.removeAll { $0 === loop } }
    }

    /// Until the stream has news. Now and then without any, should one get lost.
    private func wait(for stream: Stream) throws {
        guard !isOver, stream.streamStatus != .closed, stream.streamStatus != .error, stream.streamStatus != .atEnd else { throw SocketFailure.closed }
        RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 5))
    }

    private func receive() {
        guard let stream = channel.inputStream else { return close() }
        attend(stream) {
            var buffer = [UInt8](repeating: 0, count: 16384)
            while !isOver {
                guard stream.hasBytesAvailable else {
                    try wait(for: stream)
                    continue
                }
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { return }
                try far.write(Data(buffer.prefix(count)))
            }
        }
    }

    private func send() {
        guard let stream = channel.outputStream else { return close() }
        attend(stream) {
            while let data = try far.readAvailable(limit: 4096) {
                let bytes = [UInt8](data)
                var sent = 0
                while sent < bytes.count {
                    guard stream.hasSpaceAvailable else {
                        try wait(for: stream)
                        continue
                    }
                    let count = bytes[sent...].withUnsafeBufferPointer { stream.write($0.baseAddress!, maxLength: $0.count) }
                    guard count > 0 else { return }
                    sent += count
                }
            }
        }
    }
}
