import XCTest
@testable import NinebotDebug

final class FirmwareImportTests: XCTestCase {
    private func file(containing data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("bin")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testValidContainerKeepsOriginalEncryptedBytes() throws {
        let encoded = NinebotTEA().encrypt(Data(repeating: 0x31, count: 1028))
        let url = try file(containing: encoded)
        for isTFT in [false, true] {
            let result = try FirmwareCatalog.loadExternal(url: url, isTFT: isTFT)
            XCTAssertTrue(result.containerChecked)
            XCTAssertEqual(result.data, encoded)
            XCTAssertEqual(result.sha256, sha256Hex(encoded))
            XCTAssertNil(result.knownLabel)
        }
    }

    func testCorruptedAlignedContainerIsRejectedForBothTargets() throws {
        var encoded = NinebotTEA().encrypt(Data(repeating: 0x31, count: 1028))
        encoded[0] ^= 0xff
        XCTAssertTrue(encoded.count.isMultiple(of: 8))
        let url = try file(containing: encoded)
        for isTFT in [false, true] {
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(url: url, isTFT: isTFT))
        }
    }

    func testEmptyFileIsRejectedForBothTargets() throws {
        let url = try file(containing: Data())
        for isTFT in [false, true] {
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(url: url, isTFT: isTFT))
        }
    }

    func testUnalignedRawImportsPreserveBytesAndReportUnchecked() throws {
        // The TFT sample reproduces the byte count of a FullAB file.
        for (isTFT, size) in [(false, 257), (true, 4_135_091)] {
            let raw = Data(repeating: 0x5a, count: size)
            let url = try file(containing: raw)
            let result = try FirmwareCatalog.loadExternal(url: url, isTFT: isTFT)
            XCTAssertFalse(result.containerChecked)
            let kind: WriteKind = isTFT ? .customTFT : .customDIS
            let confirmation = kind.describe(profile: .mmax2, customDIS: isTFT ? nil : result,
                                             customTFT: isTFT ? result : nil)
            XCTAssertTrue(confirmation.message.contains("无法校验容器"))
            XCTAssertEqual(try kind.loadData(profile: .mmax2, customDIS: isTFT ? nil : result,
                                             customTFT: isTFT ? result : nil), raw)
            XCTAssertEqual(result.data, raw)
            XCTAssertEqual(result.sha256, sha256Hex(raw))
            XCTAssertNil(result.knownLabel)
        }
    }

    func testKnownImportsAreIdentifiedByHashAfterRenaming() throws {
        for (isTFT, asset) in [(false, FirmwareCatalog.disStock), (true, FirmwareCatalog.tftStock)] {
            let bin = try FirmwareCatalog.load(asset)
            let url = try file(containing: bin)
            let result = try FirmwareCatalog.loadExternal(url: url, isTFT: isTFT)
            XCTAssertEqual(result.knownLabel, asset.label)
            XCTAssertEqual(result.sha256, asset.sha256)
            XCTAssertEqual(result.data, bin)
        }
    }
}
