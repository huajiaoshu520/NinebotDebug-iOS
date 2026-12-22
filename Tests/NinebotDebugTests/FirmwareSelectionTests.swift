import Combine
import XCTest
@testable import NinebotDebug

final class FirmwareSelectionTests: XCTestCase {
    @MainActor
    func testManualHotspotRetryShowsTargetTwiceAndDoesNotCarryOver() async throws {
        let model = vehicle("1RDA")
        let info = TftWiFiInfo(ssid: "DIRECT-test", passphrase: "test-only-password", host: "192.168.1.1")
        let manual = ManualTftHotspot(info: info, verification: .userConfirmedSSID)
        model.requestWrite(.mmax2TftReference, transport: .wifi, manualHotspot: manual)
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains(info.ssid))
        XCTAssertFalse(first.message.contains(info.passphrase))
        let second = expectation(description: "手动核对后仍需二次确认")
        let subscription = model.$confirm.compactMap { $0 }.filter { $0.title == "二次确认" }
            .sink { _ in second.fulfill() }
        first.onConfirm()
        await fulfillment(of: [second], timeout: 3)
        subscription.cancel()
        let last = try XCTUnwrap(model.confirm)
        XCTAssertTrue(last.message.contains(info.ssid))
        XCTAssertFalse(last.message.contains(info.passphrase))
        XCTAssertTrue(last.confirmLabel.contains("Wi-Fi"))
        XCTAssertFalse(model.busy)

        model.confirm = nil
        model.requestWrite(.mmax2TftReference, transport: .wifi)
        let next = try XCTUnwrap(model.confirm)
        XCTAssertFalse(next.message.contains(info.ssid))
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testImportedMMAX2ReferencesKeepVehicleAndBoardChecks() async {
        let eligible = vehicle("1RDA")
        let other = vehicle("0WDA")
        for asset in [FirmwareCatalog.mmax2TftReference, FirmwareCatalog.mmax2TftCardToggle] {
            let file = CustomFirmware(name: "renamed.bin", data: Data(), sha256: asset.sha256,
                                      knownLabel: nil, containerChecked: true)
            eligible.customTFT = file
            eligible.customDIS = file
            other.customTFT = file
            XCTAssertNil(eligible.writeRestriction(.customTFT))
            XCTAssertNotNil(eligible.writeRestriction(.customDIS))
            XCTAssertNotNil(other.writeRestriction(.customTFT))
            let message = WriteKind.customTFT.describe(profile: .mmax2, customDIS: nil, customTFT: file).message
            XCTAssertTrue(message.contains("M3 95C"))
            XCTAssertTrue(message.contains("实车兼容性待验证"))
        }
        eligible.authenticated = false
        XCTAssertNotNil(eligible.writeRestriction(.customTFT))
    }

    @MainActor
    func testWorkshopHandoffRequiresCorrectVehicleWithoutStartingWrite() async throws {
        let engine = try WorkshopEngine.bundled()
        var options = WorkshopOptions()
        options.theme = .green
        options.wallpaper = try makeWorkshopWallpaper()
        let output = try engine.generate(options, sources: WorkshopSources.bundled())

        let model = vehicle("0WDA")
        let other = vehicle("1RDA")
        other.selectFirmwareProfile(.mzmix2024)
        for blocked in [other, vehicle("0WDA", authenticated: false)] {
            XCTAssertFalse(blocked.canAcceptWorkshopTFT)
            XCTAssertFalse(blocked.acceptWorkshopTFT(output))
            XCTAssertNil(blocked.customTFT)
        }
        model.selectFirmwareProfile(.untested)
        XCTAssertFalse(model.acceptWorkshopTFT(output))
        model.selectFirmwareProfile(.mzmix2024)
        model.busy = true
        XCTAssertFalse(model.acceptWorkshopTFT(output))
        model.busy = false
        XCTAssertTrue(model.acceptWorkshopTFT(output))
        let file = try XCTUnwrap(model.customTFT)
        XCTAssertTrue(file.containerChecked && file.isWorkshopTFT && file.isMzMixTheme)
        XCTAssertEqual(file.data, output.data)
        XCTAssertEqual(file.sha256, sha256Hex(output.data))
        XCTAssertNil(model.confirm)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.writeRestriction(.customTFT))
        other.customTFT = file
        XCTAssertNotNil(other.writeRestriction(.customTFT))
        model.customDIS = file
        XCTAssertNotNil(model.writeRestriction(.customDIS))

        let damaged = WorkshopResult(data: Data(output.data.dropLast()), name: output.name, info: "")
        XCTAssertFalse(model.acceptWorkshopTFT(damaged))
        XCTAssertEqual(model.customTFT?.sha256, file.sha256)
        model.requestWrite(.customTFT)
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains("v341"))
        XCTAssertTrue(first.message.contains("未经过实车验证"))
        XCTAssertFalse(model.canAcceptWorkshopTFT)
        model.selectFirmwareProfile(.untested)
        XCTAssertNotNil(model.writeRestriction(.customTFT))
        first.onConfirm()
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testWorkshopRequestUsesExistingWiFiConfirmations() async throws {
        let result = try WorkshopEngine.bundled().generate(WorkshopOptions(theme: .glass), sources: .bundled())
        let model = vehicle("0WDA")
        let blocked = vehicle("1RDA")
        XCTAssertFalse(blocked.requestWorkshopWrite(result))
        XCTAssertNil(blocked.confirm)
        XCTAssertNil(blocked.customTFT)
        XCTAssertTrue(model.requestWorkshopWrite(result))
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains("Wi-Fi"))
        XCTAssertTrue(first.message.contains("v341"))
        XCTAssertEqual(model.customTFT?.data, result.data)
        XCTAssertFalse(model.busy)
        let second = expectation(description: "工坊沿用首页两次确认")
        let token = model.$confirm.compactMap { $0 }.filter { $0.title == "二次确认" }.sink { _ in second.fulfill() }
        first.onConfirm()
        await fulfillment(of: [second], timeout: 3)
        token.cancel()
        let last = try XCTUnwrap(model.confirm)
        XCTAssertTrue(last.confirmLabel.contains("Wi-Fi"))
        XCTAssertFalse(model.busy)
        model.selectFirmwareProfile(.untested)
        last.onConfirm()
        XCTAssertEqual(model.alert?.title, "车辆或固件方案已改变")
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testMzMixThemesRequireAuthenticated0WDAForBundledAndRenamedFiles() async throws {
        let eligible = vehicle("0WDA")
        let other = vehicle("1RDA")
        other.selectFirmwareProfile(.mzmix2024)
        let unauthenticated = vehicle("0WDA", authenticated: false)
        let alternate = vehicle("0WDA")
        alternate.selectFirmwareProfile(.untested)
        for kind: WriteKind in [.tftEva01, .tftEva02, .tftChiren] {
            let asset = try XCTUnwrap(kind.bundledAsset(for: .mzmix2024))
            let data = try FirmwareCatalog.load(asset)
            let file = CustomFirmware(name: "renamed.bin", data: data, sha256: sha256Hex(data),
                                      knownLabel: nil, containerChecked: true)
            XCTAssertTrue(file.isMzMixTheme)
            eligible.customTFT = file
            eligible.customDIS = file
            XCTAssertNil(eligible.writeRestriction(kind))
            XCTAssertNil(eligible.writeRestriction(.customTFT))
            XCTAssertNotNil(eligible.writeRestriction(.customDIS))
            for blocked in [other, unauthenticated, alternate] {
                blocked.customTFT = file
                XCTAssertNotNil(blocked.writeRestriction(kind))
                XCTAssertNotNil(blocked.writeRestriction(.customTFT))
            }
        }
    }

    @MainActor
    func testMzMixThemeRequiresSecondConfirmationAndRechecksSelection() async throws {
        let model = vehicle("0WDA")
        model.requestWrite(.tftChiren, transport: .wifi)
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains(FirmwareCatalog.mzMixTftChiren.fileName))
        XCTAssertTrue(first.message.contains("第三方"))
        XCTAssertTrue(first.message.contains("v341"))
        let second = expectation(description: "主题二次确认")
        let subscription = model.$confirm.compactMap { $0 }.filter { $0.title == "二次确认" }
            .sink { _ in second.fulfill() }
        first.onConfirm()
        await fulfillment(of: [second], timeout: 3)
        subscription.cancel()
        let last = try XCTUnwrap(model.confirm)
        XCTAssertTrue(last.confirmLabel.contains("Wi-Fi"))
        model.selectFirmwareProfile(.untested)
        last.onConfirm()
        XCTAssertEqual(model.alert?.title, "车辆或固件方案已改变")
        XCTAssertFalse(model.busy)
    }

    func testFirmwareSourceLabelsMatchUserFacingSelection() throws {
        let stock = try XCTUnwrap(FirmwareCatalog.stock(for: .f90m))
        XCTAssertFalse(stock.thirdParty)
        XCTAssertTrue(stock.label.contains("原厂（用户提供）"))
        let profiles: [FirmwareProfile] = [.mz3_30, .mmax2, .mzmix25, .fz3_110, .cz90, .nzmix, .f90m, .mzmax2025, .vzmix, .mz1_30]
        for profile in profiles {
            let asset = try XCTUnwrap(FirmwareCatalog.speed(for: profile), profile.rawValue)
            XCTAssertTrue(asset.thirdParty, profile.rawValue)
            XCTAssertTrue(asset.label.contains("第三方用户上传"), profile.rawValue)
            let prompt = WriteKind.disSpeed.describe(profile: profile, customDIS: nil, customTFT: nil)
            XCTAssertEqual(prompt.title, asset.label)
            XCTAssertTrue(prompt.message.contains("第三方用户上传"), profile.rawValue)
        }
        XCTAssertTrue(FirmwareCatalog.nzmixDisplay.label.contains("Zeus"))
        XCTAssertTrue(FirmwareCatalog.mzmax2025Candidate.label.contains("未实车验证"))
    }

    // 模拟身份回调，不扫描、不连接蓝牙设备。
    @MainActor
    private func vehicle(_ code: String, authenticated: Bool = true) -> AppModel {
        let saved = UserDefaults.standard.string(forKey: "ninebot.profile")
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: "ninebot.profile") }
        let model = AppModel()
        let id = UUID()
        let serial = code + "0000000000"
        model.client.onRestoredConnection?(id, serial)
        let generation = UUID()
        model.client.onIdentity?(id, VehicleIdentity(savedKey: false, authParameter: [],
                                                     serialBytes: Data(serial.utf8), serial: serial), generation)
        if authenticated { model.client.onAuthenticated?(generation) }
        model.selfTestOK = true
        return model
    }

    @MainActor
    func testBrowsingAndAuthenticationAreIndependent() async {
        let model = vehicle("ZZZZ", authenticated: false)
        model.selectFirmwareProfile(.f90m)
        XCTAssertEqual(model.profile, .f90m)
        model.requestWrite(.disStock)
        XCTAssertNil(model.confirm)
        model.authenticated = true
        model.selfTestOK = false
        XCTAssertNotNil(model.writeRestriction(.disStock))
        model.selfTestOK = true
        for profile in FirmwareProfile.allCases {
            model.selectFirmwareProfile(profile)
            XCTAssertEqual(model.profile, profile)
            XCTAssertNil(model.writeRestriction(.disStock), profile.rawValue)
            XCTAssertEqual(model.writeRestriction(.disSpeed) == nil, FirmwareCatalog.speed(for: profile) != nil)
            XCTAssertEqual(model.writeRestriction(.tftStock) == nil, profile.hasTFT)
        }
    }

    @MainActor
    func testSharedDisProfileIsSelectedFromVehicleIdentityAndCanBeOverridden() async {
        let saved = UserDefaults.standard.string(forKey: "ninebot.profile")
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: "ninebot.profile") }
        for code in ["N9DF", "N9DP"] {
            UserDefaults.standard.set(FirmwareProfile.mmax2.rawValue, forKey: "ninebot.profile")
            let model = vehicle(code, authenticated: false)
            XCTAssertEqual(model.profile, .f90m)
            XCTAssertNil(model.firmwareProfileWarning)
            XCTAssertNotNil(model.writeRestriction(.disStock))
            model.selectFirmwareProfile(.mmax2)
            XCTAssertEqual(model.profile, .mmax2)
            XCTAssertNotNil(model.firmwareProfileWarning)
        }
    }

    @MainActor
    func testUnknownSerialCanConfirmF90mWithoutClaimingCompatibility() async throws {
        let model = vehicle("ZZZZ")
        model.selectFirmwareProfile(.f90m)
        for kind: WriteKind in [.disStock, .disSpeed] {
            model.requestWrite(kind)
            let first = try XCTUnwrap(model.confirm)
            XCTAssertTrue(first.message.contains("ZZZZ"))
            XCTAssertTrue(first.message.contains("F90M"))
            XCTAssertTrue(first.message.contains("尚未验证 FZ110"))
            XCTAssertFalse(model.busy)
            model.confirm = nil
        }
    }

    @MainActor
    func testKnownVehicleMayOverrideButChangingAfterConfirmationCancelsWrite() async throws {
        let model = vehicle("1RDA")
        XCTAssertEqual(model.profile, .mmax2)
        XCTAssertNil(model.firmwareProfileWarning)
        model.selectFirmwareProfile(.f90m)
        model.requestWrite(.disStock)
        let first = try XCTUnwrap(model.confirm)
        XCTAssertTrue(first.message.contains("不符"))
        let second = expectation(description: "二次确认")
        let subscription = model.$confirm.compactMap { $0 }.filter { $0.title == "二次确认" }
            .sink { _ in second.fulfill() }
        first.onConfirm()
        await fulfillment(of: [second], timeout: 3)
        subscription.cancel()
        let last = try XCTUnwrap(model.confirm)
        XCTAssertTrue(last.message.contains("1RDA"))
        XCTAssertTrue(last.message.contains("F90M"))
        model.selectFirmwareProfile(.nzmix)
        last.onConfirm()
        XCTAssertEqual(model.alert?.title, "车辆或固件方案已改变")
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testChangingProfilesAndBackInvalidatesWrite() async throws {
        let model = vehicle("ZZZZ")
        model.selectFirmwareProfile(.f90m)
        model.requestWrite(.disStock)
        try XCTUnwrap(model.confirm).onConfirm()
        model.selectFirmwareProfile(.nzmix)
        model.selectFirmwareProfile(.f90m)
        try await Task.sleep(nanoseconds: 550_000_000)
        XCTAssertNil(model.confirm)
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testNewConnectionToSameVehicleDoesNotInheritAuthentication() async throws {
        let model = vehicle("1RDA")
        let previous = try XCTUnwrap(model.vehicleSession)
        let current = UUID()
        model.requestWrite(.disStock)
        XCTAssertNotNil(model.confirm)
        model.client.onIdentity?(previous.deviceID, try XCTUnwrap(model.identity), current)
        model.client.onAuthenticated?(previous.generation)
        XCTAssertFalse(model.authenticated)
        XCTAssertNil(model.confirm)
        model.client.onAuthenticated?(current)
        XCTAssertEqual(model.vehicleSession?.generation, current)
    }

    @MainActor
    func testOldAuthenticationAndDiagnosticConfirmationExpireOnDisconnect() async throws {
        let model = vehicle("ZZZZ", authenticated: false)
        let frame = try DiagnosticFrame(hex: "5AA5013E01021201")
        model.client.onAuthenticated?(UUID())
        XCTAssertNil(model.vehicleSession)
        model.requestDiagnostic(frame)
        XCTAssertNil(model.confirm)
        model.authenticated = true
        let session = try XCTUnwrap(model.vehicleSession)
        XCTAssertTrue(model.canRunMaintenance)
        model.selfTestOK = false
        model.requestDiagnostic(frame)
        XCTAssertNil(model.confirm)
        model.selfTestOK = true
        model.requestDiagnostic(frame)
        let confirmation = try XCTUnwrap(model.confirm)
        XCTAssertTrue(confirmation.destructive)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.canRunMaintenance)
        model.diagnosticReply = "test"
        model.batteryProfile.record(try XCTUnwrap(BfgProfile(raw: 0x52)), readings: BfgReadings(), for: session)
        model.client.onDisconnected?(session.deviceID, "test")
        model.client.onAuthenticated?(session.generation)
        confirmation.onConfirm()
        XCTAssertNil(model.confirm)
        XCTAssertNil(model.vehicleSession)
        XCTAssertNil(model.batteryProfile.current)
        XCTAssertTrue(model.diagnosticReply.isEmpty)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.canRunMaintenance)
    }

    @MainActor
    func testNewRequestReplacesPendingDialogEvenWhenTheVehicleIsUnchanged() async throws {
        let model = vehicle("ZZZZ")
        model.selectFirmwareProfile(.f90m)
        model.requestWrite(.disStock)
        try XCTUnwrap(model.confirm).onConfirm()
        model.requestWrite(.disSpeed)
        let newRequest = try XCTUnwrap(model.confirm)
        XCTAssertTrue(newRequest.message.contains(FirmwareCatalog.f90mSpeed.fileName))
        try await Task.sleep(nanoseconds: 550_000_000)
        XCTAssertEqual(model.confirm?.id, newRequest.id)
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testSelectingAnotherProfileDoesNotEnableDedicatedVehicleCommands() async {
        let model = vehicle("1RDA")
        model.selectFirmwareProfile(.mzmix2024)
        XCTAssertFalse(model.canUseMzMixControls)
        model.resetThrottle()
        model.resetLighting()
        model.clearPowerPeak()
        model.togglePowerPolling(.peak)
        XCTAssertNil(model.powerPolling)
        XCTAssertTrue(model.isOperationIdle)
        XCTAssertNil(model.writeRestriction(.disStock))
        let matching = vehicle("0WDA")
        XCTAssertTrue(matching.canUseMzMixControls)
        XCTAssertNil(matching.writeRestriction(.lightingFirmwareV14))
    }

    @MainActor
    func testFailedFileCheckBlocksOnlyTheAffectedPackage() async {
        let model = vehicle("ZZZZ")
        model.selectFirmwareProfile(.f90m)
        for result in ["校验中…", "明文固件 SHA-256 校验失败"] {
            model.checks[FirmwareCatalog.f90mStock.fileName] = result
            model.requestWrite(.disStock)
            XCTAssertNil(model.confirm)
            XCTAssertNotNil(model.writeRestriction(.disStock))
            XCTAssertNil(model.writeRestriction(.disSpeed))
        }
        model.checks[FirmwareCatalog.f90mStock.fileName] = "OK"
        XCTAssertNil(model.writeRestriction(.disStock))
    }

    func testEveryDisplayedPackageHasTheSameFileAndHashInTheWriteCatalog() throws {
        for profile in FirmwareProfile.allCases {
            let displayed = FirmwareCatalog.assets(for: profile)
            let mapped = WriteKind.allCases.compactMap { $0.bundledAsset(for: profile) }
            XCTAssertEqual(displayed.map(\.fileName).sorted(), mapped.map(\.fileName).sorted(), profile.rawValue)
            for asset in mapped {
                let reference = try XCTUnwrap(displayed.first { $0.fileName == asset.fileName })
                XCTAssertEqual(reference.sha256, asset.sha256)
                XCTAssertEqual(reference.storage, asset.storage)
            }
        }
    }

    @MainActor
    func testBusyStatesKeepSelectionAndBlockRequests() async {
        let model = vehicle("2PDD")
        XCTAssertEqual(model.profile, .mzmix25)
        for flag in [\AppModel.busy, \AppModel.extraBusy, \AppModel.throttleBusy] {
            model[keyPath: flag] = true
            XCTAssertFalse(model.canRunMaintenance)
            model.selectFirmwareProfile(.nzmix)
            XCTAssertEqual(model.profile, .mzmix25)
            model.requestWrite(.disStock)
            XCTAssertNil(model.confirm)
            model[keyPath: flag] = false
        }
    }

    @MainActor
    func testSharedPrefixDoesNotForceOneModel() async {
        let model = vehicle("2PDA")
        for target: FirmwareProfile in [.mzmax2025, .mmax2] {
            model.selectFirmwareProfile(target)
            XCTAssertTrue(model.firmwareProfileWarning?.contains("多个车型") == true)
            XCTAssertNil(model.writeRestriction(.disStock))
        }
        XCTAssertNotNil(model.writeRestriction(.mmax2TftCardToggle))
    }

    @MainActor
    func testDedicatedPackagesKeepTheirTargetChecks() async {
        let model = vehicle("1RDA")
        XCTAssertNil(model.writeRestriction(.mmax2TftReference))
        XCTAssertNil(model.writeRestriction(.mmax2TftCardToggle))
        model.selectFirmwareProfile(.mzmix2024)
        XCTAssertNotNil(model.writeRestriction(.lightingFirmwareV14))
        XCTAssertNotNil(model.writeRestriction(.mzMixPowerPanel))
        model.selectFirmwareProfile(.mz3_30)
        XCTAssertNotNil(model.writeRestriction(.mz3TftEgg))
        XCTAssertNotNil(model.writeRestriction(.mz3SpeedToggleFirmware))
        model.selectFirmwareProfile(.f2z110)
        XCTAssertNotNil(model.writeRestriction(.disRescue))
        model.selectFirmwareProfile(.mmax2)
        model.authenticated = false
        XCTAssertNotNil(model.writeRestriction(.mmax2TftReference))
    }

    @MainActor
    func testF2zMaxNeverGetsTheStandardProfilePackages() async {
        let model = vehicle("0KDK")
        XCTAssertEqual(model.profile, .f2z110max)
        XCTAssertNil(model.writeRestriction(.disStock))
        model.selectFirmwareProfile(.f2z110)
        XCTAssertEqual(model.profile, .f2z110)
        for kind: WriteKind in [.disStock, .disSpeed, .tftStock] {
            XCTAssertNotNil(model.writeRestriction(kind))
        }
        model.customTFT = CustomFirmware(name: "test", data: Data([1]), sha256: "", knownLabel: nil, containerChecked: false)
        XCTAssertNil(model.writeRestriction(.customTFT))
    }

    @MainActor
    func testNzMixPurpleStrobeMatchesUpstreamAndIsRestrictedToNzMix() async throws {
        let model = vehicle("ZZZZ")
        let kind = WriteKind.nzmixPurpleStrobe
        XCTAssertFalse(kind.isTFT)
        model.selectFirmwareProfile(.nzmix)
        XCTAssertNil(model.writeRestriction(kind))
        let data = try kind.loadData(profile: .nzmix, customDIS: nil, customTFT: nil)
        let asset = FirmwareCatalog.nzmixPurpleStrobe
        XCTAssertEqual(asset.fileName, "NZMIX_DIS_ThirdParty_PurpleStrobe.bin")
        XCTAssertTrue(asset.thirdParty)
        XCTAssertEqual(data.count, 102_408)
        XCTAssertEqual(sha256Hex(data), "6066979f355701cf663248c2269c828cb62013d2e1369154fe588c48b19c8747")
        XCTAssertEqual(try FirmwareCatalog.externalFirmwareLabel(sha256: sha256Hex(data), isTFT: false), asset.label)
        XCTAssertNil(try FirmwareCatalog.externalFirmwareLabel(sha256: sha256Hex(data), isTFT: true))
        XCTAssertNil(FirmwareCatalog.readBundled("NZMIX_DIS_StandbyPinkBreathingBoost.fw"))
        model.requestWrite(kind)
        XCTAssertTrue(model.confirm?.message.contains(asset.fileName) == true)
        XCTAssertTrue(model.confirm?.message.contains("可能改变限速") == true)
        model.selectFirmwareProfile(.f90m)
        XCTAssertNotNil(model.writeRestriction(kind))
        XCTAssertThrowsError(try kind.loadData(profile: .f90m, customDIS: nil, customTFT: nil))
    }

    @MainActor
    func testMzMixRequiresThrottleReadBeforeWriteOrReset() async {
        let model = vehicle("0WDA")
        XCTAssertTrue(model.canUseMzMixControls)
        model.writeThrottle()
        XCTAssertEqual(model.alert?.title, "请先读取油门设置")
        XCTAssertFalse(model.throttleBusy)
        model.alert = nil
        model.resetThrottle()
        XCTAssertEqual(model.alert?.title, "请先读取油门设置")
        XCTAssertFalse(model.throttleBusy)
        XCTAssertEqual(model.powerPeakSettings.thresholdPercent, 75)
    }

    @MainActor
    func testSameDeviceReconnectPreservesCurrentSession() async throws {
        let model = vehicle("1RDA")
        let session = try XCTUnwrap(model.vehicleSession)
        model.lastDeviceID = session.deviceID
        model.lastDeviceName = session.serial
        model.reconnectLast()
        XCTAssertEqual(model.vehicleSession, session)
        XCTAssertTrue(model.authenticated)
    }

    func testMzMixPairedFirmwarePromptsListBothVersions() {
        for kind in [WriteKind.lightingFirmwareV14, .mzMixPowerPanel] {
            let message = kind.describe(profile: .mzmix2024, customDIS: nil, customTFT: nil).message
            XCTAssertTrue(message.contains("v14 TFT R4"))
            XCTAssertTrue(message.contains("v19.4"))
        }
    }
}
