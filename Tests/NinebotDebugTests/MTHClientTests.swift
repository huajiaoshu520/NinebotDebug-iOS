import Foundation
import UIKit
import XCTest
@testable import NinebotDebug

private extension Data {
    mutating func putMTH(_ value: UInt32, at pos: Int) {
        for i in 0..<4 { self[pos + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
    }
    func mthNumber(_ pos: Int) -> UInt32 {
        (0..<4).reduce(UInt32.zero) { $0 | UInt32(self[pos + $1]) << (8 * $1) }
    }
}

private final class MockThemeLink: MTHChannel {
    let transport: MTHTransport
    let device: ThemeDevice
    var closed = false

    init(_ kind: MTHTransport, _ device: ThemeDevice) {
        transport = kind
        self.device = device
    }

    func exchange(_ request: Data, timeout: TimeInterval) throws -> Data {
        XCTAssertFalse(closed)
        if request[5] == 1 { XCTAssertEqual(timeout, transport == .udp ? 1.2 : 3) }
        if [18, 32, 33].contains(request[5]) { XCTAssertEqual(timeout, 14) }
        return try device.answer(request, on: transport)
    }

    func close() { closed = true }
}

/// 本地模拟接收器。每次新建连接仍保留同一份槽位与已接收的数据。
private final class ThemeDevice {
    var requests: [Data] = []
    var connections: [MTHTransport] = []
    var ops: [UInt8] { requests.map { $0[5] } }
    var markLocal = true
    var installed = false
    var active: UInt8 = 255
    var sequence: UInt32 = 0x82190203
    var received = Data()
    var activate = false
    var size: UInt32 = 0
    var sum: UInt32 = 0
    var reject: ((Data) throws -> UInt8)?
    var adjust: ((Data, inout Data) throws -> Void)?
    var ids = Set<UInt32>()

    func client() -> MTHClient {
        return MTHClient { mode in
            self.connections.append(mode)
            return MockThemeLink(mode, self)
        }
    }

    func answer(_ request: Data, on mode: MTHTransport) throws -> Data {
        XCTAssertTrue(request.starts(with: [77, 84, 72, 49, 1]))
        XCTAssertEqual(request[7], 0)
        XCTAssertTrue(ids.insert(request.mthNumber(8)).inserted)
        let body = Data(request.dropFirst(24))
        let op = request[5], slot = request[6], start = Int(request.mthNumber(12))
        let len = request.mthNumber(16), crc = request.mthNumber(20)
        if op != 16 && op != 17 { XCTAssertEqual(body.count, 0) }
        requests.append(request)
        var reply = Data(request.prefix(12))
        reply[5] |= 128
        reply.append(Data(count: 12))
        reply[7] = try reject?(request) ?? 0
        if reply[7] != 0 { return reply }
        switch op {
        case 1:
            reply.putMTH(1048576, at: 12)
            reply.putMTH(1, at: 16)
            if markLocal { reply.putMTH(0x314d544e, at: 20) }
        case 2:
            var records = Data(count: 512)
            if installed {
                let base = 6 * 64
                records[base] = 1
                records.putMTH(size, at: base + 4)
                records.putMTH(sum, at: base + 8)
                records.replaceSubrange((base + 12)..<(base + 16), with: "demo".utf8)
            }
            XCTAssertEqual(len, mode == .udp ? 4 : 0)
            let count = mode == .udp ? 256 : 512
            reply[6] = active
            reply.putMTH(UInt32(count), at: 16)
            reply.putMTH(sequence, at: 20)
            reply.append(records[(start * 64)..<(start * 64 + count)])
        case 16:
            XCTAssertEqual(body, Data("demo".utf8) + Data(count: 16))
            activate = slot == 1
            size = len
            sum = crc
            reply[6] = 6
            reply.putMTH(UInt32(received.count), at: 12)
        case 17:
            XCTAssertEqual(slot, 6)
            XCTAssertEqual(body.count, min(384, Int(size) - start))
            XCTAssertEqual(len, UInt32(body.count))
            XCTAssertEqual(crc, NTMFile.crc(body))
            XCTAssertEqual(start, received.count)
            received.append(body)
            reply.putMTH(UInt32(received.count), at: 12)
        case 18:
            XCTAssertEqual(slot, 6)
            XCTAssertEqual(crc, sum)
            XCTAssertEqual(received.count, Int(size))
            XCTAssertEqual(NTMFile.crc(received), sum)
            installed = true
            if activate { active = 6 }
            sequence &+= 1
            reply[6] = active
            reply.putMTH(6, at: 12)
        case 32, 33:
            XCTAssertEqual(start, slot == 255 ? 0 : Int(sequence))
            XCTAssertEqual(len, slot == 255 ? 0 : 1)
            XCTAssertEqual(crc, slot == 255 ? 0 : sum)
            if op == 32 { active = slot } else { installed = false }
            sequence &+= 1
            reply[6] = active
        default: XCTFail("不应发送操作 \(op)")
        }
        try adjust?(request, &reply)
        return reply
    }
}

final class MTHClientTests: XCTestCase {
    private func fixture(_ count: Int = 937) throws -> NTMFile {
        var bytes = Data(count: 128)
        bytes.append(Data((128..<count).map { UInt8(truncatingIfNeeded: $0) }))
        bytes.putMTH(0x314d544e, at: 0)
        bytes.putMTH(0x10080, at: 4)
        bytes.putMTH(UInt32(count), at: 8)
        bytes.putMTH(NTMFile.crc(bytes.dropFirst(128)), at: 12)
        bytes.putMTH(854 + (480 << 16), at: 20)
        bytes.replaceSubrange(28..<32, with: "demo".utf8)
        bytes.putMTH(NTMFile.crc(bytes.prefix(128)), at: 16)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ntm")
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try NTMFile(url: url)
    }

    @MainActor
    private func connectedModel(_ link: UpgradeHotspotStub) -> AppModel {
        let model = AppModel(upgradeNetwork: link.network)
        let id = UUID(), generation = UUID(), serial = "1RDA0000000000"
        model.client.onRestoredConnection?(id, serial)
        model.client.onIdentity?(id, VehicleIdentity(savedKey: false, authParameter: [],
                                                     serialBytes: Data(serial.utf8), serial: serial), generation)
        model.client.onAuthenticated?(generation)
        return model
    }

    @MainActor
    func testUploadWaitsForConfirmationBeforeAnyThemePacket() async throws {
        let file = try fixture()
        for manual in [false, true] {
            let link = UpgradeHotspotStub()
            let model = connectedModel(link)
            let session = try XCTUnwrap(model.vehicleSession)
            let device = ThemeDevice()
            let hotspot = manual ? ManualTftHotspot(info: link.info, verification: .userConfirmedSSID) : nil
            let task = Task {
                try await model.runThemeAction(.upload(file, manual), session: session, manual: hotspot,
                                               makeClient: { _ in device.client() }) { _ in }
            }
            let prompt = try await waitForHotspotPrompt(model, title: "确认上传")
            XCTAssertEqual(link.events, manual ? ["manual"] : ["read", "join"])
            XCTAssertTrue(device.requests.isEmpty)
            XCTAssertTrue(prompt.message.contains(link.info.ssid))
            XCTAssertFalse(prompt.message.contains(link.info.passphrase))
            XCTAssertTrue(prompt.message.contains(file.name))
            XCTAssertTrue(prompt.message.contains(manual ? "立即启用" : "不自动启用"))
            XCTAssertTrue(model.extraBusy)
            prompt.onConfirm()
            let result = try await task.value
            XCTAssertEqual(result.active, manual ? 6 : 255)
            XCTAssertEqual(device.received, file.data)
            XCTAssertEqual(device.ops.filter { $0 == 18 }.count, 1)
            XCTAssertEqual(Array(link.events.suffix(2)), ["verify","leave"])
            XCTAssertFalse(model.extraBusy)
            XCTAssertFalse(model.logLines.contains { $0.contains(file.name) || $0.contains(link.info.passphrase) })
        }
    }

    @MainActor
    func testThemeCancellationDisconnectAndHotspotSwitchSendNothing() async throws {
        let file = try fixture()
        enum Scenario { case system, prompt, disconnect, background, changed }
        for scenario in [Scenario.system, .prompt, .disconnect, .background, .changed] {
            let link = UpgradeHotspotStub()
            let model = connectedModel(link)
            let session = try XCTUnwrap(model.vehicleSession)
            let device = ThemeDevice()
            if scenario == .system { link.joinError = .userDenied }
            if scenario == .changed { link.verifyError = .differentNetwork }
            let task = Task {
                try await model.runThemeAction(.upload(file, true), session: session,
                                               makeClient: { _ in device.client() }) { _ in }
            }
            if scenario != .system {
                let prompt = try await waitForHotspotPrompt(model, title: "确认上传")
                switch scenario {
                case .system: XCTFail()
                case .prompt: prompt.onCancel?()
                case .disconnect: model.client.onDisconnected?(session.deviceID, "disconnect")
                case .background: task.cancel()
                case .changed: prompt.onConfirm()
                }
            }
            do {
                _ = try await task.value
                XCTFail("Should not upload")
            } catch let error as ThemeHotspotRecovery {
                XCTAssertEqual(scenario, .changed)
                XCTAssertEqual(error.reason, .differentNetwork)
            } catch is CancellationError {
                XCTAssertNotEqual(scenario, .changed)
            }
            XCTAssertNil(model.confirm)
            XCTAssertTrue(device.requests.isEmpty)
            XCTAssertFalse(model.extraBusy)
        }
    }

    @MainActor
    func testManualThemeRetryReservesConnectionUntilDismissal() throws {
        let model = connectedModel(UpgradeHotspotStub())
        XCTAssertTrue(model.canRunMaintenance)
        model.awaitingThemeRetry = true
        XCTAssertFalse(model.canRunMaintenance)
        let session = try XCTUnwrap(model.vehicleSession)
        model.client.onDisconnected?(session.deviceID, "disconnect")
        XCTAssertFalse(model.awaitingThemeRetry)
    }

    @MainActor
    func testThemeListStillReadsSlotsWithoutUploadPrompt() async throws {
        let link = UpgradeHotspotStub()
        let model = connectedModel(link)
        let device = ThemeDevice()
        let session = try XCTUnwrap(model.vehicleSession)
        let result = try await model.runThemeAction(.refresh, session: session,
                                                    makeClient: { _ in device.client() }) { _ in }
        XCTAssertTrue(result.slots.isEmpty)
        XCTAssertNil(model.confirm)
        XCTAssertEqual(device.ops, [1, 2, 2])
    }

    func testPagingAndSlotManagementWithManualReceiver() throws {
        let device = ThemeDevice()
        let client = device.client()
        let file = try fixture()
        let installed = try client.upload(file, activate: false) { _, _ in }
        XCTAssertEqual(device.received, file.data)
        XCTAssertEqual(installed.active, 255)
        XCTAssertEqual(installed.slots, [MTHSlot(id: 6, slug: "demo", title: "demo", size: 937, crc: file.sum)])
        XCTAssertEqual(installed.limit, 1048576)
        let selected = try client.select(6, from: installed)
        XCTAssertEqual(selected.active, 6)
        XCTAssertThrowsError(try client.delete(6, from: selected))
        XCTAssertThrowsError(try client.delete(255, from: selected))
        XCTAssertThrowsError(try client.select(1, from: selected))
        XCTAssertThrowsError(try client.delete(6, from: installed))
        XCTAssertFalse(device.ops.contains(33))
        let reset = try client.select(255, from: selected)
        XCTAssertEqual(reset.active, 255)
        let deleted = try client.delete(6, from: reset)
        XCTAssertEqual(deleted.slots, [])
        XCTAssertEqual(device.ops.filter { $0 == 33 }.count, 1)
    }

    func testManualSessionUses24ByteHeaderAnd384ByteDataWithoutTrailer() throws {
        let device = ThemeDevice()
        let file = try fixture(139968)
        let result = try device.client().upload(file, activate: true) { _, _ in }
        XCTAssertEqual(result.active, 6)
        XCTAssertEqual(device.received, file.data)
        XCTAssertEqual(device.requests.first?.count, 24)
        XCTAssertEqual(device.requests.first { $0[5] == 16 }?.count, 44)
        let frames = device.requests.filter { $0[5] == 17 }
        XCTAssertEqual(frames.count, 365)
        XCTAssertTrue(frames.dropLast().allSatisfy { $0.count == 408 })
        XCTAssertEqual(frames.last?.count, 216)
        XCTAssertTrue(device.requests.filter { $0[5] != 16 && $0[5] != 17 }.allSatisfy { $0.count == 24 })
    }

    func testStandardUploadResumesLastConfirmedOffsetAndRetriesCRC() throws {
        let device = ThemeDevice()
        var interrupted = false, retry = false
        device.reject = { packet in
            if packet[5] == 17, packet.mthNumber(12) == 384 {
                if !interrupted { interrupted = true; throw URLError(.timedOut) }
                if !retry { retry = true; return 5 }
            }
            return 0
        }
        let file = try fixture()
        let result = try device.client().upload(file, activate: true) { _, _ in }
        XCTAssertEqual(device.received, file.data)
        XCTAssertEqual(result.active, 6)
        XCTAssertEqual(device.ops, [1, 16, 17, 17, 1, 16, 17, 17, 17, 18, 2, 2])
    }

    func testLocalLostDataReplyRenegotiatesActualOffset() throws {
        let device = ThemeDevice()
        var lostReply = true
        device.adjust = { packet, _ in
            if packet[5] == 17, lostReply {
                lostReply = false
                throw URLError(.networkConnectionLost)
            }
        }
        let file = try fixture()
        let result = try device.client().upload(file, activate: true) { _, _ in }
        XCTAssertEqual(device.received, file.data)
        XCTAssertEqual(result.active, 6)
        XCTAssertEqual(device.ops, [1, 16, 17, 1, 16, 17, 17, 18, 2, 2])
    }

    func testMixedPagesFallbackToFreshTCPHandshake() throws {
        let device = ThemeDevice()
        device.adjust = { packet, reply in
            if packet[5] == 2, packet.mthNumber(12) == 4 { reply[20] ^= 1 }
        }
        let result = try device.client().catalog()
        XCTAssertEqual(result.transport, .tcp)
        XCTAssertEqual(device.ops, [1, 2, 2, 2, 2, 2, 2, 1, 2])
        XCTAssertEqual(device.connections, [.udp, .tcp])
    }

    func testUDPProbeTimeoutAndLocalProtocolSeparation() throws {
        let device = ThemeDevice()
        device.reject = { [unowned device] _ in
            if device.connections.count == 1 { throw URLError(.timedOut) }
            return 0
        }
        XCTAssertEqual(try device.client().catalog().transport, .tcp)
        device.reject = nil
        device.markLocal = false
        XCTAssertThrowsError(try device.client().upload(fixture(), activate: true) { _, _ in })
        XCTAssertFalse(device.ops.contains(16))
    }

    func testCommitLossOnlyConsultsCatalogAndRefusesWrongChecksum() throws {
        for corrupt in [false, true] {
            let device = ThemeDevice()
            device.adjust = { [unowned device] packet, _ in
                if packet[5] == 18 {
                    if corrupt { device.sum ^= 1 }
                    throw URLError(.timedOut)
                }
            }
            let file = try fixture()
            let upload = { try device.client().upload(file, activate: true) { _, _ in } }
            if corrupt { XCTAssertThrowsError(try upload()) }
            else { XCTAssertEqual(try upload().active, 6) }
            XCTAssertEqual(Array(device.ops.suffix(4)), [18, 1, 2, 2])
            XCTAssertEqual(device.ops.filter { $0 == 18 }.count, 1)
        }
    }

    func testBoundedRetriesAndImmediateFatalRefusal() throws {
        for (op, status, attempts) in [(17, 1, 3), (17, 2, 1), (17, 5, 6), (17, 7, 1), (18, 5, 3)] {
            let device = ThemeDevice()
            device.reject = { $0[5] == UInt8(op) ? UInt8(status) : 0 }
            XCTAssertThrowsError(try device.client().upload(fixture(), activate: true) { _, _ in })
            XCTAssertEqual(device.ops.filter { $0 == op }.count, attempts)
        }
    }

    func testBadHeaderSizeAndDataAcknowledgmentsStopBeforeCommit() throws {
        for (operation, position, value) in [(1, 8, 0), (1, 12, 64), (1, 16, 2), (16, 6, 8),
                                             (16, 12, 999), (17, 6, 7), (17, 12, 123)] {
            let device = ThemeDevice()
            device.adjust = { packet, reply in
                if packet[5] == operation {
                    if position == 8 { reply[8] ^= 1 }
                    else { reply.putMTH(UInt32(value), at: position) }
                }
            }
            XCTAssertThrowsError(try device.client().upload(fixture(), activate: true) { _, _ in })
            XCTAssertFalse(device.ops.contains(18))
        }
    }

    func testNeedleCheckOnlyScansBoundedMainProgram() {
        var bytes = Data(count: 128 + 16 + 32)
        bytes[114] = 2
        bytes.putMTH(128, at: 116)
        bytes.putMTH(144, at: 120)
        bytes.putMTH(2, at: 124)
        bytes[132] = 1 // boot
        bytes[136] = 1 // main
        bytes[138] = 1
        bytes[140] = 1
        bytes[144] = 10
        bytes[161] = 10 // an operand, not the opcode
        XCTAssertFalse(NTMFile.usesNeedleSmoothing(in: bytes))
        bytes[160] = 10
        XCTAssertTrue(NTMFile.usesNeedleSmoothing(in: bytes))
        for offset in [116, 120, 124, 138] {
            var invalid = bytes
            invalid.putMTH(.max, at: offset)
            XCTAssertFalse(NTMFile.usesNeedleSmoothing(in: invalid))
        }
        XCTAssertFalse(NTMFile.usesNeedleSmoothing(in: Data(bytes.prefix(175))))
    }

    func testAlternativeHasExpectedHashAndIsNotOfferedToUnrelatedFiles() throws {
        let file = try NTMFile.bundledAlternative()
        XCTAssertEqual(file.data.count, 150308)
        XCTAssertEqual(sha256Hex(file.data), "81cd7e60c829c80540c62545402a9188a1f177f600448c63eecdef5cbb1a4b92")
        XCTAssertFalse(file.usesNeedleSmoothing)
        XCTAssertFalse(file.hasVerifiedAlternative)
        let unrelated = try fixture(150388)
        XCTAssertThrowsError(try unrelated.compatibleCopy())
        XCTAssertFalse(ThemeAction.upload(unrelated, false).logLabel.contains(unrelated.name))
        let catalog = MTHCatalog(slots: [], active: 255, sequence: 0, transport: .udp, limit: 1048576)
        let item = MTHSlot(id: 0, slug: "PRIVATE", title: "SENSITIVE", size: 180, crc: 0)
        XCTAssertEqual(ThemeAction.delete(item, catalog).logLabel, "删除槽位 1")
    }

    func testCommitFormatRefusalDoesNotRetryOrMisreportCompletion() throws {
        let device = ThemeDevice()
        let client = device.client()
        let logged = expectation(description: "Trace captures COMMIT status")
        client.onStage = { line in
            if line.contains("COMMIT") && line.contains("status=6") { logged.fulfill() }
            XCTAssertFalse(line.contains("demo"))
        }
        device.reject = { $0[5] == 18 ? 6 : 0 }
        XCTAssertThrowsError(try client.upload(fixture(), activate: true) { sent, total in
            XCTAssertLessThan(sent, total)
        }) { error in XCTAssertTrue(error.localizedDescription.contains("状态 6")) }
        wait(for: [logged], timeout: 1)
        XCTAssertEqual(device.ops.filter { $0 == 18 }.count, 1)
        XCTAssertFalse(device.installed)
    }

    func testStoredButInactiveKeepsVerifiedSlotAndDoesNotWriteAgain() throws {
        let device = ThemeDevice()
        device.adjust = { [unowned device] request, reply in
            if request[5] == 18 { device.active = 255; reply[6] = 255 }
        }
        let file = try fixture()
        XCTAssertThrowsError(try device.client().upload(file, activate: true) { _, _ in }) { error in
            let saved = error as? MTHSavedInactive
            XCTAssertEqual(saved?.slot, 6)
            XCTAssertEqual(saved?.catalog.slots.first?.crc, file.sum)
            XCTAssertEqual(saved?.catalog.active, 255)
        }
        XCTAssertEqual(Array(device.ops.suffix(3)), [18, 2, 2])
        XCTAssertEqual(device.ops.filter { $0 == 18 }.count, 1)
    }

    func testCancellationStopsWithoutRetryOrAbort() throws {
        let device = ThemeDevice()
        device.reject = { packet in
            if packet[5] == 17 { throw CancellationError() }
            return 0
        }
        XCTAssertThrowsError(try device.client().upload(fixture(), activate: true) { _, _ in }) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(device.ops, [1, 16, 17])
    }

    func testMaximumSizeUploadAndProgressThrottling() throws {
        let file = try fixture(1048576)
        let device = ThemeDevice()
        let progress = expectation(description: "0% to 100%")
        progress.expectedFulfillmentCount = 101
        progress.assertForOverFulfill = true
        let result = try device.client().upload(file, activate: false) { _, _ in progress.fulfill() }
        wait(for: [progress], timeout: 1)
        XCTAssertEqual(result.slots.first?.size, 1048576)
        XCTAssertEqual(device.ops.filter { $0 == 17 }.count, 2731)
        XCTAssertEqual(device.received, file.data)
    }

    func testMissingActivationNeverReportsCompletion() throws {
        let device = ThemeDevice()
        device.adjust = { [unowned device] request, _ in
            if request[5] == 18 { device.active = 255 }
        }
        XCTAssertThrowsError(try device.client().upload(fixture(), activate: true) {
            XCTAssertLessThan($0, $1)
        })
        XCTAssertTrue(device.installed)
        XCTAssertFalse(device.ops.contains(33))
    }

    func testRepeatedLinkLossStopsAfterSixReconnects() throws {
        let device = ThemeDevice()
        device.reject = { packet in
            if packet[5] == 17 { throw URLError(.timedOut) }
            return 0
        }
        XCTAssertThrowsError(try device.client().upload(fixture(), activate: false) { _, _ in })
        XCTAssertEqual(device.connections.count, 7)
        XCTAssertEqual(device.ops.filter { $0 == 16 }.count, 7)
        XCTAssertFalse(device.ops.contains(18))
    }

    func testLocalResumeAcrossTwoSeparateUserActions() throws {
        let device = ThemeDevice()
        let file = try fixture()
        device.reject = { packet in
            if packet[5] == 17, packet.mthNumber(12) > 0 { throw CancellationError() }
            return 0
        }
        XCTAssertThrowsError(try device.client().upload(file, activate: true) { _, _ in })
        XCTAssertEqual(device.received.count, 384)
        device.reject = nil
        let result = try device.client().upload(file, activate: false) { _, _ in }
        XCTAssertEqual(result.active, 255)
        XCTAssertEqual(device.received, file.data)
        XCTAssertEqual(device.requests.filter { $0[5] == 17 }.map { $0.mthNumber(12) }, [0, 384, 384, 768])
    }

    func testInterruptedHandshakeCanRecoverAtSeventyPercent() throws {
        let file = try fixture(243628)
        for loss in [1,16] {
            let device = ThemeDevice()
            var lostData = false, lostHandshake = false
            device.adjust = { packet,_ in
                if packet[5] == 17, packet.mthNumber(12) == 170880, !lostData {
                    lostData = true
                    throw URLError(.networkConnectionLost)
                }
                if lostData, !lostHandshake, Int(packet[5]) == loss {
                    lostHandshake = true
                    throw URLError(.timedOut)
                }
            }
            let result = try device.client().upload(file, activate: false) { _,_ in }
            XCTAssertTrue(lostData && lostHandshake)
            XCTAssertEqual(device.connections,[.udp,.udp,.udp])
            XCTAssertEqual(device.received,file.data)
            XCTAssertEqual(device.ops.filter { $0 == 17 }.count,635)
            XCTAssertEqual(device.ops.filter { $0 == 18 }.count,1)
            XCTAssertEqual(result.slots.first?.crc,file.sum)
        }
    }

    func testSessionShiftOrRejectedHandshakeStopsBeforeResend() throws {
        for event in ["slot","rewind","jump","reject","cancel"] {
            let device = ThemeDevice()
            var reconnect = false
            device.reject = { packet in
                if packet[5] == 17, packet.mthNumber(12) == 384 {
                    reconnect = true
                    throw URLError(.timedOut)
                }
                if reconnect, packet[5] == 1 {
                    if event == "cancel" { throw CancellationError() }
                    if event == "reject" { return 2 }
                }
                return 0
            }
            device.adjust = { packet,reply in
                if packet[5] == 16, reconnect {
                    if event == "slot" { reply[6] = 5 }
                    if event == "rewind" { reply.putMTH(0, at:12) }
                    if event == "jump" { reply.putMTH(937, at:12) }
                }
            }
            XCTAssertThrowsError(try device.client().upload(fixture(), activate:false) { _,_ in }) { error in
                if event == "cancel" { XCTAssertTrue(error is CancellationError) }
            }
            XCTAssertEqual(device.connections,[.udp,.udp])
            XCTAssertEqual(device.received.count,384)
            XCTAssertFalse(device.ops.contains(18))
        }
    }

    func testReconnectProbesShareTheSixAttemptBudget() throws {
        let device = ThemeDevice()
        var interrupted = false
        device.reject = { packet in
            if packet[5] == 17 { interrupted = true }
            if interrupted { throw URLError(.timedOut) }
            return 0
        }
        XCTAssertThrowsError(try device.client().upload(fixture(), activate: false) { _,_ in }) { error in
            XCTAssertTrue(error.localizedDescription.contains("已重连 6 次"))
        }
        XCTAssertEqual(device.connections, Array(repeating:.udp, count:7))
        XCTAssertEqual(device.ops.filter { $0 == 16 }.count,1)
        XCTAssertFalse(device.ops.contains(18))
    }

    @MainActor
    func testThemeUploadRestoresIdleTimerAfterConfirmedTransferOrFailure() async throws {
        let original = UIApplication.shared.isIdleTimerDisabled
        defer { UIApplication.shared.isIdleTimerDisabled = original }
        let file = try fixture()
        for fail in [false, true] {
            UIApplication.shared.isIdleTimerDisabled = false
            let link = UpgradeHotspotStub()
            let model = connectedModel(link)
            let session = try XCTUnwrap(model.vehicleSession)
            let device = ThemeDevice()
            device.reject = { request in
                guard request[5] == 17 else { return 0 }
                DispatchQueue.main.sync {
                    XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
                }
                return fail ? 2 : 0
            }
            let task = Task {
                try await model.runThemeAction(.upload(file, false), session: session,
                                               makeClient: { _ in device.client() }) { _ in }
            }
            let prompt = try await waitForHotspotPrompt(model, title: "确认上传")
            XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
            prompt.onConfirm()
            do { _ = try await task.value; XCTAssertFalse(fail) }
            catch { XCTAssertTrue(fail) }
            XCTAssertTrue(device.ops.contains(17))
            XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        }
    }
}

extension MTHClientTests {
    func testManual8RejectsUnsupportedProgramBeforeBeginAndRecognizesNewReceiver() throws {
        let entry = try XCTUnwrap(MarketCatalog.decode(MarketCatalog.seed("index")).first { $0.id == "pure_minimal" })
        let file = try entry.verify(Data(contentsOf: XCTUnwrap(entry.bundled)))
        XCTAssertNotNil(file.manual8Incompatibility)
        for suffix in ["", "MKT0", "MKT1_extra", "MKT2_extra", "MKT1", "MKT2"] {
            let device = ThemeDevice()
            device.adjust = { request, reply in
                if request[5] == 1 { reply.append(contentsOf: suffix.utf8) }
            }
            // Simulate a full receiver, so the test never initiates a DATA transfer.
            device.reject = { $0[5] == 16 ? 3 : 0 }
            XCTAssertThrowsError(try device.client().upload(file, activate: false) { _, _ in })
            XCTAssertEqual(device.ops, ["MKT1", "MKT2"].contains(suffix) ? [1, 16] : [1])
        }
    }
}
