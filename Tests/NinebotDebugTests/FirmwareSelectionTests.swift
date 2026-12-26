import Combine
import XCTest
import UIKit
@testable import NinebotDebug

final class FirmwareSelectionTests: XCTestCase {
    @MainActor
    func testManualHotspotRetryShowsTargetOnlyForThisAttempt() async throws {
        let link = UpgradeHotspotStub()
        let model = vehicle("1RDA", network: link.network)
        let manual = ManualTftHotspot(info: link.info, verification: .userConfirmedSSID)
        model.requestWrite(.mmax2TftReference, transport: .wifi, manualHotspot: manual)
        XCTAssertNil(model.confirm)
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertEqual(link.events, ["manual"])
        XCTAssertTrue(prompt.message.contains(link.info.ssid))
        XCTAssertTrue(prompt.message.contains("再次核对"))
        XCTAssertFalse(prompt.message.contains(link.info.passphrase))
        XCTAssertFalse(model.writingFirmware)
        prompt.onCancel?()
        try await waitUntilIdle(model)
        model.requestWrite(.mmax2TftReference, transport: .wifi)
        let next = try await waitForHotspotPrompt(model)
        XCTAssertFalse(next.message.contains("再次核对"))
        XCTAssertEqual(link.events, ["manual", "leave", "read", "join"])
        prompt.onConfirm() // 旧确认不能批准新请求
        XCTAssertEqual(model.confirm?.id, next.id)
        next.onCancel?()
        try await waitUntilIdle(model)
        XCTAssertFalse(link.events.contains("verify"))
    }

    @MainActor
    func testSystemDenialAndBackgroundCancellationDoNotStartWriting() async throws {
        for denied in [true, false] {
            let link = UpgradeHotspotStub()
            if denied { link.joinError = .userDenied }
            let model = vehicle("1RDA", network: link.network)
            model.requestWrite(.tftStock)
            if !denied {
                let prompt = try await waitForHotspotPrompt(model)
                model.cancelHotspotPreparation()
                prompt.onConfirm()
            }
            try await waitUntilIdle(model)
            XCTAssertNil(model.confirm)
            XCTAssertNil(model.alert)
            XCTAssertNil(model.tftHotspotRecovery)
            XCTAssertNil(model.interruptedWrite)
            XCTAssertFalse(model.writingFirmware)
            XCTAssertFalse(model.preparingTFT)
            XCTAssertTrue(model.stage.contains("未发送固件"))
            XCTAssertFalse(link.events.contains("verify"))
            XCTAssertFalse(model.logLines.contains { $0.contains("开始写入") })
        }
    }

    @MainActor
    func testFailedJoinOffersManualInsteadOfSendingAndNeedsFreshApproval() async throws {
        let link = UpgradeHotspotStub()
        link.joinError = .configurationFailed(8)
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        try await waitUntilIdle(model)
        XCTAssertNil(model.confirm)
        let recovery = try XCTUnwrap(model.tftHotspotRecovery)
        link.joinError = nil
        recovery.onContinue(.userConfirmedSSID)
        XCTAssertFalse(model.canRunMaintenance)
        XCTAssertNil(model.confirm)
        model.tftHotspotSheetDismissed()
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertTrue(prompt.message.contains("再次核对"))
        XCTAssertEqual(link.events, ["read","join","manual"])
        prompt.onCancel?()
        try await waitUntilIdle(model)
        XCTAssertNil(model.tftHotspotRecovery)
        XCTAssertFalse(link.events.contains("verify"))
    }

    @MainActor
    func testCancelledManualRetryCannotStartAfterDismissal() async throws {
        for duringDismissal in [true, false] {
            let link = UpgradeHotspotStub()
            link.joinError = .configurationFailed(8)
            let model = vehicle("1RDA", network: link.network)
            model.requestWrite(.tftStock)
            try await waitUntilIdle(model)
            let recovery = try XCTUnwrap(model.tftHotspotRecovery)
            if duringDismissal {
                recovery.onContinue(.userConfirmedSSID)
                model.cancelHotspotPreparation()
            } else {
                model.tftHotspotRecovery = nil
                recovery.onContinue(.userConfirmedSSID)
            }
            model.tftHotspotSheetDismissed()
            XCTAssertTrue(model.canRunMaintenance)
            XCTAssertNil(model.confirm)
            XCTAssertEqual(link.events, ["read", "join"])
        }
    }

    @MainActor
    func testChangedNetworkAfterUpgradeConfirmationNeverStartsWrite() async throws {
        let link = UpgradeHotspotStub()
        link.verifyError = .differentNetwork
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertEqual(link.events, ["read","join"])
        XCTAssertTrue(model.busy && model.preparingTFT && !model.writingFirmware)
        model.requestWrite(.mmax2TftReference)
        XCTAssertEqual(model.confirm?.id, prompt.id)
        model.confirm = nil // SwiftUI 可能先清空 binding
        prompt.onConfirm()
        prompt.onConfirm()
        try await waitUntilIdle(model)
        XCTAssertEqual(link.events, ["read","join","verify","leave"])
        XCTAssertTrue(model.stage.contains("未发送固件"))
        XCTAssertNotNil(model.tftHotspotRecovery)
        XCTAssertFalse(model.logLines.contains { $0.contains("开始写入") })
    }

    @MainActor
    func testConfirmedUpgradeStillRequiresBatteryAndReleasesHotspot() async throws {
        let link = UpgradeHotspotStub()
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertFalse(model.logLines.contains { $0.contains("[电量]") })
        prompt.onConfirm()
        try await waitUntilIdle(model)
        XCTAssertEqual(link.events, ["read","join","verify","leave"])
        // 没有真实蓝牙外设，电量读取必须阻止写入。
        XCTAssertEqual(model.stage, "已阻止写入")
        XCTAssertFalse(model.logLines.contains { $0.contains("开始写入") })
        XCTAssertNil(model.interruptedWrite)
    }

    @MainActor
    func testChangingFileInvalidatesPendingConfirmation() async throws {
        let link = UpgradeHotspotStub()
        let model = vehicle("1RDA", network: link.network)
        model.customTFT = CustomFirmware(name: "a.bin", data: Data([1]), sha256: "", knownLabel: nil, containerChecked: false)
        model.requestWrite(.customTFT)
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertTrue(prompt.message.contains("a.bin"))
        model.customTFT = nil
        prompt.onConfirm()
        try await waitUntilIdle(model)
        XCTAssertNil(model.confirm)
        XCTAssertEqual(link.events, ["read","join","leave"])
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
    func testMMAX2StockTFT262ChecksVehicleAndConfirmsBothImportPaths() async throws {
        let raw = try FirmwareCatalog.load(FirmwareCatalog.mmax2TftStock)
        let file = try FirmwareCatalog.loadExternal(data: raw, name: "renamed.bin", isTFT: true)
        for blocked in [vehicle("1RDA", authenticated: false), vehicle("1RDF"), vehicle("2PDA"),
                        vehicle("0WDA"), vehicle("ZZZZ")] {
            blocked.selectFirmwareProfile(.mmax2)
            blocked.customTFT = file
            XCTAssertNotNil(blocked.writeRestriction(.tftStock))
            XCTAssertNotNil(blocked.writeRestriction(.customTFT))
        }

        for kind: WriteKind in [.tftStock, .customTFT] {
            let model = vehicle("1RDA")
            XCTAssertEqual(model.profile, .mmax2)
            model.customTFT = file
            model.customDIS = file
            XCTAssertNotNil(model.writeRestriction(.customDIS))
            XCTAssertNil(model.writeRestriction(kind))
            model.requestWrite(kind, transport: .wifi)
            XCTAssertNil(model.confirm)
            let last = try await waitForHotspotPrompt(model)
            XCTAssertTrue(last.message.contains("实车刷写待验证"))
            XCTAssertFalse(last.message.contains("M3 95C"))
            XCTAssertTrue(last.message.contains("Wi-Fi"))
            XCTAssertFalse(model.writingFirmware)
            XCTAssertTrue(last.message.contains("1RDA"))
            XCTAssertTrue(last.message.contains("v2.6.2"))
            model.profile = .mz3_30
            XCTAssertNotNil(model.writeRestriction(.customTFT))
            last.onConfirm()
            try await waitUntilIdle(model)
            XCTAssertTrue(model.stage.contains("未发送固件"))
        }
    }

    @MainActor
    func testMMAX2CardToggle262ChecksBothImportPathsAndWarnsBeforeWriting() async throws {
        let asset = FirmwareCatalog.mmax2TftCardToggle262
        let file = try FirmwareCatalog.loadExternal(data: FirmwareCatalog.load(asset), name: "renamed.bin", isTFT: true)
        for blocked in [vehicle("1RDA", authenticated: false), vehicle("1RDF"), vehicle("2PDA"),
                        vehicle("0WDA"), vehicle("ZZZZ")] {
            blocked.selectFirmwareProfile(.mmax2)
            blocked.customTFT = file
            XCTAssertNotNil(blocked.writeRestriction(.mmax2TftCardToggle262))
            XCTAssertNotNil(blocked.writeRestriction(.customTFT))
        }
        let eligible = vehicle("1RDA")
        for state in ["校验中…", "SHA-256 校验失败"] {
            eligible.checks[asset.fileName] = state
            XCTAssertNotNil(eligible.writeRestriction(.mmax2TftCardToggle262))
            XCTAssertNil(eligible.writeRestriction(.tftStock))
        }
        eligible.checks[asset.fileName] = "OK"
        XCTAssertNil(eligible.writeRestriction(.mmax2TftCardToggle262))

        for kind: WriteKind in [.mmax2TftCardToggle262, .customTFT] {
            let model = vehicle("1RDA")
            model.customTFT = file
            model.customDIS = file
            XCTAssertNotNil(model.writeRestriction(.customDIS))
            XCTAssertNil(model.writeRestriction(kind))
            model.requestWrite(kind, transport: .wifi)
            let prompt = try await waitForHotspotPrompt(model)
            for warning in ["QEMU", "实车刷写待验证", "1RDA", "投屏小窗开关", "v2.6.2", "Wi-Fi"] {
                XCTAssertTrue(prompt.message.contains(warning), prompt.message)
            }
            XCTAssertFalse(prompt.message.contains("M3 95C"))
            XCTAssertFalse(model.writingFirmware)
            model.profile = .mz3_30
            XCTAssertNotNil(model.writeRestriction(kind))
            prompt.onConfirm()
            try await waitUntilIdle(model)
            XCTAssertTrue(model.stage.contains("未发送固件"))
        }
    }

    @MainActor
    func testMarket8ImportedHashRequiresAuthenticated1RDAAndMatchingProfile() async {
        for asset in [FirmwareCatalog.mmax2TftMarket8_257, FirmwareCatalog.mmax2TftMarket8_262] {
            let file = CustomFirmware(name: "renamed.bin", data: Data(), sha256: asset.sha256,
                                      knownLabel: asset.label, containerChecked: true)
            for blocked in [vehicle("1RDA", authenticated: false), vehicle("1RDF"), vehicle("0WDA"), vehicle("ZZZZ")] {
                blocked.selectFirmwareProfile(.mmax2)
                blocked.customTFT = file
                XCTAssertNotNil(blocked.writeRestriction(.customTFT))
            }
            let model = vehicle("1RDA")
            model.customTFT = file
            model.customDIS = file
            XCTAssertNotNil(model.writeRestriction(.customDIS))
            XCTAssertNil(model.writeRestriction(.customTFT))
            model.profile = .mz3_30
            XCTAssertNotNil(model.writeRestriction(.customTFT))
        }
    }

    #if THEME_STORE && !NTM_LOCAL
    @MainActor
    func testMarket8ShopChecksBundledAndRenamedBeforeUpgrade() async throws {
        for kind: WriteKind in [.mmax2TftMarket8_257, .mmax2TftMarket8_262] {
            let asset = try XCTUnwrap(kind.bundledAsset(for: .mmax2))
            let file = try FirmwareCatalog.loadExternal(data: FirmwareCatalog.load(asset), name: "renamed.bin", isTFT: true)
            for blocked in [vehicle("1RDA", authenticated: false), vehicle("1RDF"), vehicle("ZZZZ")] {
                blocked.selectFirmwareProfile(.mmax2)
                XCTAssertNotNil(blocked.writeRestriction(kind))
            }
            let eligible = vehicle("1RDA")
            for state in ["校验中…", "SHA-256 校验失败"] {
                eligible.checks[asset.fileName] = state
                XCTAssertNotNil(eligible.writeRestriction(kind))
                XCTAssertNil(eligible.writeRestriction(.tftStock))
            }
            for action in [kind, .customTFT] {
                let model = vehicle("1RDA")
                model.customTFT = file
                model.checks[asset.fileName] = "OK"
                XCTAssertNil(model.writeRestriction(action))
                model.requestWrite(action, transport: .wifi)
                let prompt = try await waitForHotspotPrompt(model)
                let reference = kind == .mmax2TftMarket8_257
                for warning in ["八槽", "QEMU", "1RDA", "Wi-Fi", reference ? "2.5.17" : "2.6.2"] {
                    XCTAssertTrue(prompt.message.contains(warning), prompt.message)
                }
                XCTAssertEqual(prompt.message.contains("M3 95C"), reference)
                XCTAssertFalse(model.writingFirmware)
                model.profile = .mz3_30
                XCTAssertNotNil(model.writeRestriction(action))
                prompt.onConfirm()
                try await waitUntilIdle(model)
                XCTAssertTrue(model.stage.contains("未发送固件"))
            }
        }
    }
    #endif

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
    func testMzMixThemeShowsRiskAfterJoinAndBluetoothKeepsTwoConfirmations() async throws {
        let model = vehicle("0WDA")
        model.requestWrite(.tftChiren, transport: .wifi)
        let wifiPrompt = try await waitForHotspotPrompt(model)
        XCTAssertTrue(wifiPrompt.message.contains(FirmwareCatalog.mzMixTftChiren.fileName))
        XCTAssertTrue(wifiPrompt.message.contains("第三方"))
        XCTAssertTrue(wifiPrompt.message.contains("v341"))
        wifiPrompt.onCancel?()
        try await waitUntilIdle(model)
        model.requestWrite(.tftChiren, transport: .bluetooth)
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
        XCTAssertTrue(last.confirmLabel.contains("蓝牙"))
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
    private func vehicle(_ code: String, authenticated: Bool = true, network: TftUpgradeNetwork? = nil) -> AppModel {
        let saved = UserDefaults.standard.string(forKey: "ninebot.profile")
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: "ninebot.profile") }
        let model = AppModel(upgradeNetwork: network ?? UpgradeHotspotStub().network)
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
            XCTAssertEqual(model.writeRestriction(.tftStock) == nil, profile.hasTFT && profile != .mmax2, profile.rawValue)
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

    @MainActor
    func testIdleTimerOwnerRestoresOnlyOnLastRelease() async {
        let app = UIApplication.shared
        let before = app.isIdleTimerDisabled
        defer { app.isIdleTimerDisabled = before }
        for previous in [false, true] {
            app.isIdleTimerDisabled = previous
            let first = ScreenAwake()
            let second = ScreenAwake()
            first.release()
            first.release()
            XCTAssertTrue(app.isIdleTimerDisabled)
            app.isIdleTimerDisabled = false
            ScreenAwake.reapplyIfNeeded()
            XCTAssertTrue(app.isIdleTimerDisabled)
            second.release()
            XCTAssertEqual(app.isIdleTimerDisabled, previous)
            app.isIdleTimerDisabled = false
            ScreenAwake.reapplyIfNeeded()
            XCTAssertFalse(app.isIdleTimerDisabled)
        }
    }

    @MainActor
    func testWiFiStockAndCustomStayAwakeThroughApprovalAndRestoreOnExit() async throws {
        let app = UIApplication.shared
        let before = app.isIdleTimerDisabled
        defer { app.isIdleTimerDisabled = before }
        for kind: WriteKind in [.tftStock, .customTFT] {
            for previous in [false, true] {
                app.isIdleTimerDisabled = previous
                let link = UpgradeHotspotStub()
                let model = vehicle("1RDA", network: link.network)
                model.customTFT = CustomFirmware(name: "a.bin", data: Data([1]), sha256: "", knownLabel: nil, containerChecked: false)
                model.requestWrite(kind, transport: .wifi)
                XCTAssertTrue(app.isIdleTimerDisabled)
                app.isIdleTimerDisabled = false // 模拟系统热点弹窗期间状态改变
                let prompt = try await waitForHotspotPrompt(model)
                XCTAssertTrue(app.isIdleTimerDisabled)
                if kind == .customTFT { prompt.onCancel?() }
                else { prompt.onConfirm() }
                try await waitUntilIdle(model)
                XCTAssertEqual(app.isIdleTimerDisabled, previous)
                XCTAssertEqual(link.events.last, "leave")
                XCTAssertFalse(model.logLines.contains { $0.contains("开始写入") })
            }
        }
    }

    @MainActor
    func testBLEWritesStayAwakeAfterConfirmationUntilPreflightEnds() async throws {
        let app = UIApplication.shared
        let before = app.isIdleTimerDisabled
        defer { app.isIdleTimerDisabled = before }
        app.isIdleTimerDisabled = false
        for kind: WriteKind in [.disStock, .customDIS, .tftStock, .customTFT] {
            let model = vehicle("1RDA")
            let file = CustomFirmware(name: "test.bin", data: Data([1]), sha256: "", knownLabel: nil, containerChecked: false)
            model.customTFT = file
            model.customDIS = file
            model.requestWrite(kind, transport: .bluetooth)
            let first = try XCTUnwrap(model.confirm)
            let second = expectation(description: "二次确认")
            let sub = model.$confirm.compactMap { $0 }.filter { $0.title == "二次确认" }
                .sink { _ in second.fulfill() }
            first.onConfirm()
            await fulfillment(of: [second], timeout: 3)
            sub.cancel()
            XCTAssertFalse(app.isIdleTimerDisabled)
            try XCTUnwrap(model.confirm).onConfirm()
            XCTAssertTrue(model.writingFirmware)
            XCTAssertTrue(app.isIdleTimerDisabled)
            try await waitUntilIdle(model)
            XCTAssertFalse(app.isIdleTimerDisabled)
            XCTAssertEqual(model.stage, "已阻止写入")
        }
    }

    @MainActor
    func testManualRetryReacquiresIdleTimerAndBackgroundCancelReleasesIt() async throws {
        let app = UIApplication.shared
        let before = app.isIdleTimerDisabled
        defer { app.isIdleTimerDisabled = before }
        app.isIdleTimerDisabled = false
        let link = UpgradeHotspotStub()
        link.joinError = .configurationFailed(8)
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        XCTAssertTrue(app.isIdleTimerDisabled)
        try await waitUntilIdle(model)
        XCTAssertFalse(app.isIdleTimerDisabled)
        link.joinError = nil
        try XCTUnwrap(model.tftHotspotRecovery).onContinue(.userConfirmedSSID)
        model.tftHotspotSheetDismissed()
        _ = try await waitForHotspotPrompt(model)
        XCTAssertTrue(app.isIdleTimerDisabled)
        model.cancelHotspotPreparation()
        try await waitUntilIdle(model)
        XCTAssertFalse(app.isIdleTimerDisabled)
    }
}

extension FirmwareSelectionTests {
    @MainActor
    func testReviewCancelClosesStatus() async throws {
        let link = UpgradeHotspotStub()
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        let prompt = try await waitForHotspotPrompt(model)
        prompt.onCancel?()
        try await waitUntilIdle(model)
        XCTAssertEqual(link.events, ["read","join","leave"])
        XCTAssertFalse(model.tftWiFiLinkState.isConnected, "User canceled, network left, status \(model.tftWiFiLinkState)")
    }
    @MainActor
    func testReviewRejectJoinClearsChecking() async throws {
        let link = UpgradeHotspotStub()
        link.joinError = .userDenied
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        try await waitUntilIdle(model)
        if case .checking = model.tftWiFiLinkState { XCTFail("OS denied but UI is still checking") }
    }
    @MainActor
    func testReviewSwitchedNetworkClearsGreenBadge() async throws {
        let link = UpgradeHotspotStub()
        link.verifyError = .differentNetwork
        let model = vehicle("1RDA", network: link.network)
        model.requestWrite(.tftStock)
        let prompt = try await waitForHotspotPrompt(model)
        prompt.onConfirm()
        try await waitUntilIdle(model)
        XCTAssertEqual(link.events, ["read","join","verify","leave"])
        XCTAssertFalse(model.tftWiFiLinkState.isConnected, "Different network, still marked connected")
    }
}
