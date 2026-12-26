import XCTest
@testable import NinebotDebug

final class MarketCompatibilityTests: XCTestCase {
    // 目录中的第一个程序为开机动画。第二个程序 ID 为 1，从指令 1 开始。
    private func programs(mainCount: Int = 1) -> Data {
        var bytes = Data(count: 144 + (mainCount + 1) * 16)
        func put(_ value: Int, _ offset: Int, size: Int = 2) {
            for i in 0..<size { bytes[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        put(2, 114)
        put(128, 116, size: 4)
        put(144, 120, size: 4)
        put(mainCount + 1, 124, size: 4)
        put(1, 132)
        put(1, 136)
        put(1, 138)
        put(mainCount, 140)
        bytes[144] = 45 // 不支持的指令仅在开机动画中
        bytes[161] = 10 // 主表操作数，不是指令
        return bytes
    }

    func testSceneFlagsRequireAnUnambiguousProgramWithValidBounds() {
        var bytes = programs()
        XCTAssertFalse(NTMFile.Scenes(bytes).boot)
        bytes[24] = 129
        XCTAssertTrue(NTMFile.Scenes(bytes).boot)
        XCTAssertFalse(NTMFile.Scenes(bytes).charge)
        bytes[136] = 8
        XCTAssertEqual(NTMFile.Scenes(bytes).description, "主仪表 · 开机动画 · 充电画面")
        bytes[138] = 2
        XCTAssertFalse(NTMFile.Scenes(bytes).charge)
        bytes[136] = 0
        XCTAssertFalse(NTMFile.Scenes(bytes).boot)
        bytes[116] = 250
        XCTAssertFalse(NTMFile.Scenes(bytes).boot)
        XCTAssertFalse(NTMFile.Scenes(Data()).charge)
    }

    func testCompatibleBMWAndProgramLimit() throws {
        XCTAssertNil(try NTMFile.bundledAlternative().manual8Incompatibility)
        XCTAssertNil(NTMFile.manual8Incompatibility(in: programs(mainCount: 4096)))
        for count in [4097, 7151, 13130] {
            let message = try XCTUnwrap(NTMFile.manual8Incompatibility(in: programs(mainCount: count)))
            XCTAssertTrue(message.contains(String(count)))
            XCTAssertTrue(message.contains("4096"))
        }
    }

    func testOnlyMainProgramOpcodesAreChecked() {
        var bytes = programs(mainCount: 3)
        for op: UInt8 in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 13, 14, 15, 16, 17, 19, 20, 26, 27, 31, 32, 34, 35, 38] {
            bytes[192] = op
            XCTAssertNil(NTMFile.manual8Incompatibility(in: bytes))
        }
        for op: UInt8 in [11, 12, 18, 21, 22, 28, 33, 36, 37, 39, 43, 44, 45, 255] {
            bytes[192] = op
            XCTAssertNotNil(NTMFile.manual8Incompatibility(in: bytes))
        }
    }

    func testSmoothNeedlesRequireExactBMWIdentifierAndRecognizedChannels() {
        var bytes = programs(mainCount: 2)
        bytes.replaceSubrange(160..<164, with: [10, 0, 2, 62])
        bytes.replaceSubrange(176..<180, with: [10, 1, 55, 63])
        XCTAssertNotNil(NTMFile.manual8Incompatibility(in: bytes))
        bytes.replaceSubrange(28..<40, with: "bmw_id6_full".utf8)
        XCTAssertNil(NTMFile.manual8Incompatibility(in: bytes))
        bytes[40] = 65
        XCTAssertNotNil(NTMFile.manual8Incompatibility(in: bytes))
        bytes[40] = 0
        bytes[179] = 62
        XCTAssertNotNil(NTMFile.manual8Incompatibility(in: bytes))
    }

    func testIndeterminateStructureDoesNotTriggerCompatibilityClaim() {
        var bytes = programs()
        bytes[160] = 11
        for offset in [114, 116, 120, 124, 138, 140] {
            var invalid = bytes
            invalid[offset] = 255
            XCTAssertNil(NTMFile.manual8Incompatibility(in: invalid))
        }
        XCTAssertNil(NTMFile.manual8Incompatibility(in: bytes.dropLast()))
        XCTAssertNil(NTMFile.manual8Incompatibility(in: Data()))
    }
}
