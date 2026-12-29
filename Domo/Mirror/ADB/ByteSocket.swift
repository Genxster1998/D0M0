//
//  ByteSocket.swift
//  Domo
//
//  A blocking TCP connection, for streams that get a thread of their own
//  (video, audio, adb). One thread reads; any thread may write or close.
//

import Darwin
import Foundation

nonisolated enum SocketFailure: LocalizedError, Equatable {
    case unreachable(String)
    case timedOut
    case closed
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let detail): "Couldn't connect: \(detail)"
        case .timedOut: "The connection timed out."
        case .closed: "The connection closed."
        case .failed(let detail): detail
        }
    }
}

nonisolated final class ByteSocket: @unchecked Sendable {
    private let descriptor: Int32
    private let writeLock = NSLock()

    /// Takes over a connected socket.
    init(adopting descriptor: Int32) {
        self.descriptor = descriptor
        var on: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, size)
        setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &on, size)
    }

    /// Closed here and not in `close()`: another thread may still be inside
    /// recv(), and the number could already belong to a new socket.
    deinit { Darwin.close(descriptor) }

    // MARK: - Connecting

    static func connect(host: String, port: UInt16, timeout: TimeInterval) throws -> ByteSocket {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard let ip = resolve(host) else { throw SocketFailure.unreachable("no address for \(host)") }
        address.sin_addr = ip

        let descriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw SocketFailure.failed(message(errno)) }
        let socket = ByteSocket(adopting: descriptor)

        // Connect without blocking, so an address that never answers costs
        // `timeout` and not the system's 75 seconds.
        let flags = fcntl(descriptor, F_GETFL, 0)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw SocketFailure.unreachable(message(errno)) }
            var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            guard poll(&waiting, 1, Int32(timeout * 1000)) > 0 else { throw SocketFailure.timedOut }
            var failure: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length)
            guard failure == 0 else { throw SocketFailure.unreachable(message(failure)) }
        }
        _ = fcntl(descriptor, F_SETFL, flags)
        return socket
    }

    /// An IPv4 address for a dotted address or a host name.
    private static func resolve(_ host: String) -> in_addr? {
        var address = in_addr()
        if inet_pton(AF_INET, host, &address) == 1 { return address }

        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(list) }
        guard let raw = first.pointee.ai_addr else { return nil }
        return raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
    }

    private static func message(_ code: Int32) -> String { String(cString: strerror(code)) }

    // MARK: - Bytes

    /// How long a read may wait for data; nil waits for as long as it takes.
    func setReadTimeout(_ seconds: TimeInterval?) {
        let value = seconds ?? 0
        var time = timeval(tv_sec: Int(value), tv_usec: Int32((value - value.rounded(.down)) * 1_000_000))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Exactly `count` bytes.
    func read(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { try fill($0) }
        return data
    }

    private func fill(_ buffer: UnsafeMutableRawBufferPointer) throws {
        guard let base = buffer.baseAddress else { return }
        var offset = 0
        while offset < buffer.count {
            let received = recv(descriptor, base + offset, buffer.count - offset, 0)
            if received > 0 {
                offset += received
            } else if received == 0 {
                throw SocketFailure.closed
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                throw SocketFailure.timedOut
            } else if errno != EINTR {
                throw errno == ECONNRESET ? SocketFailure.closed : SocketFailure.failed(Self.message(errno))
            }
        }
    }

    /// Whatever has arrived, up to `limit` bytes; nil once the other side is done.
    func readAvailable(limit: Int = 65536) throws -> Data? {
        var data = Data(count: limit)
        while true {
            let received = data.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, limit, 0) }
            if received > 0 { return data.prefix(received) }
            if received == 0 { return nil }
            if errno == EAGAIN || errno == EWOULDBLOCK { throw SocketFailure.timedOut }
            if errno != EINTR { throw errno == ECONNRESET ? SocketFailure.closed : SocketFailure.failed(Self.message(errno)) }
        }
    }

    /// All of `data`, in one piece as far as other writers are concerned.
    func write(_ data: Data) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let sent = Darwin.send(descriptor, base + offset, buffer.count - offset, 0)
                if sent > 0 {
                    offset += sent
                } else if errno != EINTR {
                    throw errno == EPIPE || errno == ECONNRESET ? SocketFailure.closed : SocketFailure.failed(Self.message(errno))
                }
            }
        }
    }

    /// Ends the connection and wakes a thread waiting in a read.
    func close() { shutdown(descriptor, SHUT_RDWR) }
}

/// Blocking work off the main thread, awaited from it.
nonisolated enum Background {
    static func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// Back on the main thread, in the order sent.
    static func main(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    /// A thread for a loop that spends its life waiting for data, so it
    /// doesn't use up the system's shared pool.
    static func thread(_ name: String, _ work: @escaping @Sendable () -> Void) {
        let thread = Thread(block: work)
        thread.name = "domo.\(name)"
        thread.qualityOfService = .userInteractive
        thread.start()
    }
}

// MARK: - Big-endian fields

nonisolated extension Data {
    /// A big-endian integer `offset` bytes from the start.
    func bigEndian<Value: FixedWidthInteger & UnsignedInteger>(_ type: Value.Type, at offset: Int = 0) -> Value {
        var value: Value = 0
        for index in 0..<(Value.bitWidth / 8) {
            value = (value << 8) | Value(self[startIndex + offset + index])
        }
        return value
    }

    mutating func appendBigEndian<Value: FixedWidthInteger>(_ value: Value) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
