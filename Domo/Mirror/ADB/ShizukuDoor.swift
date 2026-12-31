//
//  ShizukuDoor.swift
//  Domo
//
//  Reaches what adb offers without adb. Domo for Android has the same rights
//  through Shizuku, and takes the same requests over connections of their own,
//  encrypted for the two devices that are paired in KDE Connect. A phone that
//  offers this is one more connection in the list, next to those of adb.
//

import Darwin
import Foundation
import Network
import Security

nonisolated final class ShizukuDoor: @unchecked Sendable, Equatable {
    let host: String
    let port: UInt16
    /// Over Bluetooth, which is enough for a short command.
    let isSlow: Bool
    /// Of the phone's certificate, known since both were paired.
    private let fingerprint: String
    private let identity: sec_identity_t

    init(host: String, port: UInt16, isSlow: Bool = false, fingerprint: String, identity: sec_identity_t) {
        (self.host, self.port, self.isSlow, self.fingerprint, self.identity) = (host, port, isSlow, fingerprint, identity)
    }

    static func == (a: ShizukuDoor, b: ShizukuDoor) -> Bool {
        a.host == b.host && a.port == b.port && a.isSlow == b.isSlow && a.fingerprint == b.fingerprint
    }

    // MARK: - Which phones have one

    private static let prefix = "shizuku:"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var doors: [String: ShizukuDoor] = [:]

    /// What such a connection goes by where adb's have a serial number.
    static func serial(for deviceId: String) -> String { prefix + deviceId }

    /// The KDE Connect device behind it. Nil for a connection of adb.
    static func deviceId(in serial: String) -> String? {
        serial.hasPrefix(prefix) ? String(serial.dropFirst(prefix.count)) : nil
    }

    static func find(_ serial: String) -> ShizukuDoor? { lock.withLock { doors[serial] } }
    static func set(_ door: ShizukuDoor?, for serial: String) { lock.withLock { doors[serial] = door } }
    /// Those that are good for everything.
    static var serials: [String] { lock.withLock { doors.filter { !$0.value.isSlow }.keys.sorted() } }

    // MARK: - Connecting

    /// A connection to the phone's app. What's written to it and read from it
    /// is encrypted on its way.
    func dial(timeout: TimeInterval) throws -> ByteSocket {
        var ends: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw SocketFailure.failed(String(cString: strerror(errno))) }
        for end in ends {
            // The usual 8 KB would take a picture apart into many pieces.
            var size: Int32 = 512 * 1024
            setsockopt(end, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(end, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        }
        let near = ByteSocket(adopting: ends[0]), far = ByteSocket(adopting: ends[1])
        try SecureStream(to: self, far: far, timeout: timeout).start(timeout: timeout)
        return near
    }

    fileprivate func parameters(timeout: TimeInterval, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let (identity, fingerprint) = (self.identity, self.fingerprint)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_local_identity(options, identity)
        sec_protocol_options_set_challenge_block(options, { _, complete in complete(identity) }, queue)
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            let shown = chain?.first.map(SocketTLS.fingerprint) ?? ""
            complete(!shown.isEmpty && shown.caseInsensitiveCompare(fingerprint) == .orderedSame)
        }, queue)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, Int(timeout))
        // Notices within some ten seconds that the phone is gone.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.connectionDropTime = 15
        return NWParameters(tls: tls, tcp: tcp)
    }
}

/// Carries bytes between an encrypted connection and a socket on this Mac,
/// so everybody else can go on using a plain socket.
private nonisolated final class SecureStream: @unchecked Sendable {
    private let connection: NWConnection
    private let far: ByteSocket
    private let queue = DispatchQueue(label: "domo.shizuku", qos: .userInteractive)
    private let lock = NSLock()
    private var problem: String?

    init(to door: ShizukuDoor, far: ByteSocket, timeout: TimeInterval) {
        self.far = far
        connection = NWConnection(host: NWEndpoint.Host(door.host), port: NWEndpoint.Port(rawValue: door.port) ?? .any,
                                  using: door.parameters(timeout: timeout, queue: queue))
    }

    func start(timeout: TimeInterval) throws {
        let settled = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                settled.signal()
            case .waiting(let error), .failed(let error):
                lock.withLock { problem = error.localizedDescription }
                connection.cancel()
                settled.signal()
            case .cancelled:
                far.close()
                // It holds on to this until then.
                connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        guard settled.wait(timeout: .now() + timeout) == .success else {
            connection.cancel()
            throw SocketFailure.timedOut
        }
        if let problem = lock.withLock({ problem }) { throw SocketFailure.unreachable(problem) }
        receive()
        Background.thread("shizuku") { [self] in send() }
    }

    /// Asks for more only when this has been taken, so a slow reader slows the
    /// phone down instead of filling the memory.
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
            if let data, !data.isEmpty, (try? far.write(data)) == nil { return connection.cancel() }
            if isComplete || error != nil { return connection.cancel() }
            receive()
        }
    }

    private func send() {
        while let data = try? far.readAvailable() {
            let isTaken = DispatchSemaphore(value: 0)
            connection.send(content: data, completion: .contentProcessed { _ in isTaken.signal() })
            isTaken.wait()
        }
        // What was sent still arrives.
        connection.cancel()
    }
}
