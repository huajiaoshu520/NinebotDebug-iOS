import XCTest
@testable import NinebotDebug

final class BatteryProfileTests: XCTestCase {
    private let session = VehicleSession(deviceID: UUID(), serial: "1RDA0000000000", generation: UUID())

    private let readings = BfgReadings(values: [.soc: 60])

    func testAllProfileValuesAndVoltageException() {
        for raw in UInt8.min...UInt8.max {
            let profile = BfgProfile(raw: raw)
            XCTAssertEqual(profile != nil, raw & 0x0F < 3)
        }
        for voltage in [48, 60, 72] {
            let choices = BfgProfile.options(voltage: voltage)
            XCTAssertTrue(choices.allSatisfy { $0.voltage == voltage })
            XCTAssertEqual(choices.map(\.capacityMAh), [
                10_500, 13_000, 14_000, 18_000, 20_000, 22_000, voltage == 48 ? 24_500 : 26_000,
                36_000, 38_000, 39_000, 45_000, 46_000, 52_000, 55_000
            ])
        }
        XCTAssertTrue(BfgProfile.options(voltage: 61).isEmpty)
        XCTAssertEqual(BfgProfile(raw: 0x52)?.capacityMAh, 24_500)
        XCTAssertEqual(BfgProfile(raw: 0x51)?.capacityMAh, 26_000)
    }

    func testProfileFramesRejectOtherBoardsAndMalformedReplies() throws {
        let frame = Data([0x5A, 0xA5, 1, 0x10, 0x3E, 4, 0, 0x52])
        let profile = try BfgProfileProtocol.decode(frame)
        XCTAssertEqual(profile.voltage, 48)
        XCTAssertEqual(BfgProfileProtocol.readRequest, Data([0x5A, 0xA5, 1, 0x3E, 0x10, 1, 0, 2]))
        XCTAssertEqual(BfgProfileProtocol.writeRequest(profile), Data([0x5A, 0xA5, 1, 0x3E, 0x10, 2, 0, 0x52]))
        XCTAssertEqual(try BfgProfileProtocol.decode(Data([0x5A, 0xA5, 2, 0x10, 0x3E, 4, 0, 0x52, 0])), profile)
        for index in frame.indices {
            var bad = frame
            bad[index] ^= 1
            XCTAssertThrowsError(try BfgProfileProtocol.decode(bad))
        }
        XCTAssertThrowsError(try BfgProfileProtocol.decode(Data()))
        XCTAssertFalse(BfgProfileProtocol.matchesWrite(frame))
        XCTAssertTrue(BfgProfileProtocol.matchesWrite(Data([0x5A, 0xA5, 0, 0x10, 0x3E, 5, 0])))
        XCTAssertFalse(BfgProfileProtocol.matchesWrite(Data([0x5A, 0xA5, 0, 0x10, 0x3E, 5, 1])))
    }

    func testRestoreUsesOriginalRawByteAcrossWritesAndReads() throws {
        var state = BatteryProfileState()
        let original = try XCTUnwrap(BfgProfile(raw: 0xF1))
        state.record(original, readings: readings, for: session)
        state.select(capacityMAh: 20_000)
        state.select(capacityMAh: 18_000)
        XCTAssertEqual(state.selected, original)
        state.select(voltage: 48)
        state.select(voltage: 60)
        XCTAssertEqual(state.selected, original)
        XCTAssertNil(state.target(for: session, restore: false))
        state.select(voltage: 48)
        state.select(capacityMAh: 24_500)
        let target = try XCTUnwrap(state.target(for: session, restore: false))
        XCTAssertEqual(target.raw, 0x52)
        try state.prepareWrite(actual: original, soc: 60, session: session, connection: session.generation)
        XCTAssertNil(state.current)
        XCTAssertNil(state.target(for: session, restore: true))
        try state.verify(target, target: target, readings: readings, session: session, connection: session.generation)
        state.record(target, readings: readings, for: session)
        XCTAssertEqual(state.target(for: session, restore: true)?.raw, 0xF1)
        try state.prepareWrite(actual: target, soc: 60, session: session, connection: session.generation)
        XCTAssertEqual(state.backup, original)
        try state.verify(original, target: original, readings: readings, session: session, connection: session.generation)
        XCTAssertNil(state.target(for: session, restore: true))
    }

    func testChangedOriginalOrInvalidConnectionStopsWriteAndMismatchRecordsActualValue() throws {
        var state = BatteryProfileState()
        let original = try XCTUnwrap(BfgProfile(raw: 0x41))
        let actual = try XCTUnwrap(BfgProfile(raw: 0x01))
        state.record(original, readings: readings, for: session)
        XCTAssertThrowsError(try state.prepareWrite(actual: original, soc: 60, session: session, connection: UUID()))
        XCTAssertThrowsError(try state.prepareWrite(actual: actual, soc: 60, session: session, connection: session.generation))
        XCTAssertNil(state.backup)
        XCTAssertEqual(state.current, actual)
        XCTAssertEqual(state.mode, .unknown)
        state.record(actual, readings: readings, for: session)
        try state.prepareWrite(actual: actual, soc: 60, session: session, connection: session.generation)
        XCTAssertThrowsError(try state.verify(original, target: actual, readings: readings, session: session, connection: session.generation))
        XCTAssertEqual(state.current, original)
        XCTAssertEqual(state.backup, actual)
    }

    func testReadOnlySerialAndSessionIsolation() throws {
        let profile = try XCTUnwrap(BfgProfile(raw: 0x10))
        let changed = try XCTUnwrap(BfgProfile(raw: 0x90))
        var state = BatteryProfileState()
        state.record(profile, readings: readings, for: session)
        try state.prepareWrite(actual: profile, soc: 60, session: session, connection: session.generation)
        try state.verify(changed, target: changed, readings: readings, session: session, connection: session.generation)
        for next in [
            VehicleSession(deviceID: session.deviceID, serial: session.serial, generation: UUID()),
            VehicleSession(deviceID: UUID(), serial: session.serial, generation: session.generation),
            VehicleSession(deviceID: session.deviceID, serial: "2PDD0000000000", generation: session.generation)
        ] {
            var copy = state
            XCTAssertNil(copy.target(for: next, restore: true))
            XCTAssertThrowsError(try copy.prepareWrite(actual: changed, soc: 60, session: next, connection: next.generation))
            XCTAssertThrowsError(try copy.verify(profile, target: profile, readings: readings, session: next, connection: next.generation))
            copy.record(changed, readings: readings, for: next)
            XCTAssertNil(copy.backup)
        }
        for serial in ["", " N4DE0000000000", "n4di0000000000"] {
            let restricted = VehicleSession(deviceID: UUID(), serial: serial, generation: UUID())
            state.record(changed, readings: readings, for: restricted)
            state.select(voltage: 60)
            XCTAssertNil(state.target(for: restricted, restore: false))
            XCTAssertThrowsError(try state.prepareWrite(actual: changed, soc: 60, session: restricted, connection: restricted.generation))
        }
    }

    func testExtendedRegistersMatchSourceLengthAndLittleEndian() {
        let cases: [(BfgRegister, UInt8, UInt8, UInt8)] = [
            (.soc, 0x10, 0x02, 1), (.capacity, 0x10, 0x1C, 2), (.packVoltage, 0x01, 0xB1, 2),
            (.meterVersion, 0x01, 0x3D, 2), (.dashVersion, 0x01, 0x1A, 2),
            (.colorVersion, 0x01, 0xD1, 2), (.centreVersion, 0x09, 0x02, 2)
        ]
        XCTAssertEqual(cases.count, BfgRegister.allCases.count)
        for (register, board, index, length) in cases {
            XCTAssertEqual(register.request, Data([0x5A, 0xA5, 1, 0x3E, board, 1, index, length]))
            let reply = Data([0x5A, 0xA5, 2, board, 0x3E, 4, index, 0x29, 0x04])
            XCTAssertEqual(register.value(in: reply), length == 1 ? 0x29 : 0x0429)
            for offset in 0...6 {
                var invalid = reply
                invalid[offset] ^= 1
                XCTAssertNil(register.value(in: invalid))
            }
            XCTAssertNil(register.value(in: Data()))
            let short = Data([0x5A, 0xA5, 1, board, 0x3E, 4, index, 52])
            XCTAssertEqual(register.value(in: short), length == 1 ? 52 : nil)
        }
        let values = BfgReadings(values: [.meterVersion: 0x0429, .dashVersion: 0x0641, .colorVersion: 0x025F])
        XCTAssertEqual(values.version(.meterVersion), "4.2.9")
        XCTAssertEqual(values.version(.dashVersion), "6.4.1")
        XCTAssertEqual(values.version(.colorVersion), "2.5.15")
        XCTAssertEqual(values.version(.centreVersion), "未知")
    }

    func testUnknownCommunicationBlocksWriteAndRestoreUntilFreshReading() throws {
        let original = try XCTUnwrap(BfgProfile(raw: 0x52))
        let changed = try XCTUnwrap(BfgProfile(raw: 0x01))
        var state = BatteryProfileState()
        state.record(original, readings: BfgReadings(values: [.soc: 11, .capacity: 24_500]), for: session)
        XCTAssertEqual(state.mode, .standard)
        state.select(voltage: 60)
        XCTAssertNotNil(BatteryProfileConfirmation(state, session: session, restore: false))
        XCTAssertEqual(BatteryProfileConfirmation.waitSeconds, 3)
        for invalid in [nil, -1, 0, 10, 101] as [Int?] {
            var copy = state
            XCTAssertThrowsError(try copy.prepareWrite(actual: original, soc: invalid, session: session,
                                                       connection: session.generation))
            XCTAssertNil(copy.backup)
        }
        try state.prepareWrite(actual: original, soc: 11, session: session, connection: session.generation)
        XCTAssertNil(state.readings.soc)
        XCTAssertEqual(state.mode, .unknown)
        for telemetry in [BfgReadings(), BfgReadings(values: [.soc: 101, .capacity: 20_000])] {
            state.record(changed, readings: telemetry, for: session)
            state.select(voltage: 48)
            XCTAssertEqual(state.mode, .unknown)
            XCTAssertNil(BatteryProfileConfirmation(state, session: session, restore: true))
            XCTAssertNil(BatteryProfileConfirmation(state, session: session, restore: false))
            XCTAssertThrowsError(try state.prepareWrite(actual: changed, soc: 100, session: session,
                                                        connection: session.generation))
            XCTAssertEqual(state.backup, original)
        }
        for telemetry in [readings, BfgReadings(values: [.soc: 100, .capacity: 24_500])] {
            state.record(changed, readings: telemetry, for: session)
            XCTAssertEqual(state.mode, .compatible)
            XCTAssertEqual(BatteryProfileConfirmation(state, session: session, restore: true)?.target, original)
        }
    }

    @MainActor
    func testReadbackRetriesDelaysAndStopsAtFirstMatch() async throws {
        let original = try XCTUnwrap(BfgProfile(raw: 0x52))
        let target = try XCTUnwrap(BfgProfile(raw: 0x01))
        var delays = [UInt64]()
        let readback = try await BatteryProfileReadback.poll(target: target, sleep: { delays.append($0) }) { attempt in
            if attempt == 2 { throw BLEError.message("超时") }
            return attempt == 4 ? target : original
        }
        XCTAssertEqual(readback, target)
        XCTAssertEqual(delays, [800_000_000, 1_000_000_000, 1_000_000_000, 1_000_000_000])
        var attempts = 0
        _ = try await BatteryProfileReadback.poll(target: target, sleep: { _ in }) { attempt in
            attempts = attempt
            return target
        }
        XCTAssertEqual(attempts, 1)
        do {
            _ = try await BatteryProfileReadback.poll(target: target, sleep: { _ in }) { attempt in
                attempts = attempt
                throw BLEError.message("超时")
            }
            XCTFail("不应接受回读失败")
        } catch {
            XCTAssertEqual(attempts, 4)
        }
        do {
            _ = try await BatteryProfileReadback.poll(target: target, sleep: { _ in }) { attempt in
                attempts = attempt
                throw CancellationError()
            }
            XCTFail("切换会话后不应继续回读")
        } catch is CancellationError {
            XCTAssertEqual(attempts, 1)
        }
    }
}
