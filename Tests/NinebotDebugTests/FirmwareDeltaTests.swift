import XCTest
@testable import NinebotDebug

final class FirmwareDeltaTests: XCTestCase {
    func testAllDISImagesMatchOriginalBINAfterLoading() throws {
        var files = Set<String>()
        var derived = Set<String>()
        for profile in FirmwareProfile.allCases {
            for asset in FirmwareCatalog.assets(for: profile) {
                guard case .plainDIS = asset.storage, files.insert(asset.fileName).inserted else { continue }
                if Bundle.main.url(forResource: asset.bundledFileName, withExtension: nil, subdirectory: "Firmware") == nil {
                    derived.insert(asset.fileName)
                }
                let data = try FirmwareCatalog.load(asset)
                XCTAssertEqual(data.count, asset.size, asset.fileName)
                XCTAssertEqual(sha256Hex(data), asset.sha256, asset.fileName)
            }
        }
        XCTAssertEqual(files.count, 39)
        XCTAssertEqual(derived.count, 18)
        XCTAssertTrue(derived.contains(FirmwareCatalog.lightingFirmwareV14.fileName))
        XCTAssertTrue(derived.contains(FirmwareCatalog.vzmixSpeed.fileName))
        XCTAssertTrue(derived.contains(FirmwareCatalog.mz1Speed.fileName))
    }

    func testNewProfilesOnlyOfferUserSuppliedDIS() throws {
        for profile in [FirmwareProfile.vzmix, .mz1_30] {
            let assets = FirmwareCatalog.assets(for: profile)
            XCTAssertEqual(assets.count, 2)
            XCTAssertNil(FirmwareCatalog.tft(for: profile))
            XCTAssertNotNil(profile.manualFirmwareWriteNote)
            for asset in assets {
                XCTAssertTrue(asset.thirdParty)
                XCTAssertTrue(asset.label.contains("第三方用户上传"))
                XCTAssertEqual(try FirmwareCatalog.externalFirmwareLabel(sha256: asset.sha256, isTFT: false), asset.label)
                XCTAssertNil(try FirmwareCatalog.externalFirmwareLabel(sha256: asset.sha256, isTFT: true))
            }
        }
        XCTAssertTrue(FirmwareCatalog.mz1Speed.label.contains("解速 + KW"))
    }

    func testMenuPairMatchesAndroid291() throws {
        let dis = try FirmwareCatalog.load(FirmwareCatalog.lightingFirmwareV14)
        let tft = try FirmwareCatalog.load(FirmwareCatalog.mzMixPowerPanel)
        XCTAssertEqual(sha256Hex(dis), "77c36de59ecd2dcea6e660bf70fddbd4611982922536879fa5ba96feeff4fd5c")
        XCTAssertEqual(sha256Hex(tft), "f18b363b4e31bec5e6acc3a830b90d7d8941900da47ac7914f30b1b695bedd76")
        XCTAssertNil(FirmwareCatalog.readBundled("TFT_Z019CYX25E8C8297_v341_practical_v19_4_blueEncrypt.fw"))
    }

    func testMissingBaseCannotProduceAUsableImage() {
        let asset = FirmwareCatalog.vzmixSpeed
        XCTAssertNil(FirmwareDeltas.rebuild(asset.bundledFileName, expectedSize: asset.size - 4, readBase: { _ in nil }))
    }

    func testPatchBoundsAndFormat() {
        let base = Data([1, 2, 3, 4]).dropFirst()
        XCTAssertEqual(FirmwareDeltas.apply(base: base, patch: "c1,2;lff", expectedSize: 3), Data([3, 4, 255]))
        for patch in ["", "c-1,3", "c0,4", "c1,3", "c0,,3", "c0,3;", "c0,2;c0,2", "c0,1",
                      "c\(Int.max),3", "c1,\(Int.max)", "l1", "l00zzff", "l12345678", "x0,3"] {
            XCTAssertNil(FirmwareDeltas.apply(base: base, patch: patch, expectedSize: 3), patch)
        }
    }
}
