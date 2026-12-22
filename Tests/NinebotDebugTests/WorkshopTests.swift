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
        for (theme, asset) in zip(WorkshopTheme.allCases, FirmwareCatalog.workshopTemplates) {
            let result = try engine.generate(WorkshopOptions(theme: theme), sources: .bundled())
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
        XCTAssertEqual(assets.count, WorkshopTheme.allCases.count)
        for (theme, asset) in zip(WorkshopTheme.allCases, assets) {
            let options = WorkshopOptions(theme: theme, wallpaper: image, wallScale: 1.1, offX: -5, offY: 2,
                                          crosshair: true, tint: true)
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
        let options = WorkshopOptions(theme: .eva01, wallpaper: try makeWorkshopWallpaper())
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

    func testNewTemplatesAreGenerationOnly() throws {
        for asset in [FirmwareCatalog.mzMixTftCustomGreen, FirmwareCatalog.mzMixTftCustomEva01] {
            let bin = try FirmwareCatalog.load(asset)
            for profile in FirmwareProfile.allCases {
                XCTAssertFalse(FirmwareCatalog.assets(for: profile).contains { $0.sha256 == asset.sha256 })
            }
            let raw = try NinebotTEA().decrypt(bin)
            for tft in [true, false] {
                XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: raw, name: "other.fw", isTFT: tft))
                XCTAssertThrowsError(try FirmwareCatalog.loadExternal(data: bin, name: "renamed.bin", isTFT: tft))
            }
        }
    }
}
