import CoreGraphics
import XCTest
@testable import NinebotDebug

func makeWorkshopWallpaper() throws -> CGImage {
    let context = try XCTUnwrap(CGContext(data: nil, width: 240, height: 118, bitsPerComponent: 8,
                                          bytesPerRow: 240 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 240, height: 118))
    return try XCTUnwrap(context.makeImage())
}

final class WorkshopTests: XCTestCase {
    // 保留上游 7a07234 的无图参考值，验证差异仅限于源模板头部的采样 CRC。
    // 上游生成器把末尾填充也计入。按模板声明的长度校验时，无图结果需与原包完全一致。
    func testMenu8GoldenOutputs() throws {
        let golden: [WorkshopTheme: String] = [
            .asuka: "5ab06fab89b749e607441037ba322c1ba67b55325ba704a1ec715088e129b0f9",
            .eva01: "0fb6ef92cb00112d824887c649cd3bb23e2464b8130692624b64ce7cc6bfb1ab",
            .chiren: "77d416919ca3e5a11cc528dd83b6f9351057f0c71dd7955d0c6bee931ba200d3",
            .green: "179d4d36aad07f4fe05c9ef1d5fe5bf05a68ed835521c87cbeab0087dae32dc0"
        ]
        let engine = try WorkshopEngine.bundled()
        let upstreamCRC: [WorkshopTheme: UInt32] = [
            .asuka: 0x4c28a321, .eva01: 0xc1ace9fb, .chiren: 0x6048220a, .green: 0x5f1e7740
        ]
        for (theme, asset) in zip(WorkshopTheme.menu8Themes, FirmwareCatalog.workshopTemplates) {
            let result = try engine.generate(WorkshopOptions(theme: theme, custom: true), sources: .bundled())
            XCTAssertEqual(result.data.count, 1_813_736)
            XCTAssertEqual(result.data, try FirmwareCatalog.load(asset))
            var plain = try NinebotTEA().decrypt(result.data)
            var crc = try XCTUnwrap(upstreamCRC[theme]).littleEndian
            withUnsafeBytes(of: &crc) { plain.replaceSubrange(16..<20, with: $0) }
            XCTAssertEqual(sha256Hex(plain), golden[theme])
        }
    }

    func testMenu8WallpaperBoundariesAndRenamedReimport() throws {
        let engine = try WorkshopEngine.bundled()
        let image = try makeWorkshopWallpaper()
        let offset = 0x16B940
        let assets = FirmwareCatalog.workshopTemplates
        XCTAssertEqual(assets.count, WorkshopTheme.menu8Themes.count)
        for (theme, asset) in zip(WorkshopTheme.menu8Themes, assets) {
            let options = WorkshopOptions(theme: theme, wallpaper: image, wallScale: 1.1, offX: -5, offY: 2,
                                          crosshair: true, tint: true, custom: true)
            let result = try engine.generate(options, sources: .bundled())
            let source = try NinebotTEA().decrypt(FirmwareCatalog.load(asset))
            let plain = try NinebotTEA().decrypt(result.data)
            let capacity = Int(source.u32le(offset + 28))
            let length = Int(plain.u32le(offset + 28))
            XCTAssertLessThanOrEqual(length, capacity)
            XCTAssertEqual(plain[1024..<(offset + 28)], source[1024..<(offset + 28)])
            XCTAssertEqual(plain[(offset + 48 + capacity)...], source[(offset + 48 + capacity)...])
            let compressed = plain.slice(offset + 48, offset + 48 + length)
            let decoded = engine.lzoDecodeCount(compressed.byteArray)
            XCTAssertEqual(decoded.data.count, 240 * 118 * 2)
            XCTAssertEqual(decoded.m1, 0)
            XCTAssertEqual(decoded.flr, 0)
            XCTAssertEqual(FirmwareCatalog.workshopAdler32(decoded.data), plain.u32le(offset + 40))
            let file = try FirmwareCatalog.loadExternal(data: result.data, name: "other.bin", isTFT: true)
            XCTAssertTrue(file.isWorkshopTFT && file.isMzMixTheme && file.containerChecked)
            XCTAssertEqual(file.data, result.data)
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: result.data, name: "other.bin", isTFT: false))
        }
    }

    func testRefuseCorruptWallpaperEvenInValidContainer() throws {
        let engine = try WorkshopEngine.bundled()
        let options = WorkshopOptions(theme: .eva01, wallpaper: try makeWorkshopWallpaper(), custom: true)
        let result = try engine.generate(options, sources: .bundled())
        var plain = try NinebotTEA().decrypt(result.data)
        plain[0x16B940 + 48] ^= 1
        let repacked = NinebotTEA().encrypt(plain)
        XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: repacked, name: "other.bin", isTFT: true))
        XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: result.data.dropLast(), name: result.name, isTFT: true))
        XCTAssertThrowsError(try FirmwareCatalog.validateWorkshopWallpaper(Data()))
    }

    func testMenu8RejectsAlteredCRCOrPadding() throws {
        let asset = FirmwareCatalog.mzMixTftCustomEva01
        let plain = try NinebotTEA().decrypt(FirmwareCatalog.load(asset))
        XCTAssertEqual(try FirmwareCatalog.workshopSampledCRC(plain), 0xc29e2018)
        for position in [16, 1024, plain.count - 1] {
            var changed = plain
            changed[position] ^= 1
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(
                data: NinebotTEA().encrypt(changed), name: "other.bin", isTFT: true))
        }
    }

    func testUnchangedMenu8ReimportRequiresTFTAndRejectsRawSource() throws {
        for asset in [FirmwareCatalog.mzMixTftCustomGreen, FirmwareCatalog.mzMixTftCustomEva01] {
            let bin = try FirmwareCatalog.load(asset)
            for profile in FirmwareProfile.allCases {
                XCTAssertFalse(FirmwareCatalog.assets(for: profile).contains { $0.sha256 == asset.sha256 })
            }
            let raw = try NinebotTEA().decrypt(bin)
            for tft in [true, false] {
                XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: raw, name: "other.fw", isTFT: tft))
            }
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: bin, name: "renamed.bin", isTFT: false))
            let file = try FirmwareCatalog.loadExternal(data: bin, name: "renamed.bin", isTFT: true)
            XCTAssertTrue(file.isWorkshopTFT && file.isMzMixTheme && file.containerChecked)
        }
    }

    func testPanelColorsUseRGB565Truncation() {
        var options = WorkshopOptions(theme: .eva01)
        XCTAssertEqual(options.panelRGB565(0x79F4), 0x79F4)
        options.opacity = 0
        XCTAssertEqual(options.panelBrightness, 55)
        XCTAssertEqual(options.panelRGB565(0xFFFF), (17 << 11) | (34 << 5) | 17)
        XCTAssertEqual(options.panelRGB565(0x0801), 0)
        options.opacity = 50
        XCTAssertEqual(options.panelBrightness, 77)
        XCTAssertEqual(options.panelRGB565(0x79F4), (11 << 11) | (11 << 5) | 15)
    }

    func testWorkshopModeConstraints() {
        XCTAssertEqual(WorkshopTheme.allCases.count, 6)
        for theme in WorkshopTheme.menu8Themes {
            let opt = WorkshopOptions(theme: theme, menu: false, custom: true, nos: .power, meter: .stock).normalized
            XCTAssertTrue(opt.isCustomMode && opt.isTemplate && opt.menu)
            XCTAssertEqual(opt.meter, .drain)
            XCTAssertEqual(opt.nos, .nos50)
            XCTAssertFalse(opt.supportsOpacity || opt.supportsVoltage)
        }
        var asuka = WorkshopOptions(theme: .asuka, menu: false)
        XCTAssertEqual(asuka.availableMeters.count, 3)
        XCTAssertEqual(asuka.availableNos.count, 2)
        asuka.meter = .surge
        XCTAssertFalse(asuka.supportsVoltage)
        XCTAssertEqual(asuka.normalized.nos, .power)
        for theme in [WorkshopTheme.glass, .eva01] {
            let opt = WorkshopOptions(theme: theme, meter: .stock).normalized
            XCTAssertTrue(opt.supportsOpacity && opt.supportsVoltage && opt.menu)
            XCTAssertEqual(opt.availableNos, [.power])
            XCTAssertEqual(opt.availableMeters, [.drain])
        }
        let silver = WorkshopOptions(theme: .silver, custom: true, meter: .stock).normalized
        XCTAssertFalse(silver.menu || silver.custom || silver.supportsOpacity)
        XCTAssertEqual(silver.availableMeters, [.drain])
        XCTAssertEqual(silver.availableNos.count, 2)
    }

    func testOverlayDefaultsUseTFTAndFitBeforeLayout() throws {
        let engine = try WorkshopEngine.bundled()
        let sources = WorkshopSources.bundled()
        let stock = try sources.stockPlain()
        XCTAssertEqual(stock.count, 1_791_276)
        XCTAssertEqual(sha256Hex(Data(stock)), "eb809308aa043a356abac550c10ca100f64c8b3a29fe4d31fd1ba040aa735abf")
        for theme in [WorkshopTheme.asuka, .glass, .eva01, .silver] {
            let opt = WorkshopOptions(theme: theme, menu: false, nos: .power)
            let result = try engine.generate(opt, sources: sources)
            let plain = try NinebotTEA().decrypt(result.data)
            XCTAssertEqual(plain.count, opt.normalized.menu ? 1_804_588 : 1_791_276)
            XCTAssertLessThanOrEqual(0x16B940 + 48 + Int(plain.u32le(0x16B940 + 28)), 1_511_424)
            XCTAssertEqual(try FirmwareCatalog.validateWorkshopWallpaper(plain).count, 236 * 114 * 2)
            let file = try FirmwareCatalog.loadExternal(data: result.data, name: "renamed.bin", isTFT: true)
            XCTAssertTrue(file.isWorkshopTFT && file.isMzMixTheme && file.containerChecked)
            XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: result.data, name: "renamed.bin", isTFT: false))
        }
    }

    func testNonTemplateTriggersAndVoltage() throws {
        let engine = try WorkshopEngine.bundled()
        let sources = WorkshopSources.bundled()
        var seen = Set<String>()
        for (nos, voltage) in [(WorkshopNos.power, -0.2), (.nos50, -0.2), (.nos50, 0), (.nos50, 0.67)] {
            let opt = WorkshopOptions(theme: .asuka, menu: false, nos: nos, voltCorr: voltage)
            let result = try engine.generate(opt, sources: sources)
            let raw = try NinebotTEA().decrypt(result.data)
            XCTAssertTrue(seen.insert(sha256Hex(result.data)).inserted)
            let position = 1_517_364
            XCTAssertEqual(raw[position], UInt8(abs(voltage * 100).rounded()))
            XCTAssertEqual(raw[position + 1], 0x21)
            XCTAssertEqual(raw.u16le(position + 2), voltage < 0 ? 0x4249 : 0xbf00)
            XCTAssertNoThrow(try FirmwareCatalog.validateWorkshopImage(raw))
        }
    }

    func testWallpaperDecoderRequiresExactLengthAndTerminator() throws {
        let engine = try WorkshopEngine.bundled()
        let raw = (0..<24_000).map { UInt8(($0 * 7) % 23) }
        let packed = engine.lzoEncode(raw)
        XCTAssertEqual(WorkshopLZO.decode(packed, limit: raw.count)?.data, raw)
        XCTAssertNil(WorkshopLZO.decode(packed, limit: raw.count - 1))
        XCTAssertNil(WorkshopLZO.decode(Array(packed.dropLast()), limit: raw.count))
        XCTAssertNil(WorkshopLZO.decode(packed + [17, 0, 0], limit: raw.count))
        XCTAssertNil(WorkshopLZO.decode([64, 0, 17, 0, 0], limit: 10))
    }

    func testEngineRejectsMismatchedResourcesAndBoard() throws {
        XCTAssertThrowsError(try WorkshopEngine(patchesJSON: Data(), overlay: []))
        let engine = try WorkshopEngine.bundled()
        let input = WorkshopSources.bundled()
        let invalid = WorkshopSources(stockPlain: { Array(repeating: 0, count: 385_020) },
                                      asukaMenuPlain: input.asukaMenuPlain, chirenPlain: input.chirenPlain,
                                      customEva01Plain: input.customEva01Plain, customGreenPlain: input.customGreenPlain)
        XCTAssertThrowsError(try engine.generate(WorkshopOptions(theme: .silver), sources: invalid))
        for name in ["ws-patches.json", "mzmix24_unit02_overlay_raw.bin"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "Workshop"))
            let bytes = try Data(contentsOf: url)
            for tft in [true, false] {
                XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: bytes, name: "renamed.bin", isTFT: tft))
            }
        }
    }
}
