import XCTest
@testable import NinebotDebug

final class DiagnosticFrameTests: XCTestCase {
    func testReadFromPickerAndFullFrameUseSameBytes() throws {
        let read = try DiagnosticFrame.read(module: 0x10, index: "0")
        XCTAssertEqual(read.bytes, BfgProfileProtocol.readRequest)
        XCTAssertFalse(read.isWrite)
        XCTAssertEqual(try DiagnosticFrame(hex: "5a a5 01 3e 10 01 00 02\n").bytes, read.bytes)
        XCTAssertTrue(read.matches(Hex.data("5AA501103E040052")))
        XCTAssertTrue(read.matches(Hex.data("5AA502103E04005200")))
        for text in ["", "5AA501043E040052", "5AA501103E040152", "5AA501103E050052",
                     "5AA5011001040052", "5AA500103E0400", "5AA502103E040052", "5AA503103E0400520001"] {
            XCTAssertFalse(read.matches(Hex.data(text)), text)
        }
    }

    func testRejectsMalformedAndNonRegisterCommands() {
        for text in ["", "5AA5013E1001000", "5AA5013E1001000Z", "5AA5013E10010000", "5AA5023E10010002",
                     "5AA5013E10020052", "5AA5013E23070001", "5AA5013E045D0001", "5AA5013E04FF0001",
                     "5AA5010110010002", "5AA501FF10010002", "5AA5033E010201010203"] {
            XCTAssertThrowsError(try DiagnosticFrame(hex: text), text)
        }
        for index in ["-1", "FF0", "0Z", "", "+2"] {
            XCTAssertThrowsError(try DiagnosticFrame.read(module: 1, index: index))
        }
        XCTAssertThrowsError(try DiagnosticFrame.read(module: 0x23, index: "00"))
    }

    func testWriteAcknowledgementMatchesModuleAndCommand() throws {
        let write = try DiagnosticFrame(hex: "5AA5013E01021201")
        XCTAssertTrue(write.isWrite)
        XCTAssertTrue(write.matches(Hex.data("5AA500013E0512")))
        XCTAssertTrue(write.matches(Hex.data("5AA500013E0500")))
        XCTAssertFalse(write.matches(Hex.data("5AA500013E0513")))
        XCTAssertFalse(write.matches(Hex.data("5AA500043E0512")))
        XCTAssertFalse(write.matches(Hex.data("5AA500013E0412")))
    }

    func testDisplayRestoreRequiresSameDeviceAndSerialOnNewConnectionOnce() {
        var restore = DisplayRestore()
        let other = VehicleSession(deviceID: UUID(), serial: "1RDA0000000000", generation: UUID())
        let original = VehicleSession(deviceID: UUID(), serial: "0WDA0000000000", generation: UUID())
        let reconnect = VehicleSession(deviceID: original.deviceID, serial: original.serial, generation: UUID())
        XCTAssertFalse(restore.schedule(after: other, wasEnabled: true))
        XCTAssertFalse(restore.ready(for: reconnect))
        XCTAssertFalse(restore.schedule(after: original, wasEnabled: false))
        XCTAssertFalse(restore.ready(for: reconnect))
        XCTAssertTrue(restore.schedule(after: original, wasEnabled: true))
        XCTAssertFalse(restore.consume(for: original))
        XCTAssertFalse(restore.consume(for: VehicleSession(deviceID: other.deviceID, serial: original.serial, generation: UUID())))
        XCTAssertFalse(restore.consume(for: VehicleSession(deviceID: original.deviceID, serial: "0WDA1111111111", generation: UUID())))
        XCTAssertTrue(restore.consume(for: reconnect))
        XCTAssertFalse(restore.consume(for: reconnect))
    }
}
