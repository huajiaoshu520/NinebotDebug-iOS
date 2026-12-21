import XCTest
@testable import NinebotDebug

final class F2ZLightingTests: XCTestCase {
    private func imported(_ data: Data, name: String = "renamed.bin", tft: Bool = false) throws -> CustomFirmware {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return try FirmwareCatalog.loadExternal(url: url, isTFT: tft)
    }

    func testAndroidReferencePackagesMatchAndReimport() throws {
        let base = try XCTUnwrap(FirmwareCatalog.readBundled(F2ZLightingGenerator.baseName))
        XCTAssertEqual(base.count, 430156)
        XCTAssertEqual(sha256Hex(base), "eee3fe2abb4b8f6d9bfd48ee614c2651f0749c97040eb074fe95f327917fedaa")
        let custom = F2ZLightingConfig(parkingMode: 0, parkingShift: 1, parkingColor: 0x123456,
                                       runningMode: 2, runningShift: 5, runningColor: 0xABCDEF, displayEnabled: false)
        var disabled = custom
        disabled.runningEnabled = false
        // 来自 Android #220 原版生成器的默认值及两个自测配置。
        for (input, hash) in [
            (F2ZLightingConfig(), "7dd254148e523a4a1795a79ba817fe2a7533627b0e0bbdc8fe37dc55e078198f"),
            (custom, "3b5e7b305ab7e8ea1146bc939b21cdc37b51d5bc49ef2e110d8c92ed985554f2"),
            (disabled, "d4c6ed61129bbbaa40b1b07e5d7663fedfeb1cc363f73dd236a5ddae7b47bee8")
        ] {
            let generated = try F2ZLightingGenerator.generate(input)
            XCTAssertEqual(generated.size, 430160)
            XCTAssertEqual(sha256Hex(generated.data), hash)
            XCTAssertEqual(generated.sha256, hash)
            XCTAssertEqual(generated.name, input.fileName)
            let restored = try imported(generated.data)
            XCTAssertEqual(restored.data, generated.data)
            XCTAssertTrue(restored.containerChecked && restored.isF2ZLighting)
            XCTAssertEqual(restored.f2zLighting?.summary, input.summary)
            XCTAssertEqual(restored.f2zLighting?.displayEnabled, input.displayEnabled)
            XCTAssertEqual(try WriteKind.customDIS.loadData(profile: .f2z110max, customDIS: restored, customTFT: nil),
                           generated.data)
            XCTAssertThrowsError(try imported(generated.data, tft: true))
        }
        XCTAssertEqual(FirmwareCatalog.readBundled(F2ZLightingGenerator.baseName), base)
    }

    func testBaseAndInvalidInputsAreRejected() throws {
        var base = try XCTUnwrap(FirmwareCatalog.readBundled(F2ZLightingGenerator.baseName))
        let config = F2ZLightingConfig()
        XCTAssertThrowsError(try imported(base))
        XCTAssertThrowsError(try imported(base, tft: true))
        XCTAssertThrowsError(try imported(Data([1, 2, 3]), name: config.fileName))
        XCTAssertThrowsError(try imported(NinebotTEA().encrypt(Data(repeating: 1, count: 100)), name: config.fileName))
        for bad in [F2ZLightingConfig(parkingMode: 1), F2ZLightingConfig(runningMode: 3),
                    F2ZLightingConfig(parkingShift: 0), F2ZLightingConfig(runningShift: 6),
                    F2ZLightingConfig(parkingColor: -1), F2ZLightingConfig(runningColor: 0x1000000)] {
            XCTAssertThrowsError(try F2ZLightingGenerator.configuredImage(base: base, config: bad))
        }
        base[0x200] ^= 1
        XCTAssertThrowsError(try F2ZLightingGenerator.configuredImage(base: base, config: config))
        XCTAssertThrowsError(try F2ZLightingGenerator.configuredImage(base: Data(), config: config))
    }

    func testLayoutAndEditedImageAreCheckedSeparatelyFromContainer() throws {
        let base = try XCTUnwrap(FirmwareCatalog.readBundled(F2ZLightingGenerator.baseName))
        var plain = try F2ZLightingGenerator.configuredImage(base: base, config: F2ZLightingConfig(runningEnabled: false))
        for range in [0..<16, 20..<0x67BE4, 0x67C34..<base.count] {
            XCTAssertEqual(plain[range], base[range])
        }
        for offset in [0x67C18, 0x67C1C, 0x67C20] { XCTAssertEqual(plain.u32le(offset), 0) }
        plain[0x200] ^= 1
        XCTAssertThrowsError(try imported(NinebotTEA().encrypt(plain)))
    }

    @MainActor
    private func vehicle(_ serial: String, authenticated: Bool = true) -> AppModel {
        let saved = UserDefaults.standard.string(forKey: "ninebot.profile")
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: "ninebot.profile") }
        let model = AppModel()
        let id = UUID(), generation = UUID()
        model.client.onRestoredConnection?(id, serial)
        model.client.onIdentity?(id, VehicleIdentity(savedKey: false, authParameter: [],
                                                     serialBytes: Data(serial.utf8), serial: serial), generation)
        if authenticated { model.client.onAuthenticated?(generation) }
        model.selfTestOK = true
        return model
    }

    @MainActor
    func testNoAutomaticWritingAndNoCrossVehicleOrProfileReuse() async throws {
        let package = try F2ZLightingGenerator.generate(F2ZLightingConfig())
        let offline = AppModel()
        offline.profile = .f2z110max
        XCTAssertTrue(offline.acceptF2ZLighting(package))
        XCTAssertFalse(offline.writingFirmware)
        XCTAssertNil(offline.confirm)
        XCTAssertNotNil(offline.writeRestriction(.customDIS))

        let wrong = vehicle("1RDA0000000000")
        wrong.profile = .f2z110max
        XCTAssertFalse(wrong.canPrepareF2ZLighting)
        XCTAssertFalse(wrong.acceptF2ZLighting(package))
        wrong.customDIS = try imported(package.data)
        XCTAssertNotNil(wrong.writeRestriction(.customDIS))
        wrong.requestWrite(.customDIS)
        XCTAssertNil(wrong.confirm)

        let model = vehicle("0KDK0000000000")
        XCTAssertTrue(model.canPrepareF2ZLighting)
        XCTAssertTrue(model.acceptF2ZLighting(package))
        XCTAssertNil(model.confirm)
        XCTAssertNil(model.writeRestriction(.customDIS))
        model.customTFT = package
        XCTAssertNotNil(model.writeRestriction(.customTFT))
        model.profile = .f2z110
        XCTAssertNotNil(model.writeRestriction(.customDIS))
        XCTAssertFalse(model.acceptF2ZLighting(package))
        model.profile = .f2z110max
        model.busy = true
        XCTAssertFalse(model.canPrepareF2ZLighting)
        XCTAssertFalse(model.acceptF2ZLighting(package))
        model.busy = false
        model.authenticated = false
        XCTAssertNotNil(model.writeRestriction(.customDIS))
        XCTAssertFalse(model.writingFirmware)
    }

    @MainActor
    func testBothConfirmationsBindTheSameVehicleAndFile() async throws {
        let model = vehicle("0KDK0000000000")
        let package = try F2ZLightingGenerator.generate(F2ZLightingConfig())
        XCTAssertTrue(model.acceptF2ZLighting(package))
        model.requestWrite(.customDIS)
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains("0KDK"))
        XCTAssertTrue(first.message.contains("25 km/h"))
        first.onConfirm()
        try await Task.sleep(nanoseconds: 550_000_000)
        let second = try XCTUnwrap(model.confirm)
        XCTAssertEqual(second.title, "二次确认")
        XCTAssertTrue(second.message.contains("DIS 2401 半彩屏"))
        model.customDIS = nil
        second.onConfirm()
        XCTAssertFalse(model.writingFirmware)
        XCTAssertFalse(model.busy)
    }
}
