import XCTest
@testable import NinebotDebug

final class BatteryProfileTests: XCTestCase {
    private let session = VehicleSession(deviceID: UUID(), serial: "1RDA0000000000", generation: UUID())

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
        state.record(original, for: session)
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
        try state.prepareWrite(actual: original, session: session, connection: session.generation)
        XCTAssertNil(state.current)
        XCTAssertNil(state.target(for: session, restore: true))
        try state.verify(target, target: target, session: session, connection: session.generation)
        state.record(target, for: session)
        XCTAssertEqual(state.target(for: session, restore: true)?.raw, 0xF1)
        try state.prepareWrite(actual: target, session: session, connection: session.generation)
        XCTAssertEqual(state.backup, original)
        try state.verify(original, target: original, session: session, connection: session.generation)
        XCTAssertNil(state.target(for: session, restore: true))
    }

    func testChangedOriginalOrInvalidConnectionStopsWriteAndMismatchRecordsActualValue() throws {
        var state = BatteryProfileState()
        let original = try XCTUnwrap(BfgProfile(raw: 0x41))
        let actual = try XCTUnwrap(BfgProfile(raw: 0x01))
        state.record(original, for: session)
        XCTAssertThrowsError(try state.prepareWrite(actual: original, session: session, connection: UUID()))
        XCTAssertThrowsError(try state.prepareWrite(actual: actual, session: session, connection: session.generation))
        XCTAssertNil(state.backup)
        XCTAssertEqual(state.current, actual)
        try state.prepareWrite(actual: actual, session: session, connection: session.generation)
        XCTAssertThrowsError(try state.verify(original, target: actual, session: session, connection: session.generation))
        XCTAssertEqual(state.current, original)
        XCTAssertEqual(state.backup, actual)
    }

    func testReadOnlySerialAndSessionIsolation() throws {
        let profile = try XCTUnwrap(BfgProfile(raw: 0x10))
        let changed = try XCTUnwrap(BfgProfile(raw: 0x90))
        var state = BatteryProfileState()
        state.record(profile, for: session)
        try state.prepareWrite(actual: profile, session: session, connection: session.generation)
        try state.verify(changed, target: changed, session: session, connection: session.generation)
        for next in [
            VehicleSession(deviceID: session.deviceID, serial: session.serial, generation: UUID()),
            VehicleSession(deviceID: UUID(), serial: session.serial, generation: session.generation),
            VehicleSession(deviceID: session.deviceID, serial: "2PDD0000000000", generation: session.generation)
        ] {
            var copy = state
            XCTAssertNil(copy.target(for: next, restore: true))
            XCTAssertThrowsError(try copy.prepareWrite(actual: changed, session: next, connection: next.generation))
            XCTAssertThrowsError(try copy.verify(profile, target: profile, session: next, connection: next.generation))
            copy.record(changed, for: next)
            XCTAssertNil(copy.backup)
        }
        for serial in ["", " N4DE0000000000", "n4di0000000000"] {
            let restricted = VehicleSession(deviceID: UUID(), serial: serial, generation: UUID())
            state.record(changed, for: restricted)
            state.select(voltage: 60)
            XCTAssertNil(state.target(for: restricted, restore: false))
            XCTAssertThrowsError(try state.prepareWrite(actual: changed, session: restricted, connection: restricted.generation))
        }
    }
}
