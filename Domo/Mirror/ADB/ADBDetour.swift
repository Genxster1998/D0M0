//
//  ADBDetour.swift
//  Domo
//
//  Ports passed on by adb, so that KDE Connect works over a USB cable without a
//  network between the phone and this Mac.
//

import Darwin
import Foundation

nonisolated final class ADBDetour: Detour, @unchecked Sendable {
    private let client: ADBClient
    private let serial: String
    private let lock = NSLock()
    private var relays: [UInt16: PortRelay] = [:]
    /// This Mac's ports, and the phone's that lead to them.
    private var reversed: [UInt16: UInt16] = [:]

    init(client: ADBClient, serial: String) {
        self.client = client
        self.serial = serial
    }

    /// Transfers that are under way go on. A phone whose cable was pulled out
    /// has forgotten its ports by itself.
    deinit {
        let ports = Array(reversed.values), client = client, serial = serial
        guard !ports.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for port in ports { client.removeReverse(port, on: serial) }
        }
    }

    func port(to port: UInt16) -> UInt16? {
        lock.withLock {
            if let relay = relays[port] { return relay.port }
            let client = client, serial = serial
            guard let relay = try? PortRelay(to: { try client.open("tcp:\(port)", on: serial) }) else { return nil }
            relays[port] = relay
            return relay.port
        }
    }

    func port(from port: UInt16) -> UInt16? {
        if let known = lock.withLock({ reversed[port] }) { return known }
        // Not while holding the lock, as this asks the phone.
        guard let remote = try? client.reverse(to: port, on: serial) else {
            DomoLog("[ADB] The phone has no port for this Mac's \(port)")
            return nil
        }
        lock.withLock { reversed[port] = remote }
        return remote
    }
}

/// A port at 127.0.0.1 whose connections lead somewhere else.
nonisolated final class PortRelay: @unchecked Sendable {
    let port: UInt16
    private let source: DispatchSourceRead

    /// `dial` opens the other end, once for every connection that comes in.
    init(to dial: @escaping @Sendable () throws -> ByteSocket) throws {
        let listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard listener >= 0 else { throw SocketFailure.failed(String(cString: strerror(errno))) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, length) == 0 && Darwin.listen(listener, 16) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard isListening else {
            let reason = String(cString: strerror(errno))
            Darwin.close(listener)
            throw SocketFailure.failed(reason)
        }
        port = UInt16(bigEndian: address.sin_port)
        source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let descriptor = Darwin.accept(listener, nil, nil)
            guard descriptor >= 0 else { return }
            let near = ByteSocket(adopting: descriptor)
            Background.thread("relay") {
                if let far = try? dial() { PortRelay.join(near, far) } else { near.close() }
            }
        }
        source.setCancelHandler { Darwin.close(listener) }
        source.resume()
    }

    /// Connections that are open stay open.
    deinit { source.cancel() }

    /// Passes everything on in both directions, until either side is done. adb
    /// has no half-closed connections, so that ends both.
    static func join(_ one: ByteSocket, _ other: ByteSocket) {
        Background.thread("relay") { pass(from: one, to: other) }
        pass(from: other, to: one)
    }

    private static func pass(from source: ByteSocket, to target: ByteSocket) {
        while let data = try? source.readAvailable() {
            guard (try? target.write(data)) != nil else { break }
        }
        source.close()
        target.close()
    }
}
