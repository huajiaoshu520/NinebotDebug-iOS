import XCTest
@testable import NinebotDebug

final class FirmwareWriteBatteryTests: XCTestCase {
    func testWriteRequiresMoreThanThirtyPercent() throws {
        for percent in [0, 12, 29, 30] {
            XCTAssertThrowsError(try FirmwareWriteBattery.checkedPercentage(percent)) { error in
                XCTAssertEqual(error as? FirmwareWriteBattery.CheckError, .tooLow(percent))
            }
        }
        XCTAssertEqual(try FirmwareWriteBattery.checkedPercentage(31), 31)
        XCTAssertEqual(try FirmwareWriteBattery.checkedPercentage(100), 100)
    }

    func testUnverifiableBatteryPreventsWriting() {
        for reading in [nil, -1, 101] as [Int?] {
            XCTAssertThrowsError(try FirmwareWriteBattery.checkedPercentage(reading)) { error in
                XCTAssertEqual(error as? FirmwareWriteBattery.CheckError, .unavailable)
            }
        }
    }

    func testAcceptsStockBatteryReplyFormats() {
        XCTAssertTrue(matchesReply(reply([30])))
        XCTAssertEqual(FirmwareWriteBattery.percentage(from: reply([30])), 30)
        XCTAssertEqual(FirmwareWriteBattery.percentage(from: reply([31, 0])), 31)
        XCTAssertEqual(FirmwareWriteBattery.percentage(from: reply([0])), 0)
    }

    func testRejectsMismatchedOrMalformedReplies() {
        XCTAssertFalse(matchesReply(reply([88], board: 0x23)))
        XCTAssertFalse(matchesReply(reply([88], destination: 0x01)))
        XCTAssertFalse(matchesReply(reply([88], command: 0x0B)))
        XCTAssertFalse(matchesReply(reply([88], register: 0x32)))
        XCTAssertFalse(matchesReply(Data([0x5A, 0xA5, 0])))
        XCTAssertNil(FirmwareWriteBattery.percentage(from: reply([])))
        XCTAssertNil(FirmwareWriteBattery.percentage(from: reply([255, 0])))
        XCTAssertNil(FirmwareWriteBattery.percentage(from: reply([31, 0, 0])))
        XCTAssertNil(FirmwareWriteBattery.percentage(from: reply([31], declaredLength: 2)))
    }

    private func matchesReply(_ data: Data) -> Bool {
        FirmwareWriteBattery.matchesReply(data, board: 0x01, destination: 0x3E, command: 0x04)
    }

    private func reply(
        _ payload: [UInt8], board: UInt8 = 0x01, destination: UInt8 = 0x3E,
        command: UInt8 = 0x04, register: UInt8 = 0xB5, declaredLength: UInt8? = nil
    ) -> Data {
        Data([0x5A, 0xA5, declaredLength ?? UInt8(payload.count), board, destination, command, register] + payload)
    }
}
