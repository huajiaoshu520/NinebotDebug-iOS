import XCTest
@testable import NinebotDebug

final class BundledTFTTests: XCTestCase {
    func testTFTVersionGroupsCoverOnlyBundledTFTsInCatalogOrder() {
        let versions: [FirmwareProfile: [String]] = [
            .mmax2: ["2.6.2", "2.5.17"], .mzmix2024: ["341"], .untested: ["341"],
            .f2z110: ["342"], .mz3_30: ["607"], .mzmax2025: ["607"],
            .fz3_110: ["607"], .fz330: ["2.5.15"]
        ]
        for profile in FirmwareProfile.allCases {
            let groups = FirmwareCatalog.tftGroups(for: profile)
            XCTAssertEqual(groups.map(\.version), versions[profile] ?? [], profile.rawValue)
            XCTAssertTrue(groups.allSatisfy { !$0.assets.isEmpty }, profile.rawValue)
            let assets = groups.flatMap(\.assets)
            let expected = FirmwareCatalog.assets(for: profile).filter { $0.storage == .encryptedTFT }
            XCTAssertEqual(assets.map(\.fileName), expected.map(\.fileName), profile.rawValue)
            XCTAssertEqual(Set(assets.map(\.fileName)).count, assets.count, profile.rawValue)
            XCTAssertEqual(assets.map(\.sha256), expected.map(\.sha256), profile.rawValue)
        }
    }

    func testTFTGroupsKeepReferencePackagesAndSharedAliasesSeparate() {
        let groups = FirmwareCatalog.tftGroups(for: .mmax2)
        let v262 = [FirmwareCatalog.mmax2TftStock.fileName, FirmwareCatalog.mmax2TftCardToggle262.fileName]
        let v257 = [FirmwareCatalog.mmax2TftReference.fileName, FirmwareCatalog.mmax2TftCardToggle.fileName]
        #if THEME_STORE && !NTM_LOCAL
        let expected = [v262 + [FirmwareCatalog.mmax2TftMarket8_262.fileName],
                        v257 + [FirmwareCatalog.mmax2TftMarket8_257.fileName]]
        #else
        let expected = [v262, v257]
        #endif
        XCTAssertEqual(groups.map { $0.assets.map(\.fileName) }, expected)
        for profile in [FirmwareProfile.fz330, .fz3_110, .mzmax2025, .mz3_30] {
            let stock = FirmwareCatalog.tftGroups(for: profile).first?.assets.first
            XCTAssertEqual(stock?.sha256, FirmwareCatalog.mz3StockTft.sha256, profile.rawValue)
        }
        let mix = FirmwareCatalog.tftGroups(for: .mzmix2024).flatMap(\.assets)
        XCTAssertFalse(mix.contains { $0.fileName == FirmwareCatalog.lightingFirmwareV14.fileName })
    }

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
        #if THEME_STORE && !NTM_LOCAL
        XCTAssertEqual(names.count, 14)
        #else
        XCTAssertEqual(names.count, 12)
        #endif
    }

    func testBuild135ImportsStayIdentifiableAfterRawUpgrade() throws {
        for (version, hash) in [
            ("2.5.17", "424e1af10496fe113c000ad532547d97b43a8e0518eef385fc471c2c4ff6cbb0"),
            ("2.6.2", "64001b832cec642ca7d472013cc46d6f604f054a578338b93f44d39d13ebfa1a")
        ] {
            let label = try XCTUnwrap(FirmwareCatalog.externalFirmwareLabel(sha256: hash, isTFT: true))
            XCTAssertTrue(label.contains(version) && label.contains("Build 135"))
            XCTAssertFalse(label.contains("RAW"))
            XCTAssertThrowsError(try FirmwareCatalog.externalFirmwareLabel(sha256: hash, isTFT: false))
        }
    }

    func testMarket8KnownHashesAndShopOnlyPackaging() throws {
        let cases: [(FirmwareAsset, String, Int, String)] = [
            (FirmwareCatalog.mmax2TftMarket8_257, "MMAX2_110P_TFT_v2.5.17_M3_95C_ref_card_toggle_RAW_Market8_QEMU.bin",
             4_084_224, "aa391bca03a6831585594d67d9e5ae29f5bc3f33780d4ed37277bbabaec86e50"),
            (FirmwareCatalog.mmax2TftMarket8_262, "MMAX2_110P_TFT_v2.6.2_card_toggle_RAW_Market8_QEMU.bin",
             4_048_160, "8b160bc7a4ef75cdf92fb4400e644e260b2a65fe68037cf05b97cbaa8141eaa9")
        ]
        for (asset, name, size, hash) in cases {
            XCTAssertEqual(asset.fileName, name)
            XCTAssertEqual(asset.sha256, hash)
            XCTAssertEqual(asset.size, size)
            XCTAssertTrue(asset.thirdParty)
            XCTAssertTrue(asset.label.contains("八槽主题上传"))
            XCTAssertTrue(asset.label.contains("投屏小窗"))
            XCTAssertEqual(try FirmwareCatalog.externalFirmwareLabel(sha256: hash, isTFT: true), asset.label)
            XCTAssertThrowsError(try FirmwareCatalog.externalFirmwareLabel(sha256: hash, isTFT: false))
            let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Market8")
            #if THEME_STORE && !NTM_LOCAL
            XCTAssertNotNil(url)
            XCTAssertEqual(sha256Hex(try FirmwareCatalog.load(asset)), hash)
            #else
            XCTAssertNil(url)
            XCTAssertNil(FirmwareCatalog.readBundled(name))
            XCTAssertThrowsError(try FirmwareCatalog.load(asset))
            #endif
        }
    }

    #if THEME_STORE && !NTM_LOCAL
    func testMarket8RenamedFilesAndResumeCannotBeConfusedWithCardOnlyVariants() throws {
        let cases: [(WriteKind, FirmwareAsset, FirmwareAsset)] = [
            (.mmax2TftMarket8_257, FirmwareCatalog.mmax2TftMarket8_257, FirmwareCatalog.mmax2TftCardToggle),
            (.mmax2TftMarket8_262, FirmwareCatalog.mmax2TftMarket8_262, FirmwareCatalog.mmax2TftCardToggle262)
        ]
        for (kind, asset, card) in cases {
            XCTAssertTrue(kind.isTFT)
            XCTAssertEqual(kind.bundledAsset(for: .mmax2)?.sha256, asset.sha256)
            for profile in FirmwareProfile.allCases where profile != .mmax2 {
                XCTAssertNil(kind.bundledAsset(for: profile))
            }
            let raw = try FirmwareCatalog.load(asset)
            let file = try FirmwareCatalog.loadExternal(data: raw, name: card.fileName, isTFT: true)
            XCTAssertEqual(file.knownLabel, asset.label)
            XCTAssertEqual(file.isMMAX2Reference, kind == .mmax2TftMarket8_257)
            XCTAssertEqual(file.isMMAX2Tft262, kind == .mmax2TftMarket8_262)
            XCTAssertFalse(file.isMMAX2TftStock)
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: raw, name: card.fileName, isTFT: false))
            let original = try FirmwareCatalog.loadExternal(data: FirmwareCatalog.load(card), name: asset.fileName, isTFT: true)
            XCTAssertEqual(original.knownLabel, card.label)
            let record = FirmwareResume(kind: kind, profile: .mmax2, transport: .wifi, sha256: asset.sha256)
            let restored = try JSONDecoder().decode(FirmwareResume.self, from: JSONEncoder().encode(record))
            XCTAssertTrue(restored.matches(customDIS: nil, customTFT: nil))
            let wrong = FirmwareResume(kind: kind, profile: .mmax2, transport: .wifi, sha256: card.sha256)
            XCTAssertFalse(wrong.matches(customDIS: nil, customTFT: nil))
            let manual = FirmwareResume(kind: .customTFT, profile: .mmax2, transport: .wifi, sha256: asset.sha256)
            XCTAssertTrue(manual.matches(customDIS: nil, customTFT: file))
            XCTAssertFalse(manual.matches(customDIS: nil, customTFT: original))
        }
    }
    #endif

    func testMMAX2StockTFT262RecognizedByContentsAndRestrictedToTFT() throws {
        let asset = try XCTUnwrap(FirmwareCatalog.tft(for: .mmax2))
        XCTAssertEqual(asset.fileName, "MMAX2_110P_TFT_v2.6.2_stock.bin")
        XCTAssertEqual(asset.sha256, "3074f01c5d607b38305743d21bbd27cdf8d16e4d82ef3803379cc81f0d1107fc")
        XCTAssertEqual(asset.size, 3_971_000)
        XCTAssertFalse(asset.thirdParty)
        XCTAssertEqual(asset.label, "MMAX2 110P · TFT v2.6.2 · 原厂")
        for profile in FirmwareProfile.allCases where profile != .mmax2 {
            XCTAssertNotEqual(FirmwareCatalog.tft(for: profile)?.sha256, asset.sha256)
        }

        let raw = try FirmwareCatalog.load(asset)
        let file = try FirmwareCatalog.loadExternal(data: raw, name: "renamed.bin", isTFT: true)
        XCTAssertTrue(file.isMMAX2TftStock)
        XCTAssertFalse(file.isMMAX2TftCardToggle262)
        XCTAssertTrue(file.containerChecked)
        XCTAssertFalse(file.isMMAX2Reference)
        XCTAssertEqual(file.knownLabel, asset.label)
        XCTAssertEqual(try WriteKind.customTFT.loadData(profile: .mmax2, customDIS: nil, customTFT: file), raw)
        XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: raw, name: "renamed.bin", isTFT: false))

        let resume = FirmwareResume(kind: .tftStock, profile: .mmax2, transport: .wifi, sha256: asset.sha256)
        XCTAssertTrue(resume.matches(customDIS: nil, customTFT: nil))
        for old in [FirmwareCatalog.mmax2TftReference, FirmwareCatalog.mmax2TftCardToggle] {
            let renamed = try FirmwareCatalog.loadExternal(data: FirmwareCatalog.load(old), name: "0262.bin", isTFT: true)
            XCTAssertTrue(renamed.isMMAX2Reference)
            XCTAssertFalse(renamed.isMMAX2TftCardToggle262)
            XCTAssertFalse(renamed.isMMAX2TftStock)
            XCTAssertEqual(renamed.knownLabel, old.label)
            let other = FirmwareResume(kind: .tftStock, profile: .mmax2, transport: .wifi, sha256: old.sha256)
            XCTAssertFalse(other.matches(customDIS: nil, customTFT: nil))
        }
    }

    func testMMAX2CardToggle262RecognizedByContentsAndResumesOnlyItsOwnBIN() throws {
        let kind = WriteKind.mmax2TftCardToggle262
        let asset = try XCTUnwrap(kind.bundledAsset(for: .mmax2))
        XCTAssertEqual(asset.fileName, "MMAX2_110P_TFT_v2.6.2_card_toggle.bin")
        XCTAssertEqual(asset.label, "MMAX2 110P · TFT v2.6.2 · 投屏小窗开关（默认开启）")
        XCTAssertEqual(asset.size, 3_968_336)
        XCTAssertEqual(asset.sha256, "7a0f2a6cf3da34f9747c24ed740c34a97bac3d64495b4a5f94b9548acf3ab3ea")
        XCTAssertTrue(kind.isTFT)
        for profile in FirmwareProfile.allCases where profile != .mmax2 {
            XCTAssertNil(kind.bundledAsset(for: profile), profile.rawValue)
        }

        let raw = try FirmwareCatalog.load(asset)
        let file = try FirmwareCatalog.loadExternal(data: raw, name: "0262.bin", isTFT: true)
        XCTAssertTrue(file.isMMAX2TftCardToggle262)
        XCTAssertFalse(file.isMMAX2TftStock)
        XCTAssertFalse(file.isMMAX2Reference)
        XCTAssertTrue(file.containerChecked)
        XCTAssertEqual(file.knownLabel, asset.label)
        XCTAssertEqual(try WriteKind.customTFT.loadData(profile: .mmax2, customDIS: nil, customTFT: file), raw)
        XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: raw, name: "0262.bin", isTFT: false))

        let record = FirmwareResume(kind: kind, profile: .mmax2, transport: .wifi, sha256: asset.sha256)
        let restored = try JSONDecoder().decode(FirmwareResume.self, from: JSONEncoder().encode(record))
        XCTAssertTrue(restored.matches(customDIS: nil, customTFT: nil))
        let custom = FirmwareResume(kind: .customTFT, profile: .mmax2, transport: .wifi, sha256: asset.sha256)
        XCTAssertTrue(custom.matches(customDIS: nil, customTFT: file))
        for other in [FirmwareCatalog.mmax2TftStock, FirmwareCatalog.mmax2TftCardToggle] {
            let wrong = FirmwareResume(kind: kind, profile: .mmax2, transport: .wifi, sha256: other.sha256)
            XCTAssertFalse(wrong.matches(customDIS: nil, customTFT: nil))
            let renamed = try FirmwareCatalog.loadExternal(data: FirmwareCatalog.load(other), name: file.name, isTFT: true)
            XCTAssertFalse(custom.matches(customDIS: nil, customTFT: renamed))
        }
    }

    func testMzMixThemesMatchUpstreamAndResumeOnlyTheSameBIN() throws {
        let themes: [(WriteKind, FirmwareAsset, String)] = [
            (.tftEva01, FirmwareCatalog.mzMixTftEva01, "f533358101a5267ece968f1ad98ca692d1dcfdbcbb4fed964178d04970eaba73"),
            (.tftEva02, FirmwareCatalog.mzMixTftEva02, "40262ea012c9e420b7fd2ade86d8d2bcfa96ec28655f7a883ab11e6152a513d1"),
            (.tftChiren, FirmwareCatalog.mzMixTftChiren, "f261703b9b1049f93e38f4b1e896b4f7c94a819958dea03bf25c6ad277ddddc6")
        ]
        for (kind, asset, hash) in themes {
            XCTAssertTrue(kind.isTFT)
            XCTAssertTrue(asset.thirdParty)
            XCTAssertEqual(asset.sha256, hash)
            XCTAssertEqual(kind.bundledAsset(for: .mzmix2024)?.fileName, asset.fileName)
            XCTAssertEqual(try FirmwareCatalog.externalFirmwareLabel(sha256: hash, isTFT: true), asset.label)
            for profile in FirmwareProfile.allCases where profile != .mzmix2024 {
                XCTAssertNil(kind.bundledAsset(for: profile), profile.rawValue)
            }
            let record = FirmwareResume(kind: kind, profile: .mzmix2024, transport: .wifi, sha256: hash)
            let restored = try JSONDecoder().decode(FirmwareResume.self, from: JSONEncoder().encode(record))
            XCTAssertTrue(restored.matches(customDIS: nil, customTFT: nil))
            let other = FirmwareResume(kind: kind, profile: .mzmix2024, transport: .wifi,
                                       sha256: FirmwareCatalog.mzMixPowerPanel.sha256)
            XCTAssertFalse(other.matches(customDIS: nil, customTFT: nil))
        }
    }

    func testV341PresetImportsRemainTFTOnly() throws {
        for asset in FirmwareCatalog.mzMixThemes {
            let data = try FirmwareCatalog.load(asset)
            let imported = try FirmwareCatalog.loadExternal(data: data, name: "renamed.bin", isTFT: true)
            XCTAssertTrue(imported.isMzMixTheme)
            XCTAssertEqual(imported.knownLabel, asset.label)
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: data, name: "renamed.bin", isTFT: false))
        }
    }

    func testRejectsRawOverlayAndTruncatedThemeInEitherImporter() {
        for isTFT in [true, false] {
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: Data("U02O0".utf8), name: "renamed.bin", isTFT: isTFT))
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: Data([1, 2, 3]), name: "TFT_MZMIX24_v341_custom_menu8_x.bin", isTFT: isTFT))
        }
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
