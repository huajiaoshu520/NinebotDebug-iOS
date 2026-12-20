import XCTest
@testable import NinebotDebug

final class BundledTFTTests: XCTestCase {
    func testAllTFTWriteActionsReturnOriginalBINIncludingAliases() throws {
        var names = Set<String>()
        for profile in FirmwareProfile.allCases {
            for kind in WriteKind.allCases {
                guard let asset = kind.bundledAsset(for: profile) else { continue }
                guard kind.isTFT else {
                    XCTAssertNotEqual(asset.storage, .encryptedTFT, asset.fileName)
                    continue
                }
                names.insert(asset.fileName)
                XCTAssertEqual(asset.storage, .encryptedTFT)
                XCTAssertEqual(asset.bundledFileName, asset.fileName)
                let original = try XCTUnwrap(FirmwareCatalog.readBundled(asset.fileName))
                XCTAssertNil(FirmwareCatalog.readBundled(asset.fileName.replacingOccurrences(of: ".bin", with: ".fw")))
                XCTAssertEqual(original.count, asset.size)
                XCTAssertEqual(sha256Hex(original), asset.sha256)
                try FirmwareCatalog.validate(asset)
                let output = try kind.loadData(profile: profile, customDIS: nil, customTFT: nil)
                XCTAssertEqual(output, original, asset.label)
            }
        }
        XCTAssertEqual(names.count, 7)
    }

    func testMissingWrongSizeAndWrongHashAllBlockValidationAndWrite() {
        let asset = FirmwareCatalog.mmax2TftCardToggle
        for (file, size, digest) in [
            ("missing.bin", asset.size, asset.sha256),
            (asset.fileName, asset.size - 1, asset.sha256),
            (asset.fileName, asset.size, FirmwareCatalog.mmax2TftReference.sha256)
        ] {
            let invalid = FirmwareAsset(fileName: file, sha256: digest, storage: .encryptedTFT,
                                        size: size, label: asset.label, thirdParty: true)
            XCTAssertThrowsError(try FirmwareCatalog.validate(invalid))
            XCTAssertThrowsError(try FirmwareCatalog.load(invalid))
        }
    }

    func testVerificationOnlyBINCannotBeLoadedForWriting() throws {
        let asset = FirmwareCatalog.f2zTft
        let readOnly = FirmwareAsset(fileName: asset.fileName, sha256: asset.sha256, storage: .verificationOnly,
                                     size: asset.size, label: asset.label, thirdParty: false)
        try FirmwareCatalog.validate(readOnly)
        XCTAssertThrowsError(try FirmwareCatalog.load(readOnly))
        XCTAssertThrowsError(try FirmwareCatalog.load(readOnly.labeled("只读")))
    }

    func testComparisonDoesNotNeedAPlaintextTFT() throws {
        let results = FirmwareDiff.compareAll(profile: .mz3_30)
        let tft = try XCTUnwrap(results.first { $0.variantName == FirmwareCatalog.mz3StockTft.fileName })
        XCTAssertFalse(tft.failed)
        XCTAssertTrue(tft.summary.contains("不同板卡"))
        XCTAssertTrue(tft.samples.isEmpty)
    }

    func testCustomTFTKeepsOriginalBytesIncludingShortTail() throws {
        let data = Reference.firmware(count: 257)
        let custom = CustomFirmware(name: "custom.bin", data: data, sha256: sha256Hex(data), knownLabel: nil, containerChecked: false)
        let result = try WriteKind.customTFT.loadData(profile: .mmax2, customDIS: nil, customTFT: custom)
        XCTAssertEqual(result, data)
    }
}
