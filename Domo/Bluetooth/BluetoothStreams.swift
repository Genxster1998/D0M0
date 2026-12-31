//
//  BluetoothStreams.swift
//  Domo
//
//  Several connections in one Bluetooth channel, as macOS opens only one to a
//  phone. Each side may send only as much of a connection as the other has
//  room for, so a large file holds up nothing else.
//
//  A message is its kind, the connection's number and the length, 5 bytes in
//  all, and then its content.
//

import Foundation

nonisolated final class BluetoothStreams: @unchecked Sendable {
    enum Kind: UInt8 {
        /// Leads to one of the phone's ports. 0 is the one for packets.
        case dial = 1
        /// Has the phone open a port that leads to this side.
        case listen
        /// The port, or 0 if there's none.
        case answer
        case data
        case end
        /// There's room for that many more bytes.
        case room
    }

    static let window = 32768, piece = 2048
    private static let patience = 12.0

    private let channel: ByteSocket
    private let state = NSCondition()
    private var streams: [UInt16: Stream] = [:]
    private var answers: [UInt16: UInt16] = [:]
    private var last: UInt16 = 0
    private var isOver = false

    /// Shows the phone that this Mac may come in. Blocks.
    init(_ channel: ByteSocket, code: BluetoothCode) throws {
        self.channel = channel
        do {
            channel.setReadTimeout(Self.patience)
            try channel.write(code.proof(for: try channel.read(BluetoothCode.nonceLength)))
            guard try channel.read(1) == Data([1]) else { throw SocketFailure.failed("The phone didn't let this Mac in.") }
            channel.setReadTimeout(nil)
        } catch {
            channel.close()
            throw error
        }
        Background.thread("bluetooth") { self.receive() }
    }

    var isOpen: Bool { state.withLock { !isOver } }

    func close() { channel.close() }

    /// This side of a new connection, and the phone's port. Blocks.
    func open(_ kind: Kind, port: UInt16) throws -> (socket: ByteSocket, port: UInt16) {
        var ends: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw SocketFailure.failed(String(cString: strerror(errno))) }
        let near = ByteSocket(adopting: ends[0]), stream = Stream(ByteSocket(adopting: ends[1]))
        let number = try state.withLock {
            guard !isOver, streams.count < 64 else { throw SocketFailure.closed }
            repeat { last &+= 1 } while streams[last] != nil
            streams[last] = stream
            return last
        }
        var asked = Data()
        asked.appendBigEndian(port)
        try send(kind, number, asked)
        let answer = state.withLock {
            let end = Date().addingTimeInterval(Self.patience)
            while answers[number] == nil, !isOver, state.wait(until: end) {}
            return answers.removeValue(forKey: number) ?? 0
        }
        guard answer != 0 else {
            state.withLock { streams[number] = nil }
            throw SocketFailure.failed("The phone has nothing there.")
        }
        Background.thread("bluetooth.up") { self.sendAll(of: stream, number) }
        Background.thread("bluetooth.down") { self.deliverAll(to: stream, number) }
        return (near, answer)
    }

    private final class Stream {
        let socket: ByteSocket
        /// What the phone has room for.
        var room = BluetoothStreams.window
        var arrived: [Data] = []
        /// Nothing more comes from the phone.
        var hasEnded = false

        init(_ socket: ByteSocket) { self.socket = socket }
    }

    private func send(_ kind: Kind, _ number: UInt16, _ content: Data = Data()) throws {
        var message = Data([kind.rawValue])
        message.appendBigEndian(number)
        message.appendBigEndian(UInt16(content.count))
        try channel.write(message + content)
    }

    private func sendAll(of stream: Stream, _ number: UInt16) {
        while let data = try? stream.socket.readAvailable(limit: Self.piece) {
            let mayGo = state.withLock {
                while stream.room < data.count, !isOver, !stream.hasEnded { state.wait() }
                stream.room -= data.count
                return !isOver && !stream.hasEnded
            }
            guard mayGo, (try? send(.data, number, data)) != nil else { break }
        }
        state.withLock {
            if streams[number] === stream { streams[number] = nil }
            stream.hasEnded = true
            state.broadcast()
        }
        try? send(.end, number)
    }

    private func deliverAll(to stream: Stream, _ number: UInt16) {
        var taken = 0
        while true {
            let data: Data? = state.withLock {
                while stream.arrived.isEmpty, !stream.hasEnded, !isOver { state.wait() }
                return stream.arrived.isEmpty ? nil : stream.arrived.removeFirst()
            }
            guard let data, (try? stream.socket.write(data)) != nil else { break }
            taken += data.count
            if taken >= Self.window / 4 {
                var room = Data()
                room.appendBigEndian(UInt32(taken))
                taken = 0
                guard (try? send(.room, number, room)) != nil else { break }
            }
        }
        stream.socket.close()
    }

    private func receive() {
        while let head = try? channel.read(5), let content = try? channel.read(Int(head.bigEndian(UInt16.self, at: 3))) {
            let number = head.bigEndian(UInt16.self, at: 1)
            state.withLock {
                let stream = streams[number]
                switch Kind(rawValue: head[head.startIndex]) {
                case .answer where content.count == 2 && stream != nil: answers[number] = content.bigEndian(UInt16.self)
                case .data: stream?.arrived.append(content)
                case .room where content.count == 4: stream?.room += Int(content.bigEndian(UInt32.self))
                case .end: stream?.hasEnded = true
                default: break
                }
                state.broadcast()
            }
        }
        state.withLock {
            isOver = true
            streams = [:]
            state.broadcast()
        }
        channel.close()
    }
}
