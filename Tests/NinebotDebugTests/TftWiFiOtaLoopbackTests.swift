import XCTest
import Network
@testable import NinebotDebug

/// 走真 socket 的回路测试：模拟仪表挂在 NWListener 上（127.0.0.1 的临时端口），
/// 客户端用的是 App 里真正的那条连接（NetworkTcpConnection）。协议栈的分包、粘包、
/// 发送完成回调、超时都在这条路上，但不经过 Wi-Fi 网卡——那部分只能上实车看。
final class TftWiFiOtaLoopbackTests: XCTestCase {
    private func assertDelivered(_ firmware: Data, to dash: TftMockDash, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(dash.verified, file: file, line: line)
        XCTAssertTrue(dash.installed, file: file, line: line)
        XCTAssertEqual(dash.stream, firmware, file: file, line: line)
        XCTAssertEqual(dash.file, firmware.dropFirst(TftWiFiOta.packetSize), file: file, line: line)
    }

    /// 模拟仪表的 TCP 服务：原厂 AP 的 tcp_server_thread + com_protocol_process。
    final class DashServer {
        private let listener: NWListener
        private let queue = DispatchQueue(label: "com.reawork.tests.mockdash")
        private var dash = TftMockDash()
        private var connections: [NWConnection] = []
        private var streams: [ObjectIdentifier: RequestStream] = [:]

        private let delayedAck: (packet: Int, seconds: TimeInterval)?

        init(delayedAck: (packet: Int, seconds: TimeInterval)? = nil) throws {
            self.delayedAck = delayedAck
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            listener = try NWListener(using: parameters, on: .any)
        }

        func configure(_ update: (TftMockDash) -> Void) {
            queue.sync { update(self.dash) }
        }

        func inspect<T>(_ body: (TftMockDash) -> T) -> T {
            queue.sync { body(self.dash) }
        }

        func start() async throws -> UInt16 {
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            return try await waitUntilListening(listener, on: queue)
        }

        func stop() {
            queue.sync {
                listener.cancel()
                for connection in connections { connection.cancel() }
                connections.removeAll()
            }
        }

        private func accept(_ connection: NWConnection) {
            let id = ObjectIdentifier(connection)
            streams[id] = RequestStream()
            connections.append(connection)
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                switch state {
                case .cancelled, .failed:
                    if let connection { self?.streams.removeValue(forKey: ObjectIdentifier(connection)) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            receive(connection)
        }

        private func receive(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self, weak connection] data, _, isComplete, error in
                guard let self, let connection else { return }
                let id = ObjectIdentifier(connection)
                if let data, !data.isEmpty {
                    var stream = self.streams[id] ?? RequestStream()
                    stream.append(data)
                    while let frame = stream.next() {
                        self.streams[id] = stream
                        self.handle(connection, frame)
                    }
                    self.streams[id] = stream
                }
                if isComplete || error != nil {
                    connection.cancel()
                    return
                }
                self.receive(connection)
            }
        }

        private func handle(_ connection: NWConnection, _ frame: Data) {
            guard !dash.closed else { return }
            let responses = dash.onFrame(frame)
            let payload = Data(responses.joined())
            if dash.closed {
                if payload.isEmpty {
                    connection.cancel()
                } else {
                    connection.send(content: payload, completion: .contentProcessed { _ in connection.cancel() })
                }
            } else if !payload.isEmpty, let delay = delayedAck,
                      frame.u8(5) == TftWiFiOta.cmdIapWrite, dash.expectedIndex + 1 == delay.packet {
                queue.asyncAfter(deadline: .now() + delay.seconds) {
                    connection.send(content: payload, completion: .contentProcessed { _ in })
                }
            } else if !payload.isEmpty {
                connection.send(content: payload, completion: .contentProcessed { _ in })
            }
        }
    }

    func testDelayedSecondWriteAckWithProductionTimeout() async throws {
        // 第 256 包的应答晚于旧的 10 秒读取期限，仍应在原连接上完成。
        let server = try DashServer(delayedAck: (packet: 256, seconds: 12))
        let port = try await server.start()
        defer { server.stop() }
        let firmware = Reference.firmware(count: 300 * TftWiFiOta.packetSize)
        let run = TransferRun()
        let connection = NetworkTcpConnection(host: "127.0.0.1", port: Int(port))
        let start = ProcessInfo.processInfo.systemUptime
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: connection,
                                            timing: .production, events: run.clientEvents)
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 12)
        XCTAssertEqual(run.resendRounds, 0)
        XCTAssertEqual(run.sentFrames.count, 300 + 3)
        XCTAssertEqual(run.progress.last?.done, 300)
        server.inspect { dash in
            XCTAssertEqual(dash.beginCount, 1)
            XCTAssertTrue(dash.verified)
            XCTAssertEqual(dash.stream, firmware)
        }
    }

    func testTransferOverARealSocket() async throws {
        let server = try DashServer()
        let port = try await server.start()
        defer { server.stop() }
        let firmware = Reference.firmware(count: 20000)

        let run = TransferRun()
        run.timing = TftWiFiOTAClient.Timing.production
        let connection = NetworkTcpConnection(host: "127.0.0.1", port: Int(port),
                                              connectTimeout: 10, sendTimeout: 20)
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: connection,
                                            timing: run.timing, events: run.clientEvents)
        // RESET 之后车机关闭连接；等它把最后的状态写完再读
        try await Task.sleep(nanoseconds: 300_000_000)
        server.inspect { dash in
            assertDelivered(firmware, to: dash)
            XCTAssertTrue(dash.closed)
            XCTAssertEqual(dash.beginCount, 1)
        }
        XCTAssertEqual(run.sentFrames.count, 157 + 3)
        XCTAssertEqual(run.receivedFrames.count, 4, "BEGIN ack + 2 window acks + verify ack")
        XCTAssertEqual(run.progress.last?.0, 100)
    }

    func testFullSizeFirmwareOverARealSocketWithALostPacket() async throws {
        let server = try DashServer()
        let port = try await server.start()
        defer { server.stop() }
        let full = Reference.fixture.fullSize
        let firmware = Reference.firmware(count: full.size, seed: UInt32(full.seed))
        server.configure { $0.dropOnce = [4000] }

        let run = TransferRun()
        run.timing = TftWiFiOTAClient.Timing.production
        let connection = NetworkTcpConnection(host: "127.0.0.1", port: Int(port),
                                              connectTimeout: 10, sendTimeout: 30)
        let started = Date()
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: connection,
                                            timing: run.timing, events: run.clientEvents)
        let elapsed = Date().timeIntervalSince(started)
        print("WIFIOTA loopback full-size transfer (Debug, simulator): \(String(format: "%.2f", elapsed)) s, "
              + "\(String(format: "%.0f", Double(full.size) / elapsed / 1024)) KB/s")
        try await Task.sleep(nanoseconds: 300_000_000)
        server.inspect { dash in
            assertDelivered(firmware, to: dash)
        }
        XCTAssertEqual(run.resendRounds, 1)
        // 第 4000 包丢了一次：它所在的窗口（3968…4095，96 包）重发了一遍
        XCTAssertEqual(run.sentFrames.count, full.packets + 96 + 3)
    }

    func testConnectionRefusedIsReported() async throws {
        // 先借一个端口再放开，得到一个没人监听的端口。监听 socket 的关闭是异步的：刚 stop 完的那一小会儿
        // 还可能连得上，所以要等到内核真的拒绝连接，再拿它测客户端的报错。
        let server = try DashServer()
        let port = try await server.start()
        server.stop()

        var refusal: Error?
        for _ in 0..<8 {
            let connection = NetworkTcpConnection(host: "127.0.0.1", port: Int(port),
                                                  connectTimeout: 2, sendTimeout: 5)
            do {
                try await connection.open()
                connection.close()
                try await Task.sleep(nanoseconds: 250_000_000)
            } catch {
                refusal = error
                break
            }
        }
        let error = try XCTUnwrap(refusal, "the released port still accepts connections")
        XCTAssertTrue(error.localizedDescription.contains("连不上车机"), error.localizedDescription)
        XCTAssertTrue(error.localizedDescription.contains("端口被拒绝"), error.localizedDescription)
        print("WIFIOTA refused: \(error.localizedDescription)")
    }

    func testASilentServerTimesOutOnBegin() async throws {
        // 车机在 BEGIN 之后不应答：客户端要在超时后报错并关掉连接
        let listener = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "com.reawork.tests.silent")
        let silent = SilentServer(listener: listener, queue: queue)
        let port = try await silent.start()
        defer { silent.stop() }

        let run = TransferRun()
        let started = Date()
        let connection = NetworkTcpConnection(host: "127.0.0.1", port: Int(port),
                                              connectTimeout: 5, sendTimeout: 5)
        do {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 1000), connection: connection,
                                                timing: run.timing, events: run.clientEvents)
            XCTFail("should time out")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("没有应答"), error.localizedDescription)
        }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), run.timing.beginTimeout)
        XCTAssertLessThan(Date().timeIntervalSince(started), run.timing.beginTimeout + 5)
    }

    /// 只收不应的服务
    private final class SilentServer {
        private let listener: NWListener
        private let queue: DispatchQueue
        private var connections: [NWConnection] = []

        init(listener: NWListener, queue: DispatchQueue) {
            self.listener = listener
            self.queue = queue
        }

        func start() async throws -> UInt16 {
            listener.newConnectionHandler = { [weak self] connection in
                self?.connections.append(connection)
                connection.start(queue: self?.queue ?? DispatchQueue.global())
            }
            return try await waitUntilListening(listener, on: queue)
        }

        func stop() {
            queue.sync {
                listener.cancel()
                for connection in connections { connection.cancel() }
            }
        }
    }
}

/// 启动监听器，等它就绪后返回端口。状态回调是 @Sendable 的，「只继续一次」用带锁的 Once 记，不用捕获的变量。
private func waitUntilListening(_ listener: NWListener, on queue: DispatchQueue) async throws -> UInt16 {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
        let once = Once()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                once.run {
                    // 回调里引用着 listener：不用了就摘掉，免得互相引用
                    listener.stateUpdateHandler = nil
                    if let port = listener.port {
                        continuation.resume(returning: port.rawValue)
                    } else {
                        continuation.resume(throwing: BLEError.message("监听端口未知"))
                    }
                }
            case .failed(let error):
                once.run {
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                }
            default:
                break
            }
        }
        listener.start(queue: queue)
    }
}

/// 只执行第一次传进来的闭包。
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
