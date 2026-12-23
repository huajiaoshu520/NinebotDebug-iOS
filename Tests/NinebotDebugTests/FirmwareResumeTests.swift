import XCTest
@testable import NinebotDebug

final class FirmwareResumeTests: XCTestCase {
    private let serial = "1RDA0000000000"

    private func store() -> FirmwareResumeStore {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return FirmwareResumeStore(defaults: defaults)
    }

    @MainActor
    private func identify(_ model: AppModel, serial: String) -> (UUID, UUID) {
        let saved = UserDefaults.standard.string(forKey: "ninebot.profile")
        addTeardownBlock { UserDefaults.standard.set(saved, forKey: "ninebot.profile") }
        let id = UUID(), generation = UUID()
        model.client.onRestoredConnection?(id, serial)
        model.client.onIdentity?(id, VehicleIdentity(savedKey: false, authParameter: [],
                                                     serialBytes: Data(serial.utf8), serial: serial), generation)
        model.selfTestOK = true
        return (id, generation)
    }

    func testLocalReminderIsPerVehicleAndNeverMeansVerified() {
        let storage = store()
        var record = FirmwareResume(kind: .disStock, profile: .mmax2, transport: nil, sha256: "test")
        XCTAssertFalse(record.update(percent: 4))
        XCTAssertTrue(record.update(percent: 5))
        XCTAssertFalse(record.update(percent: 2))
        XCTAssertTrue(record.update(percent: 100))
        XCTAssertEqual(record.percent, 99)
        storage.save(record, for: serial)
        XCTAssertEqual(storage.load(for: serial.lowercased()), record)
        XCTAssertNil(storage.load(for: serial + "1"))
        XCTAssertNil(storage.load(for: ""))
        XCTAssertFalse(storage.defaults.dictionaryRepresentation().keys.contains { $0.contains(serial) })
        storage.remove(for: serial)
        XCTAssertNil(storage.load(for: serial))
    }

    @MainActor
    func testReviewRequiresSameAuthenticatedVehicleAndNewHotspotApproval() async throws {
        let storage = store()
        let record = FirmwareResume(kind: .mmax2TftReference, profile: .mmax2, transport: .wifi,
                                    sha256: FirmwareCatalog.mmax2TftReference.sha256)
        storage.save(record, for: serial)
        let model = AppModel(resumeStore: storage, upgradeNetwork: UpgradeHotspotStub().network)
        let (id, generation) = identify(model, serial: serial)
        XCTAssertNil(model.interruptedWrite)
        model.client.onAuthenticated?(UUID())
        XCTAssertNil(model.interruptedWrite)
        model.client.onAuthenticated?(generation)
        XCTAssertEqual(model.interruptedWrite, record)
        XCTAssertNil(model.confirm)
        model.tftWriteTransport = .bluetooth
        model.reviewInterruptedWrite()
        XCTAssertNil(model.confirm)
        let approval = try await waitForHotspotPrompt(model)
        XCTAssertTrue(approval.message.contains("Wi-Fi"))
        XCTAssertFalse(model.writingFirmware)
        model.client.onDisconnected?(id, "断开")
        approval.onConfirm()
        try await waitUntilIdle(model)
        XCTAssertEqual(storage.load(for: serial), record)
        XCTAssertNil(model.interruptedWrite)
        XCTAssertNil(model.confirm)
        let (other, otherGeneration) = identify(model, serial: serial + "1")
        model.client.onAuthenticated?(otherGeneration)
        XCTAssertNil(model.interruptedWrite)
        model.client.onDisconnected?(other, "断开")
        let (_, next) = identify(model, serial: serial)
        model.client.onAuthenticated?(next)
        XCTAssertEqual(model.interruptedWrite, record)
        model.dismissInterruptedWrite()
        XCTAssertNil(storage.load(for: serial))
    }

    @MainActor
    func testNoResumeWhenBundledContentsChangedOrVehicleIsIneligible() async {
        for (target, hash) in [(serial, "changed"), ("1RDF0000000000", FirmwareCatalog.mmax2TftReference.sha256)] {
            let storage = store()
            storage.save(FirmwareResume(kind: .mmax2TftReference, profile: .mmax2, transport: .wifi,
                                        sha256: hash), for: target)
            let model = AppModel(resumeStore: storage, upgradeNetwork: UpgradeHotspotStub().network)
            let (_, generation) = identify(model, serial: target)
            model.client.onAuthenticated?(generation)
            model.reviewInterruptedWrite()
            XCTAssertNotNil(model.alert)
            XCTAssertNil(model.confirm)
            XCTAssertFalse(model.writingFirmware)
            XCTAssertNotNil(storage.load(for: target))
        }
    }

    @MainActor
    func testCustomResumeChecksOriginalBytesBeforeConfirmation() async throws {
        let storage = store()
        let original = Data([1, 2, 3])
        let hash = sha256Hex(original)
        storage.save(FirmwareResume(kind: .customTFT, profile: .mmax2, transport: .wifi, sha256: hash), for: serial)
        let model = AppModel(resumeStore: storage, upgradeNetwork: UpgradeHotspotStub().network)
        let (_, generation) = identify(model, serial: serial)
        model.client.onAuthenticated?(generation)
        model.reviewInterruptedWrite()
        XCTAssertNil(model.confirm)
        XCTAssertNotNil(model.alert)
        model.alert = nil
        model.customTFT = CustomFirmware(name: "same.bin", data: Data([9]), sha256: hash, knownLabel: nil, containerChecked: false)
        model.reviewInterruptedWrite()
        XCTAssertNil(model.confirm)
        XCTAssertNotNil(model.alert)
        model.alert = nil
        model.customTFT = CustomFirmware(name: "other.bin", data: original, sha256: hash, knownLabel: nil, containerChecked: false)
        model.reviewInterruptedWrite()
        let prompt = try await waitForHotspotPrompt(model)
        XCTAssertTrue(prompt.message.contains("other.bin"))
        XCTAssertFalse(model.writingFirmware)
        prompt.onCancel?()
        try await waitUntilIdle(model)
        XCTAssertNotNil(storage.load(for: serial))
    }

    func testRetiredImagesBlockedInBothImporters() {
        for tft in [true, false] {
            XCTAssertThrowsError(try FirmwareCatalog.externalFirmwareLabel(
                sha256: "118da1b5c89878569c3b4229da0189fb0aa76cfa2024732cd48f87e06ab3772b", isTFT: tft))
        }
    }
}
