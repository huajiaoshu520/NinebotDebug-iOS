import XCTest
@testable import NinebotDebug

/// 传输状态机：对着一台「模拟仪表」（TftMockDash，按原厂 AP 的代码写的模型）跑完整流程。
/// 没有故障的场景必须逐帧复现 scripts/wifi_ota_reference.py 的输出——那是对安卓版
/// TftWifiOtaClient.java 的逐行移植。有故障的场景只断言结果。
final class TftWiFiOtaTransferTests: XCTestCase {
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    @discardableResult
    private func transfer(_ firmware: Data, dash: TftMockDash, run: TransferRun = TransferRun(),
                          pipe: PipeConnection? = nil) async throws -> PipeConnection {
        let connection = pipe ?? PipeConnection(dash: dash)
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: connection,
                                            timing: run.timing, events: run.clientEvents)
        return connection
    }

    private func assertDelivered(_ firmware: Data, to dash: TftMockDash, _ what: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(dash.verified, what, file: file, line: line)
        XCTAssertTrue(dash.installed, what, file: file, line: line)
        XCTAssertEqual(dash.stream, firmware, "\(what): what the dash received", file: file, line: line)
        XCTAssertEqual(dash.file, firmware.dropFirst(TftWiFiOta.packetSize),
                       "\(what): ota.zip = the stream without the header packet", file: file, line: line)
    }

    // MARK: - 逐帧比对

    func testGoldenScenariosMatchTheAndroidClientFrameByFrame() async throws {
        for scenario in Reference.fixture.scenarios {
            let what = scenario.name
            let dash = TftMockDash(window: scenario.window)
            let firmware = Reference.firmware(count: scenario.size, seed: UInt32(scenario.seed ?? 1))
            XCTAssertEqual(hex(md5(firmware)), scenario.md5, what)
            XCTAssertEqual(String(format: "%08x", ninebotIapChecksum(firmware)), scenario.crc, what)

            if let cut = scenario.cutAfter {
                // 第一遍：传到一半车机断线，客户端应当报错而不是假装成功
                dash.closeAfter = cut
                let first = TransferRun()
                do {
                    try await transfer(firmware, dash: dash, run: first)
                    XCTFail("\(what): the first attempt should have failed")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("断开了连接"),
                                  "\(what): \(error.localizedDescription)")
                }
                XCTAssertTrue(dash.closed, what)
                XCTAssertFalse(dash.verified, what)
                dash.reconnect()
            }

            let run = TransferRun()
            let connection = try await transfer(firmware, dash: dash, run: run)
            assertDelivered(firmware, to: dash, what)
            XCTAssertEqual(run.digest, scenario.digest, what)
            XCTAssertEqual(run.events.count, scenario.eventCount, what)
            if let events = scenario.events { XCTAssertEqual(run.events, events, what) }
            XCTAssertEqual(connection.receivedFrames, run.sentFrames,
                           "\(what): the dash saw exactly the frames the client traced")
            XCTAssertEqual(run.progress.last?.0, 100, what)
            let packets = (scenario.size + 127) / 128
            XCTAssertEqual(run.progress.last?.2, packets, what)
            // 有断点的场景第二遍只发断点之后的包；其余从头到尾，再加 BEGIN / CRC / RESET
            let resumedFrom = scenario.cutAfter.map { $0 + 1 } ?? 0
            XCTAssertEqual(run.sentFrames.count, packets - resumedFrom + 3, what)
        }
    }

    /// 一个真实 TFT 固件包的大小：4,116,336 字节 = 32,159 包 = 252 个窗口。
    func testFullSizeFirmwareMatchesTheReferenceDigest() async throws {
        let full = Reference.fixture.fullSize
        let firmware = Reference.firmware(count: full.size, seed: UInt32(full.seed))
        XCTAssertEqual(firmware.count, 4_116_336)
        let dash = TftMockDash()
        let run = TransferRun()
        let started = Date()
        try await transfer(firmware, dash: dash, run: run)
        print("WIFIOTA full-size transfer took \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
        assertDelivered(firmware, to: dash, "full size")
        XCTAssertEqual(run.events.count, full.eventCount)
        XCTAssertEqual(run.digest, full.digest)
        XCTAssertEqual(run.sentFrames.count, full.packets + 3, "writes + BEGIN + CRC + RESET")
        XCTAssertEqual(run.resendRounds, 0)
    }

    func testResponsesMayArriveFragmentedAndBuriedInGarbage() async throws {
        let reference = Reference.fixture.scenarios.first { $0.name == "a_157_packets" }!
        let firmware = Reference.firmware(count: reference.size)
        let dash = TftMockDash()
        let run = TransferRun()
        let pipe = PipeConnection(dash: dash)
        pipe.fragmentSize = 3
        pipe.garbageBefore = [0x00, 0x5A, 0x77, 0xA5]
        try await transfer(firmware, dash: dash, run: run, pipe: pipe)
        assertDelivered(firmware, to: dash, "fragmented")
        XCTAssertEqual(run.digest, reference.digest, "the frames on the wire are the same")
    }

    // MARK: - 仅在 TFT 数据传输期间允许停止

    private func assertStopped(_ task: Task<Void, Error>, pipe: PipeConnection, dash: TftMockDash,
                               file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await task.value
            XCTFail("停止后不应报告写入完成", file: file, line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, error.localizedDescription, file: file, line: line)
        }
        XCTAssertEqual(pipe.openedCount, 1, file: file, line: line)
        XCTAssertTrue(pipe.closedByClient, file: file, line: line)
        XCTAssertEqual(dash.beginCount, 1, file: file, line: line)
        XCTAssertTrue(pipe.receivedFrames.allSatisfy {
            [TftWiFiOta.cmdIapBegin, TftWiFiOta.cmdIapWrite].contains(Hex.data($0).u8(5))
        }, "停止后不能发送校验、重启或其他命令", file: file, line: line)
        XCTAssertFalse(dash.verified, file: file, line: line)
        XCTAssertFalse(dash.installed, file: file, line: line)
    }

    func testStopAfterBeginPreventsFirstWrite() async {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let task = Task {
            try await TftWiFiOTAClient(makeConnection: { _ in pipe }).write(
                firmware: Reference.firmware(count: 1024), host: "192.168.1.1",
                onTransferStart: {
                    XCTAssertEqual(dash.beginCount, 1)
                    withUnsafeCurrentTask { $0?.cancel() }
                },
                onFinalizing: { XCTFail("停止后不能进入校验") },
                onStage: { _ in }, onProgress: { _, _, _ in XCTFail("未发送数据") })
        }
        await assertStopped(task, pipe: pipe, dash: dash)
        XCTAssertEqual(pipe.receivedFrames.count, 1)
    }

    func testStopDuringWindowPreventsNextBatch() async {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        pipe.transformResponses = { frame, responses in
            if frame.u8(5) == TftWiFiOta.cmdIapWrite, frame.u8(6) == 3 {
                withUnsafeCurrentTask { $0?.cancel() }
            }
            return responses
        }
        let task = Task {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 20000), connection: pipe)
        }
        await assertStopped(task, pipe: pipe, dash: dash)
        XCTAssertEqual(dash.stream.count, 4 * TftWiFiOta.packetSize)
    }

    func testStopWhileWaitingForWriteAckDoesNotRetry() async {
        let dash = TftMockDash(window: 4)
        let pipe = PipeConnection(dash: dash)
        let waiting = expectation(description: "已发一窗，不返回确认")
        pipe.transformResponses = { frame, responses in
            guard frame.u8(5) == TftWiFiOta.cmdIapWrite else { return responses }
            if !responses.isEmpty { waiting.fulfill() }
            return []
        }
        let task = Task {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 1024), connection: pipe)
        }
        await fulfillment(of: [waiting], timeout: 2)
        task.cancel()
        await assertStopped(task, pipe: pipe, dash: dash)
        XCTAssertEqual(dash.stream.count, 4 * TftWiFiOta.packetSize)
    }

    func testStopAtLastBoundaryStillBlocksVerification() async {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let events = TftWiFiOTAClient.Events(onFinalizing: { withUnsafeCurrentTask { $0?.cancel() } })
        let task = Task {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 1024),
                                                connection: pipe, events: events)
        }
        await assertStopped(task, pipe: pipe, dash: dash)
        XCTAssertEqual(dash.stream.count, 1024)
    }

    @MainActor
    func testLateCancellationAfterVerifyStartedDoesNotInterruptReset() async throws {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let firmware = Reference.firmware(count: 1024)
        var task: Task<Void, Error>!
        var canStop = false
        let events = TftWiFiOTAClient.Events(onTransferStart: { canStop = true }, onFinalizing: {
            XCTAssertTrue(canStop)
            canStop = false
        })
        pipe.transformResponses = { frame, responses in
            if frame.u8(5) == TftWiFiOta.cmdIapCrc {
                XCTAssertFalse(canStop)
                task.cancel()
            }
            return responses
        }
        task = Task {
            try await TftWiFiOTAClient.transfer(firmware: firmware, connection: pipe, events: events)
        }
        try await task.value
        XCTAssertTrue(task.isCancelled)
        assertDelivered(firmware, to: dash, "校验开始后应等重启请求发送完成")
    }

    func testNoRemainingPacketsDoNotOfferStop() async throws {
        var finished = false
        try await TftPacketTransfer.run(
            hasPackets: false, onTransferStart: { XCTFail("断点已到末尾") },
            onFinalizing: { finished = true }, onCancel: { XCTFail("不应中止") }, sendPackets: {})
        XCTAssertTrue(finished)
    }

    // MARK: - 故障

    func testOneLostPacketIsResentOnce() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.dropOnce = [5]
        let run = TransferRun()
        try await transfer(firmware, dash: dash, run: run)
        assertDelivered(firmware, to: dash, "one drop")
        XCTAssertEqual(run.resendRounds, 1)
        XCTAssertTrue(run.stages.contains { $0.contains("从第 6 包继续") }, "\(run.stages)")
        // 0…127 一遍，5…127 重发一遍，128…156，再加 BEGIN / CRC / RESET
        XCTAssertEqual(run.sentFrames.count, 128 + 123 + 29 + 3)
    }

    func testTwoLostPacketsInOneWindowTakeTwoRounds() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.dropOnce = [5, 60]
        let run = TransferRun()
        try await transfer(firmware, dash: dash, run: run)
        assertDelivered(firmware, to: dash, "two drops")
        XCTAssertEqual(run.resendRounds, 2)
    }

    func testAPacketLostInALaterWindow() async throws {
        let firmware = Reference.firmware(count: 40000)
        let dash = TftMockDash()
        dash.dropOnce = [200]
        let run = TransferRun()
        try await transfer(firmware, dash: dash, run: run)
        assertDelivered(firmware, to: dash, "later window")
        XCTAssertEqual(run.resendRounds, 1)
        XCTAssertTrue(run.stages.contains { $0.contains("从第 201 包继续") }, "\(run.stages)")
    }

    /// 丢掉的那个包每次重发都还丢：车机会一遍遍要求重传，重发 5 轮之后放弃。
    func testGivesUpAfterFiveResendRounds() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.dropAlways = [5]
        let run = TransferRun()
        do {
            try await transfer(firmware, dash: dash, run: run)
            XCTFail("should give up")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("连续 5 次要求重传"), error.localizedDescription)
        }
        XCTAssertEqual(run.resendRounds, 5)
        XCTAssertFalse(dash.verified)
        XCTAssertFalse(dash.installed)
    }

    func testNoAnswerAtAllTimesOut() async throws {
        let dash = TftMockDash()
        dash.mute = true
        let run = TransferRun()
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run)
            XCTFail("should time out")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("IAP BEGIN"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("没有应答"), error.localizedDescription)
        }
        XCTAssertEqual(run.sentFrames.count, 1, "nothing is sent after an unanswered BEGIN")
    }

    func testTheDashGoingSilentAfterBeginTimesOut() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        let run = TransferRun()
        let pipe = PipeConnection(dash: dash)
        pipe.muteAfterResponses = 1
        do {
            try await transfer(firmware, dash: dash, run: run, pipe: pipe)
            XCTFail("should time out")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("确认第 128/157 包超时"), error.localizedDescription)
        }
        XCTAssertFalse(dash.installed)
    }

    func testRefusedWhileTheVehicleIsMoving() async throws {
        let dash = TftMockDash()
        dash.stationary = false
        let run = TransferRun()
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run)
            XCTFail("BEGIN must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("BEGIN 被车机拒绝"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("静止"), error.localizedDescription)
        }
        XCTAssertEqual(run.sentFrames.count, 1)
        XCTAssertEqual(dash.beginCount, 1)
    }

    func testVehicleStartsMovingMidTransfer() async throws {
        let dash = TftMockDash()
        dash.moveAt = 100
        let run = TransferRun()
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run)
            XCTFail("the dash must abort")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("WRITE 失败"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("中止"), error.localizedDescription)
        }
        XCTAssertTrue(dash.closed)
        XCTAssertFalse(dash.verified)
        XCTAssertFalse(dash.installed)
    }

    func testUnknownFirmwareHeaderIsRefused() async throws {
        let run = TransferRun()
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        do {
            try await transfer(Reference.firmware(count: 20000, header: false), dash: dash, run: run, pipe: pipe)
            XCTFail("the dash must refuse")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("包头"), error.localizedDescription)
        }
        XCTAssertTrue(dash.closed)
        XCTAssertFalse(dash.installed)
        // 车机处理了 BEGIN 和第 0 包（包头不对）之后断开，同一批里后面的包没有人读
        XCTAssertEqual(pipe.receivedFrames.count, 2)
    }

    func testVerifyFailureInstallsNothing() async throws {
        let run = TransferRun()
        let dash = TftMockDash()
        dash.corruptForVerify = true
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run)
            XCTFail("verification must fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验失败"), error.localizedDescription)
        }
        XCTAssertTrue(dash.closed)
        XCTAssertFalse(dash.verified)
        XCTAssertFalse(dash.installed)
        // 校验没过就不该发 RESET
        XCTAssertFalse(run.sentFrames.contains { Hex.data($0).u8(5) == TftWiFiOta.cmdIapReset })
    }

    func testACorruptedResponseStopsTheTransfer() async throws {
        let run = TransferRun()
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        pipe.corruptFirstResponse = true
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run, pipe: pipe)
            XCTFail("must stop")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验和"), error.localizedDescription)
        }
        XCTAssertTrue(pipe.closedByClient)
        XCTAssertEqual(run.sentFrames.count, 1)
    }

    /// 最后一个窗口的确认重复到达：这条旧确认不能被当成校验结果。校验其实没过 → 必须报失败。
    func testADuplicatedWindowAckIsNotMistakenForTheVerifyResult() async throws {
        let dash = TftMockDash()
        dash.duplicateFinalAck = true
        dash.corruptForVerify = true
        let run = TransferRun()
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run)
            XCTFail("the stale ack must not pass as the verify result")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验失败"), error.localizedDescription)
        }
        XCTAssertFalse(dash.installed)
        // 校验没过就不该发 RESET
        XCTAssertFalse(run.sentFrames.contains { Hex.data($0).u8(5) == TftWiFiOta.cmdIapReset })
    }

    func testADuplicatedWindowAckDoesNotDisturbAGoodVerify() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.duplicateFinalAck = true
        let run = TransferRun()
        try await transfer(firmware, dash: dash, run: run)
        assertDelivered(firmware, to: dash, "duplicated ack")
        // BEGIN 应答 + 两个窗口的确认 + 重复的那条 + 校验应答
        XCTAssertEqual(run.receivedFrames.count, 1 + 2 + 1 + 1)
    }

    func testSuccessfulWriteAckWithConstantIndexAdvancesBySentWindow() async throws {
        let firmware = Reference.firmware(count: 300 * 128)
        let dash = TftMockDash(window: 128)
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        let fixedAck = Hex.data(try XCTUnwrap(Reference.fixture.vectors["ack_127"]))
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapWrite else { return replies }
            return replies.map { $0.u8(6) == 0 ? fixedAck : $0 }
        }
        try await transfer(firmware, dash: dash, run: run, pipe: pipe)
        XCTAssertEqual(run.receivedFrames.filter { $0 == hex(fixedAck) }.count, 3)
        XCTAssertEqual(run.progress.filter { $0.percent < 100 }.map { $0.done }, [128, 256, 300])
        XCTAssertEqual(run.sentFrames.count, 300 + 3)
        XCTAssertEqual(run.resendRounds, 0)
        XCTAssertEqual(run.stages.filter { $0.contains("WRITE status=0") }.count, 1)
        assertDelivered(firmware, to: dash, "constant WRITE ACK index")
    }

    func testResendRequestIsNotLostWhenAStaleSuccessFollows() async throws {
        let firmware = Reference.firmware(count: 20_000)
        let dash = TftMockDash()
        dash.dropOnce = [126]
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        let stale = Hex.data(try XCTUnwrap(Reference.fixture.vectors["ack_127"]))
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapWrite,
                  replies.first?.u8(6) == 5 else { return replies }
            return replies + [stale]
        }
        try await transfer(firmware, dash: dash, run: run, pipe: pipe)
        XCTAssertEqual(run.resendRounds, 1)
        assertDelivered(firmware, to: dash, "status 5 before stale success")
    }

    func testSilentHalfwayWindowDoesNotAdvanceWithoutAnAck() async throws {
        let firmware = Reference.firmware(count: 512 * 128)
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        XCTAssertEqual(TftWiFiOTAClient.Timing.production.writeTimeout, 20)
        XCTAssertEqual(TftWiFiOTAClient.Timing.production.writeWindowLimit, 20)
        run.timing.writeTimeout = 0.05
        pipe.muteAfterResponses = 2 // BEGIN + first window
        do {
            try await transfer(firmware, dash: dash, run: run, pipe: pipe)
            XCTFail("a missing response is not status=0")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("256/512 包超时"), error.localizedDescription)
        }
        XCTAssertEqual(run.progress.last?.done, 128)
        XCTAssertEqual(dash.expectedIndex, 255)
        XCTAssertEqual(dash.beginCount, 1)
        XCTAssertFalse(dash.installed)
        XCTAssertEqual(run.sentFrames.count, 257)
    }

    private func assertVerifyRejection(_ firmware: Data, dash: TftMockDash, pipe: PipeConnection,
                                       file: StaticString = #filePath, line: UInt = #line) async {
        let run = TransferRun()
        do {
            try await transfer(firmware, dash: dash, run: run, pipe: pipe)
            XCTFail("a stale WRITE ACK must not mask a rejected VERIFY", file: file, line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验失败"), error.localizedDescription,
                          file: file, line: line)
        }
        let commands = run.sentFrames.map { Hex.data($0).u8(5) }
        XCTAssertEqual(commands.last, TftWiFiOta.cmdIapCrc, file: file, line: line)
        XCTAssertFalse(commands.contains(TftWiFiOta.cmdIapReset), file: file, line: line)
        XCTAssertFalse(run.progress.contains { $0.percent == 100 }, file: file, line: line)
        XCTAssertFalse(dash.verified, file: file, line: line)
        XCTAssertFalse(dash.installed, file: file, line: line)
    }

    func testPriorWindowSuccessCannotHideIncompleteFirmwareAtVerify() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.dropOnce = [156]
        let pipe = PipeConnection(dash: dash)
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapWrite, request.u8(6) == 28,
                  dash.expectedIndex == 155 else { return replies }
            return [Hex.data(Reference.fixture.vectors["ack_127"]!)] + replies
        }
        await assertVerifyRejection(firmware, dash: dash, pipe: pipe)
        XCTAssertTrue(dash.log.contains("drop packet 156"))
    }

    func testWindowAckArrivingAfterVerifyRequestCannotHideVerifyFailure() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.corruptForVerify = true
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapCrc else { return replies }
            return [Hex.data(Reference.fixture.vectors["ack_127"]!)] + replies
        }
        do {
            try await transfer(firmware, dash: dash, run: run, pipe: pipe)
            XCTFail("a late WRITE ACK must not mask a rejected VERIFY")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验失败"), error.localizedDescription)
        }
        XCTAssertFalse(dash.installed)
        XCTAssertFalse(run.sentFrames.contains { Hex.data($0).u8(5) == TftWiFiOta.cmdIapReset })
    }

    private func unindexedSuccessAck() -> Data {
        var legacyAck: [UInt8] = [0x5A, 0xA5, 0, 0x23, 0x3E, 0x0B, 0]
        let checksum = ReferenceChecksum.of(legacyAck, from: 2, to: legacyAck.count)
        legacyAck.append(contentsOf: [UInt8(checksum & 0xFF), UInt8(checksum >> 8)])
        return Data(legacyAck)
    }

    func testCoalescedUnindexedWriteAcksCannotHideVerifyFailure() async throws {
        let firmware = Reference.firmware(count: 20_000)
        let dash = TftMockDash()
        dash.corruptForVerify = true
        let pipe = PipeConnection(dash: dash)
        let ack = unindexedSuccessAck()
        var injected = false
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapWrite, dash.expectedIndex == 156,
                  replies.count == 1 else { return replies }
            // 同一 TCP 数据块的第二条成功应答仍属于 WRITE。
            injected = true
            return [ack + ack]
        }
        await assertVerifyRejection(firmware, dash: dash, pipe: pipe)
        XCTAssertTrue(injected)
    }

    func testTransferStillAcceptsUnindexedWindowAcknowledgements() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let legacyAck = unindexedSuccessAck()
        pipe.transformResponses = { request, replies in
            guard request.u8(5) == TftWiFiOta.cmdIapWrite else { return replies }
            return replies.map { $0.u8(6) == 0 ? legacyAck : $0 }
        }
        try await transfer(firmware, dash: dash, pipe: pipe)
        assertDelivered(firmware, to: dash, "unindexed acknowledgements")
    }

    func testEightByteTailIsSentUnpaddedAndMockRejectionStopsTransfer() async throws {
        let firmware = Reference.firmware(count: 2 * 128 + 8)
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        do {
            try await transfer(firmware, dash: dash, run: run, pipe: pipe)
            XCTFail("the mock rejects a payload of eight bytes")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("断开"), error.localizedDescription)
        }
        XCTAssertTrue(dash.log.contains("assert: payload too short"))
        XCTAssertEqual(pipe.receivedFrames.count, 4)
        let last = try XCTUnwrap(pipe.receivedFrames.last)
        let tail = try XCTUnwrap(TftWireFrame(Hex.data(last)))
        XCTAssertEqual(tail.command, TftWiFiOta.cmdIapWrite)
        XCTAssertEqual(tail.index, 2)
        XCTAssertEqual(tail.raw.count, 17)
        XCTAssertEqual(tail.payload, Data(firmware.suffix(8)))
        XCTAssertFalse(run.sentFrames.contains { Hex.data($0).u8(5) == TftWiFiOta.cmdIapReset })
        XCTAssertFalse(run.progress.contains { $0.percent == 100 })
        XCTAssertFalse(dash.verified)
        XCTAssertFalse(dash.installed)
    }

    func testFailedTargetValidationDoesNotSendBegin() async throws {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let events = TftWiFiOTAClient.Events(validateConnection: {
            throw BLEError.message("target no longer matches")
        })
        do {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 300), connection: pipe, events: events)
            XCTFail("validation must run before BEGIN")
        } catch {
            XCTAssertEqual(error.localizedDescription, "target no longer matches")
        }
        XCTAssertEqual(pipe.openedCount, 1)
        XCTAssertTrue(pipe.receivedFrames.isEmpty)
        XCTAssertTrue(pipe.closedByClient)
    }

    func testLowBatteryBeforeWiFiBeginDoesNotSendFirmwareFrames() async throws {
        try await assertBatteryBlocksWiFiBegin(10, expected: .tooLow(10))
    }

    func testMissingBatteryBeforeWiFiBeginDoesNotSendFirmwareFrames() async throws {
        try await assertBatteryBlocksWiFiBegin(nil, expected: .unavailable)
    }

    private func assertBatteryBlocksWiFiBegin(_ percent: Int?, expected: FirmwareWriteBattery.CheckError) async throws {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let events = TftWiFiOTAClient.Events(validateConnection: {
            _ = try FirmwareWriteBattery.checkedPercentage(percent)
        })
        do {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 300), connection: pipe, events: events)
            XCTFail("a low or unknown battery must block the upgrade")
        } catch {
            XCTAssertEqual(error as? FirmwareWriteBattery.CheckError, expected)
        }
        XCTAssertEqual(pipe.openedCount, 1)
        XCTAssertTrue(pipe.receivedFrames.isEmpty)
        XCTAssertTrue(pipe.closedByClient)
    }

    func testElevenPercentAllowsWiFiTransfer() async throws {
        let dash = TftMockDash()
        let firmware = Reference.firmware(count: 300)
        let events = TftWiFiOTAClient.Events(validateConnection: {
            _ = try FirmwareWriteBattery.checkedPercentage(11)
        })
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: PipeConnection(dash: dash), events: events)
        assertDelivered(firmware, to: dash, "11% battery")
    }

    func testResetSendFailureDoesNotReportCompletion() async throws {
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let run = TransferRun()
        pipe.failingSendCommand = TftWiFiOta.cmdIapReset
        do {
            try await transfer(Reference.firmware(count: 1024), dash: dash, run: run, pipe: pipe)
            XCTFail("failed RESET must not be reported as sent")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("校验通过，重启请求未确认"), error.localizedDescription)
        }
        XCTAssertTrue(dash.verified)
        XCTAssertFalse(dash.installed)
        XCTAssertNotEqual(run.progress.last?.percent, 100)
    }

    // MARK: - 断点续传

    func testConnectionDroppedThenResumedFromTheBreakpoint() async throws {
        let firmware = Reference.firmware(count: 20000)
        let dash = TftMockDash()
        dash.closeAfter = 130
        let first = TransferRun()
        do {
            try await transfer(firmware, dash: dash, run: first)
            XCTFail("first attempt must fail")
        } catch {}
        XCTAssertTrue(dash.closed)
        XCTAssertFalse(dash.installed)
        XCTAssertEqual(dash.saved[md5(firmware)]?.expected, 130)

        dash.reconnect()
        let second = TransferRun()
        try await transfer(firmware, dash: dash, run: second)
        assertDelivered(firmware, to: dash, "resumed")
        XCTAssertEqual(second.sentFrames.count, 157 - 131 + 3, "packets 131…156 + BEGIN / CRC / RESET")
        XCTAssertTrue(second.stages.contains { $0.contains("断点") && $0.contains("从第 132 包继续") }, "\(second.stages)")
        XCTAssertEqual(dash.beginCount, 2)
    }

    func testResumeIsNotOfferedForADifferentFirmware() async throws {
        let first = Reference.firmware(count: 20000, seed: 1)
        let dash = TftMockDash()
        dash.closeAfter = 100
        do { try await transfer(first, dash: dash) } catch {}
        XCTAssertTrue(dash.closed)
        dash.reconnect()

        let other = Reference.firmware(count: 20000, seed: 2)
        let run = TransferRun()
        try await transfer(other, dash: dash, run: run)
        assertDelivered(other, to: dash, "other firmware")
        XCTAssertFalse(run.stages.contains { $0.contains("断点") }, "a different MD5 must start from scratch")
        XCTAssertEqual(run.sentFrames.count, 157 + 3)
    }

    // MARK: - 根本不该发

    func testEmptyFirmwareIsRejectedBeforeConnecting() async throws {
        let dash = TftMockDash()
        let run = TransferRun()
        let pipe = PipeConnection(dash: dash)
        do {
            try await transfer(Data(), dash: dash, run: run, pipe: pipe)
            XCTFail("must refuse")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("固件为空"), error.localizedDescription)
        }
        XCTAssertEqual(pipe.openedCount, 0)
    }

    func testInstrumentReportsItsOwnFirmwareSizeLimit() async throws {
        let dash = TftMockDash()
        let run = TransferRun()
        let pipe = PipeConnection(dash: dash)
        do {
            try await transfer(Data(count: TftMockDash.stockMaxFirmwareSize + 8), dash: dash, run: run, pipe: pipe)
            XCTFail("must refuse")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("太大"), error.localizedDescription)
        }
        XCTAssertEqual(pipe.openedCount, 1)
        XCTAssertEqual(run.sentFrames.count, 1, "the instrument refuses BEGIN before receiving firmware data")
    }

    func testAFailedConnectionIsReported() async throws {
        let dash = TftMockDash()
        dash.powerOff()
        let run = TransferRun()
        let pipe = PipeConnection(dash: dash)
        do {
            try await transfer(Reference.firmware(count: 20000), dash: dash, run: run, pipe: pipe)
            XCTFail("must fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("连不上车机"), error.localizedDescription)
        }
        XCTAssertEqual(pipe.openedCount, 1)
        XCTAssertTrue(run.sentFrames.isEmpty, "nothing is sent on a connection that never opened")
    }

    func testEverySendIsAtMostFourPackets() async throws {
        // 车机 AP 的收包 kfifo 只有 1024 字节：一次最多交 4 包（约 548 字节）
        XCTAssertEqual(TftWiFiOTAClient.Timing.production.packetsPerSend, 4)
        XCTAssertEqual(4 * (TftWiFiOta.packetSize + 9), 548)
        XCTAssertLessThan(548, 1024 - TftWiFiOta.packetSize)
    }
}

final class TftWiFiConnectionRetryTests: XCTestCase {
    private let host = "192.168.1.1"

    private final class Attempts {
        let dash = TftMockDash()
        var pipes: [PipeConnection] = []
        var failures: [Error] = []
        var failingSendCommand: Int?

        var client: TftWiFiOTAClient {
            TftWiFiOTAClient { [self] _ in
                let pipe = PipeConnection(dash: dash)
                if !failures.isEmpty { pipe.openError = failures.removeFirst() }
                pipe.failingSendCommand = failingSendCommand
                pipes.append(pipe)
                return pipe
            }
        }

        func assertClosed(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(pipes.count, count, file: file, line: line)
            XCTAssertTrue(pipes.allSatisfy { $0.openedCount == 1 && $0.closedByClient }, file: file, line: line)
        }
    }

    func testProbeOpensThreeFreshConnectionsAndSendsNothing() async throws {
        let attempts = Attempts()
        attempts.failures = [TftWiFiOTAClient.ConnectionError.unavailable("暂未就绪"),
                             TftWiFiOTAClient.ConnectionError.unavailable("仍未就绪")]
        let start = DispatchTime.now().uptimeNanoseconds
        try await attempts.client.testConnection(host: host)
        XCTAssertGreaterThanOrEqual(DispatchTime.now().uptimeNanoseconds - start, 800_000_000)
        attempts.assertClosed(3)
        XCTAssertTrue(attempts.pipes.allSatisfy { $0.receivedFrames.isEmpty })
    }

    func testWriteStopsAfterThirdFailureAndReportsLastReason() async {
        let attempts = Attempts()
        attempts.failures = (1...3).map { TftWiFiOTAClient.ConnectionError.unavailable("失败 \($0)") }
        do {
            try await attempts.client.write(firmware: Reference.firmware(count: 300), host: host,
                                            validateConnection: { XCTFail("没有连上仪表") },
                                            onBegin: { XCTFail("不得发送 BEGIN") },
                                            onStage: { _ in }, onProgress: { _, _, _ in })
            XCTFail("不能继续尝试第四次连接")
        } catch {
            XCTAssertEqual(error.localizedDescription, "失败 3")
        }
        attempts.assertClosed(3)
        XCTAssertEqual(attempts.dash.beginCount, 0)
    }

    func testWriteValidatesOnceOnSuccessfulRetryBeforeBegin() async throws {
        let attempts = Attempts()
        attempts.failures = [TftWiFiOTAClient.ConnectionError.unavailable("尚未开始监听")]
        var stages: [String] = []
        let firmware = Reference.firmware(count: 300)
        try await attempts.client.write(firmware: firmware, host: host, validateConnection: {
            XCTAssertEqual(attempts.pipes.count, 2)
            XCTAssertEqual(attempts.dash.beginCount, 0)
            stages.append("validate")
        }, onBegin: { stages.append("begin") }, onStage: { _ in }, onProgress: { _, _, _ in })
        attempts.assertClosed(2)
        XCTAssertEqual(stages, ["validate", "begin"])
        XCTAssertEqual(attempts.dash.beginCount, 1)
        XCTAssertEqual(attempts.dash.stream, firmware)
    }

    func testCancellationAndPermissionDenialAreFinal() async {
        for failure: Error in [CancellationError(), TftWiFiOTAClient.ConnectionError.localNetworkDenied] {
            let attempts = Attempts()
            attempts.failures = [failure]
            do {
                try await attempts.client.testConnection(host: host)
                XCTFail("取消或未授权时必须停止")
            } catch {
                XCTAssertEqual(error.localizedDescription, failure.localizedDescription)
            }
            attempts.assertClosed(1)
        }
    }

    func testCancellationBetweenAttemptsStopsBeforeCreatingAnotherConnection() async {
        let attempts = Attempts()
        attempts.failures = [TftWiFiOTAClient.ConnectionError.unavailable("尚未开始监听")]
        let task = Task { [host] in
            try await attempts.client.testConnection(host: host) { stage in
                if stage.contains("重试") { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await task.value
            XCTFail("已取消任务不应再次连接")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        attempts.assertClosed(1)
    }

    func testValidationFailureAfterOpenNeverReconnects() async {
        let attempts = Attempts()
        do {
            try await attempts.client.write(firmware: Reference.firmware(count: 300), host: host,
                                            validateConnection: {
                throw TftWiFiOTAClient.ConnectionError.unavailable("连接目标已改变")
            }, onBegin: { XCTFail("不得发送 BEGIN") }, onStage: { _ in }, onProgress: { _, _, _ in })
            XCTFail("复核失败必须停止")
        } catch {
            XCTAssertEqual(error.localizedDescription, "连接目标已改变")
        }
        attempts.assertClosed(1)
        XCTAssertEqual(attempts.dash.beginCount, 0)
    }

    func testBeginAndTransferFailuresNeverReconnect() async {
        for command in [TftWiFiOta.cmdIapBegin, TftWiFiOta.cmdIapWrite, TftWiFiOta.cmdIapCrc, TftWiFiOta.cmdIapReset] {
            let attempts = Attempts()
            attempts.failingSendCommand = command
            do {
                try await attempts.client.write(firmware: Reference.firmware(count: 300), host: host,
                                                onStage: { _ in }, onProgress: { _, _, _ in })
                XCTFail("发送失败后不得重连")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("模拟发送失败"), error.localizedDescription)
            }
            attempts.assertClosed(1)
            XCTAssertFalse(attempts.dash.installed)
        }
    }
}

// 只检查原包在客户端的序列化。到 VERIFY 即停，不模拟仪表是否接受该固件。
private final class OriginalBINReceiver: TftTcpConnection {
    enum End: Error { case atVerify, invalid }
    private let expected: Data
    private var parser = RequestStream()
    private var pending: [Data] = []
    private var began = false
    private(set) var received = Data()
    private(set) var writes = 0
    private(set) var tail = 0
    private(set) var acks = 0

    init(_ expected: Data) { self.expected = expected }
    func open() async throws {}
    func close() {}
    func receive(timeout: TimeInterval?) async -> TftTcpChunk {
        pending.isEmpty ? .timeout : .data(pending.removeFirst())
    }

    func send(_ data: Data) async throws {
        parser.append(data)
        while let frame = parser.next() {
            let n = frame.u8(2)
            guard ReferenceChecksum.of([UInt8](frame), from: 2, to: 7 + n) == frame.u16le(7 + n),
                  frame.u8(3) == 0x3E, frame.u8(4) == 0x23 else { throw End.invalid }
            let part = frame.slice(7, 7 + n)
            switch frame.u8(5) {
            case 7:
                guard !began, n == 20, Int(part.u32le(0)) == expected.count,
                      part.slice(4, 20) == md5(expected) else { throw End.invalid }
                began = true
                pending.append(Hex.data(try XCTUnwrap(Reference.fixture.vectors["begin_ok_reply"])))
            case 8:
                guard began, n > 0, n == min(128, expected.count - received.count),
                      part == expected.slice(received.count, received.count + n),
                      frame.u8(6) == writes % 128 else { throw End.invalid }
                received.append(part)
                writes += 1
                tail = n
                if writes % 128 == 0 || received.count == expected.count {
                    pending.append(Hex.data(try XCTUnwrap(Reference.fixture.vectors["ack_127"])))
                    acks += 1
                }
            case 9:
                let sum = received.reduce(UInt64(0)) { $0 + UInt64($1) }
                guard n == 4, received == expected,
                      part.u32le(0) == ~UInt32(truncatingIfNeeded: sum) else { throw End.invalid }
                throw End.atVerify
            default:
                throw End.invalid
            }
        }
    }
}

extension TftWiFiOtaTransferTests {
    func testMMAX2StockTFT262EveryPacketMatchesOriginalBIN() async throws {
        try await checkMMAX2BIN(.tftStock, asset: FirmwareCatalog.mmax2TftStock, writes: 31_024, tail: 56)
    }

    func testMMAX2CardToggle262EveryPacketMatchesOriginalBIN() async throws {
        try await checkMMAX2BIN(.mmax2TftCardToggle262, asset: FirmwareCatalog.mmax2TftCardToggle262,
                                writes: 31_003, tail: 80)
    }

    #if THEME_STORE && !NTM_LOCAL
    func testMarket8TFTsSendAllOriginalBytesWithPartialAndFullFinalPackets() async throws {
        try await checkMMAX2BIN(.mmax2TftMarket8_257, asset: FirmwareCatalog.mmax2TftMarket8_257,
                                writes: 31_908, tail: 128)
        try await checkMMAX2BIN(.mmax2TftMarket8_262, asset: FirmwareCatalog.mmax2TftMarket8_262,
                                writes: 31_627, tail: 32)
    }
    #endif

    private func checkMMAX2BIN(_ kind: WriteKind, asset: FirmwareAsset, writes: Int, tail: Int) async throws {
        let raw = try XCTUnwrap(FirmwareCatalog.readBundled(asset.fileName))
        let firmware = try kind.loadData(profile: .mmax2, customDIS: nil, customTFT: nil)
        let receiver = OriginalBINReceiver(raw)
        do {
            try await TftWiFiOTAClient.transfer(firmware: firmware, connection: receiver)
            XCTFail("传输应止于校验请求")
        } catch OriginalBINReceiver.End.atVerify {}
        XCTAssertEqual(receiver.writes, writes)
        XCTAssertEqual(receiver.acks, (writes + 127) / 128)
        XCTAssertEqual(receiver.tail, tail)
        XCTAssertEqual(receiver.received, raw)
        XCTAssertEqual(sha256Hex(receiver.received), asset.sha256)
    }
}
