//
//  Detour.swift
//  Domo
//
//  KDE Connect's two sides open connections to each other's ports: one for
//  packets, and another for every file or picture. Over a USB cable there is no
//  network to do that on, only adb, which passes single ports on, and over
//  Bluetooth there are only channels. A detour
//  finds the port on this side that leads to one on the other.
//

import Foundation

nonisolated public protocol Detour: AnyObject, Sendable {
    /// A port at 127.0.0.1 on this Mac that leads to one of the device's.
    func port(to port: UInt16) -> UInt16?

    /// A port at 127.0.0.1 on the device that leads to one of this Mac's. It
    /// has to ask the device for one, so this blocks.
    func port(from port: UInt16) -> UInt16?

    /// Not for large things, and any network is better.
    var isSlow: Bool { get }
}

nonisolated extension Detour {
    public var isSlow: Bool { false }
}

nonisolated extension Detour {
    /// The packet as the device has to get it: a payload is announced with a
    /// port that the device can reach.
    func reroute(_ packet: NetworkPacket) -> NetworkPacket {
        guard let announced = packet.payloadTransferInfo?["port"]?.value as? Int,
              let own = UInt16(exactly: announced), let port = port(from: own) else { return packet }
        var packet = packet
        packet.payloadTransferInfo?["port"] = AnyCodable(Int(port))
        return packet
    }
}
