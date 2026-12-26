#if DEBUG
import Darwin
import XCTest
@testable import NinebotDebug

final class MTHSocketTests: XCTestCase {
    // Synthetic MTH1 request with a non-symmetric four-byte request ID.
    private let request = Data([77, 84, 72, 49, 1, 1, 0, 0, 5, 6, 7, 8] + [UInt8](repeating: 0, count: 12))

    func testNormalInitializerRejectsNonDashboardAddresses() {
        for address in ["127.0.0.1", "0.0.0.0", "192.168.1.255", "10.2.3.0", "203.0.113.1",
                        "224.0.0.1", "localhost", "::1", "192.168.1.1\0other"] {
            XCTAssertThrowsError(try MTHSocket(host: address, transport: .udp))
        }
    }

    func testUDPDataRetriesIdenticalBytesAndIgnoresUnrelatedReplies() async throws {
        let server = try LocalPeer(.udp)
        let socket = try MTHSocket(loopbackPort: server.port, transport: .udp)
        var packet = request
        packet[5] = 17
        packet[17] = 1
        packet[16] = 128
        packet.append(Data(repeating: 0x52, count: 384))
        let payload = packet
        let pending = Task.detached { try socket.exchange(payload, timeout: 3) }
        defer { pending.cancel() }
        XCTAssertEqual(try server.receiveDatagram(), payload)
        // Drop the first response to force a resend.
        XCTAssertEqual(try server.receiveDatagram(), payload)
        var valid = Data(payload.prefix(24))
        valid[5] |= 0x80
        valid[7] = 5
        for index in [0, 4, 5, 10] {
            var stale = valid
            stale[index] ^= 1
            try server.respond(stale)
        }
        try server.respond(valid.prefix(20))
        try server.respond(valid + Data(repeating: 0, count: 1200))
        try server.respond(valid)
        let received = try await pending.value
        XCTAssertEqual(received, valid, "Matching response status must reach the protocol layer")
    }

    func testUDPDiscoveryStopsAfterTwoUnansweredRequests() async throws {
        let server = try LocalPeer(.udp)
        let socket = try MTHSocket(loopbackPort: server.port, transport: .udp)
        let hello = request
        let pending = Task.detached { try socket.exchange(hello, timeout: 1.2) }
        defer { pending.cancel() }
        XCTAssertEqual(try server.receiveDatagram(), hello)
        XCTAssertEqual(try server.receiveDatagram(), hello)
        do {
            _ = try await pending.value
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("超时"))
        }
        XCTAssertFalse(server.hasInput(milliseconds: 50))
    }

    func testTCPReadsPartialLengthAndDrainsStaleFrame() async throws {
        let server = try LocalPeer(.tcp)
        let socket = try MTHSocket(loopbackPort: server.port, transport: .tcp)
        let hello = request
        let pending = Task.detached { try socket.exchange(hello, timeout: 3) }
        defer { pending.cancel() }
        try server.acceptStream()
        let prefix = Data([24, 0, 0, 0])
        XCTAssertEqual(try server.readStream(28), prefix + hello)
        var valid = hello
        valid[5] |= 0x80
        var stale = valid
        stale[11] ^= 1
        try server.respond(prefix.prefix(1))
        try await Task.sleep(nanoseconds: 15_000_000)
        try server.respond(Data(prefix.dropFirst()) + stale + prefix + valid.prefix(7))
        try await Task.sleep(nanoseconds: 15_000_000)
        try server.respond(Data(valid.dropFirst(7)))
        let received = try await pending.value
        XCTAssertEqual(received, valid)
    }

    func testTCPInvalidLengthClosesStream() async throws {
        let server = try LocalPeer(.tcp)
        let socket = try MTHSocket(loopbackPort: server.port, transport: .tcp)
        let hello = request
        let pending = Task.detached { try socket.exchange(hello, timeout: 3) }
        defer { pending.cancel() }
        try server.acceptStream()
        _ = try server.readStream(28)
        try server.respond(Data(repeating: 255, count: 4))
        do {
            _ = try await pending.value
            XCTFail("Oversized frame must be rejected before allocating the payload")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("长度"))
        }
        XCTAssertThrowsError(try socket.exchange(hello, timeout: 0.1))
    }

    func testCancelDuringUDPCommitWait() async throws {
        let server = try LocalPeer(.udp)
        let socket = try MTHSocket(loopbackPort: server.port, transport: .udp)
        var commit = request
        commit[5] = 18
        let payload = commit
        let pending = Task.detached { try socket.exchange(payload, timeout: 14) }
        defer { pending.cancel() }
        XCTAssertEqual(try server.receiveDatagram(), payload)
        let start = ProcessInfo.processInfo.systemUptime
        pending.cancel()
        do {
            _ = try await pending.value
            XCTFail("No result should be returned after cancellation")
        } catch is CancellationError {
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        }
        XCTAssertFalse(server.hasInput(milliseconds: 50))
    }
}

/// Fixtures bind only to 127.0.0.1 and use ephemeral ports.
private final class LocalPeer {
    enum Failure: Error { case socket }
    private var fd: Int32 = -1
    private var client: Int32 = -1
    private var source = sockaddr_in()
    private let length = socklen_t(MemoryLayout<sockaddr_in>.size)
    private(set) var port: UInt16 = 0

    init(_ transport: MTHTransport) throws {
        fd = socket(AF_INET, transport == .udp ? SOCK_DGRAM : SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.socket }
        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_len = UInt8(length)
        local.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var size = length
        let ok = withUnsafeMutablePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                Darwin.bind(fd, address, length) == 0 && getsockname(fd, address, &size) == 0
            }
        }
        guard ok, transport == .udp || listen(fd, 1) == 0 else { throw Failure.socket }
        port = UInt16(bigEndian: local.sin_port)
    }

    deinit {
        if fd >= 0 { Darwin.close(fd) }
        if client >= 0 { Darwin.close(client) }
    }

    func hasInput(milliseconds: Int32 = 4000) -> Bool {
        var p = pollfd(fd: client >= 0 ? client : fd, events: Int16(POLLIN), revents: 0)
        return poll(&p, 1, milliseconds) > 0 && p.revents & Int16(POLLIN) != 0
    }

    func acceptStream() throws {
        guard hasInput() else { throw Failure.socket }
        client = Darwin.accept(fd, nil, nil)
        var on: Int32 = 1
        guard client >= 0, setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, 4) == 0 else { throw Failure.socket }
    }

    func readStream(_ count: Int) throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            guard hasInput() else { throw Failure.socket }
            var block = Data(count: count - bytes.count)
            let n = block.withUnsafeMutableBytes { Darwin.recv(client, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { throw Failure.socket }
            bytes.append(block.prefix(n))
        }
        return bytes
    }

    func receiveDatagram() throws -> Data {
        guard hasInput() else { throw Failure.socket }
        var bytes = Data(count: 1500)
        var size = length
        let n = withUnsafeMutablePointer(to: &source) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bytes.withUnsafeMutableBytes { Darwin.recvfrom(fd, $0.baseAddress, $0.count, 0, address, &size) }
            }
        }
        guard n > 0, source.sin_addr.s_addr == INADDR_LOOPBACK.bigEndian else { throw Failure.socket }
        return bytes.prefix(n)
    }

    func respond(_ bytes: Data) throws {
        let n = bytes.withUnsafeBytes { buffer -> Int in
            if client >= 0 { return Darwin.send(client, buffer.baseAddress, buffer.count, 0) }
            return withUnsafePointer(to: &source) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                    Darwin.sendto(fd, buffer.baseAddress, buffer.count, 0, address, length)
                }
            }
        }
        guard n == bytes.count else { throw Failure.socket }
    }
}
#endif
