//
//  ControlChannel.swift
//  Domo
//
//  Sends control messages in order without making the caller wait, and passes
//  on what the phone answers.
//

import Foundation

nonisolated final class ControlChannel: @unchecked Sendable {
    private let socket: ByteSocket
    private let condition = NSCondition()
    private var queue: [ControlMessage] = []
    private var isClosed = false

    init(_ socket: ByteSocket, onReply: @escaping @Sendable (ScrcpyStream.Reply) -> Void) {
        self.socket = socket
        Background.thread("scrcpy.control.send") { [self] in sendAll() }
        Background.thread("scrcpy.control.receive") {
            while let reply = try? ScrcpyStream.nextReply(from: socket) { onReply(reply) }
        }
    }

    func send(_ message: ControlMessage) {
        condition.withLock {
            guard !isClosed else { return }
            Self.add(message, to: &queue)
            condition.signal()
        }
    }

    /// A finger's newest position replaces the one still waiting, unless
    /// something else happened in between.
    static func add(_ message: ControlMessage, to queue: inout [ControlMessage]) {
        if let finger = message.movingFinger {
            for index in queue.indices.reversed() {
                guard let other = queue[index].movingFinger else { break }
                if other == finger {
                    queue[index] = message
                    return
                }
            }
        }
        queue.append(message)
    }

    func close() {
        condition.withLock {
            isClosed = true
            condition.signal()
        }
        socket.close()
    }

    private func sendAll() {
        while true {
            condition.lock()
            while queue.isEmpty, !isClosed { condition.wait() }
            guard !isClosed else {
                condition.unlock()
                return
            }
            let batch = queue
            queue = []
            condition.unlock()

            var data = Data()
            for message in batch { data.append(message.data) }
            do { try socket.write(data) } catch {
                close()
                return
            }
        }
    }
}
