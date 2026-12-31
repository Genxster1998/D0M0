//
//  BluetoothDetour.swift
//  Domo
//
//  KDE Connect over Bluetooth, for a phone that no network leads to.
//

import Foundation

nonisolated final class BluetoothDetour: Detour, @unchecked Sendable {
    private let code: BluetoothCode
    /// Opens the channel to the phone. Blocks.
    private let channel: @Sendable () throws -> ByteSocket
    private let onEnd: @Sendable () -> Void
    private let lock = NSLock()
    private var streams: BluetoothStreams?
    private let relayLock = NSLock()
    private var relays: [UInt16: PortRelay] = [:]

    var isSlow: Bool { true }

    init(code: BluetoothCode, channel: @escaping @Sendable () throws -> ByteSocket, onEnd: @escaping @Sendable () -> Void = {}) {
        (self.code, self.channel, self.onEnd) = (code, channel, onEnd)
    }

    deinit {
        streams?.close()
        onEnd()
    }

    /// Once it's lost, the whole connection is, and gets a new detour.
    private func reach() throws -> BluetoothStreams {
        try lock.withLock {
            if let streams { return streams }
            let new = try BluetoothStreams(channel(), code: code)
            streams = new
            return new
        }
    }

    /// 0 for the port where the phone takes packets, whichever it is there.
    func port(to port: UInt16) -> UInt16? {
        relayLock.withLock {
            if let relay = relays[port] { return relay.port }
            guard let relay = try? PortRelay(to: { [weak self] in
                guard let self else { throw SocketFailure.closed }
                return try reach().open(.dial, port: port).socket
            }) else { return nil }
            relays[port] = relay
            return relay.port
        }
    }

    /// Good for one connection, as every file has a port of its own.
    func port(from port: UInt16) -> UInt16? {
        do {
            let (far, remote) = try reach().open(.listen, port: port)
            Background.thread("bluetooth.file") {
                // The phone speaks first, and only once somebody came to its port.
                guard let first = try? far.readAvailable(), let near = try? ByteSocket.connect(host: "127.0.0.1", port: port, timeout: 5),
                      (try? near.write(first)) != nil else { return far.close() }
                PortRelay.join(near, far)
            }
            return remote
        } catch {
            DomoLog("[Bluetooth] The phone has no port for this Mac's \(port): \(error.localizedDescription)")
            return nil
        }
    }
}
