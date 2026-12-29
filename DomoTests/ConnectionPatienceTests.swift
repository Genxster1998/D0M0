//
//  ConnectionPatienceTests.swift
//  DomoTests
//

import Combine
import Darwin
import Testing
@testable import Domo

@MainActor
struct ConnectionPatienceTests {
    private func option(_ name: Int32, of socket: Int32) -> Int32 {
        var value: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(socket, IPPROTO_TCP, name, &value, &size)
        return value
    }

    /// A phone asleep misses a few probes in a row.
    @Test func waitsLongerThanAPhoneNaps() {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        func seconds() -> Int32 { option(TCP_KEEPALIVE, of: socket) + option(TCP_KEEPINTVL, of: socket) * option(TCP_KEEPCNT, of: socket) }
        SocketTLS.detectDeadPeer(socket)
        #expect(seconds() == 45 && option(TCP_RXT_CONNDROPTIME, of: socket) == 45)
        // Fewer probes would end a connection that was only quiet.
        SocketTLS.waitForReceipt(socket, seconds: 15)
        #expect(seconds() == 45 && option(TCP_RXT_CONNDROPTIME, of: socket) == 15)
    }

    @Test func messagesSentAgainChangeNothing() async throws {
        let plugin = SMSPlugin()
        func send(_ body: String, at date: Int) {
            let message: [String: Any] = ["_id": date, "body": body, "type": 1, "thread_id": 7, "date": date, "addresses": [["address": "4155550134"]]]
            plugin.handleBatchMessages(packet: NetworkPacket(type: SMSPlugin.messagesType, body: ["messages": [message]]), from: "one")
        }
        send("Hello", at: 100_000)
        try #require(await eventually { plugin.conversations["one"]?[7]?.messages.count == 1 })
        var changes = 0
        let following = plugin.objectWillChange.sink { changes += 1 }
        defer { following.cancel() }
        send("Hello", at: 100_000)
        try await Task.sleep(for: .seconds(1))
        #expect(changes == 0)
        send("New", at: 200_000)
        try #require(await eventually { plugin.conversations["one"]?[7]?.messages.count == 2 })
        #expect(changes > 0)
    }
}
