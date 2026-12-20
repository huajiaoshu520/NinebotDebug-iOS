import XCTest
@testable import NinebotDebug

final class ProtocolCompatibilityTests: XCTestCase {
    func testStandardContainerRoundTripAndMalformedInput() throws {
        let plain = Data((0..<1028).map { UInt8(truncatingIfNeeded: $0) })
        let tea = NinebotTEA()
        var encoded = tea.encrypt(plain)
        XCTAssertEqual(try tea.decrypt(encoded), plain)
        encoded[0] ^= 0xff
        XCTAssertThrowsError(try tea.decrypt(encoded))
        XCTAssertThrowsError(try tea.decrypt(Data([1, 2, 3])))
    }

    func testBundledProtocolSelfTest() {
        // Exercise the same stock DIS, initial frame and session checks as the app.
        XCTAssertTrue(ProtocolSelfTest.run().passed)
        XCTAssertEqual(FirmwareCatalog.disStock.size, 385_024)
        XCTAssertEqual(FirmwareCatalog.disStock.sha256,
                       "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5")
    }

    func testTEAOutputSizesAtPaddingBoundaries() {
        // Independent expected lengths include the four-byte checksum.
        for (length, expected) in [(4, 8), (5, 16), (8, 16), (12, 16), (13, 24), (64, 72)] {
            let sample = Data((0..<length).map { UInt8($0) })
            let encoded = NinebotTEA().encrypt(sample)
            XCTAssertEqual(encoded.count, expected, "Input length \(length)")
            XCTAssertEqual(encoded, NinebotTEA().encrypt(sample))
        }
    }

    func testEncryption2RejectsCorruptedSessionFrame() throws {
        let session = try NinebotEncryption2(bluetoothName: "TEST-DEVICE")
        try session.establish(password: NinebotEncryption2.randomBytes(16),
                              auth: NinebotEncryption2.randomBytes(16))
        let sample = Data([0x5a, 0xa5, 0x0e, 0x3e, 0x04, 0x5c, 0x00]) + Data(repeating: 0, count: 14)
        var wire = try session.encryptFrame(counter: 2, plain: sample)
        let decoded = try session.decryptFrame(wire)
        XCTAssertTrue(decoded.valid)
        XCTAssertEqual(decoded.counter, 2)
        XCTAssertEqual(decoded.plain, sample)

        wire[wire.count - 1] ^= 0xff
        XCTAssertFalse(try session.decryptFrame(wire).valid)
    }
}
