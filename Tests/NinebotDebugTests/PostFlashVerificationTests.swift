import XCTest
@testable import NinebotDebug

final class PostFlashVerificationTests: XCTestCase {
    func testOnlyReadVersionRegistersAndValidateEntireResponse() {
        let reads: [(PostFlashProbe, UInt8, UInt8)] = [
            (.tft, 0x23, 1), (.alternateTft, 0x23, 0x1A),
            (.reportedTft, 1, 0xD1), (.dis, 1, 0x1A)
        ]
        for (probe, board, register) in reads {
            XCTAssertEqual(probe.request, Data([0x5A, 0xA5, 1, 0x3E, board, 1, register, 2]))
            let frame = Data([0x5A, 0xA5, 2, board, 0x3E, 4, register, 0x5F, 2])
            XCTAssertEqual(probe.version(in: frame), 607)
            for index in 0..<7 {
                var wrong = frame
                wrong[index] ^= 1
                XCTAssertNil(probe.version(in: wrong))
            }
            XCTAssertNil(probe.version(in: frame.dropLast()))
            XCTAssertNil(probe.version(in: frame + Data([0])))
            XCTAssertNil(probe.version(in: frame.prefix(7) + Data([0, 0])))
            XCTAssertNil(probe.version(in: frame.prefix(7) + Data([255, 255])))
        }
    }

    func testCompareOnlyWrittenBoardAndNeverCertifyCachedVersion() {
        let tft = PostFlashTarget(kind: .tftStock, profile: .mz3_30)
        XCTAssertEqual(tft.probes, [.tft, .alternateTft, .reportedTft])
        XCTAssertEqual(tft.result(raw: 607, probe: .tft).outcome, .match)
        XCTAssertTrue(tft.result(raw: 607, probe: .tft).message.contains("2.5.15"))
        XCTAssertEqual(tft.result(raw: 607, probe: .reportedTft).outcome, .unverified)
        XCTAssertEqual(tft.result(raw: 607, probe: .dis).outcome, .unverified)
        let different = tft.result(raw: 0x262, probe: .alternateTft)
        XCTAssertEqual(different.outcome, .mismatch)
        XCTAssertTrue(different.message.contains("2.5.15"))
        XCTAssertTrue(different.message.contains("2.6.2"))

        let dis = PostFlashTarget(kind: .disStock, profile: .mmax2)
        XCTAssertEqual(dis.probes, [.dis])
        XCTAssertEqual(dis.result(raw: 0x0641, probe: .dis).outcome, .match)
        XCTAssertEqual(dis.result(raw: 0x025F, probe: .dis).outcome, .mismatch)
        XCTAssertEqual(dis.result(raw: 0x1641, probe: .dis).outcome, .mismatch)
    }

    func testUseCatalogBaseVersionAndRejectAmbiguousMetadata() {
        XCTAssertEqual(PostFlashTarget(kind: .mmax2TftCardToggle262, profile: .mmax2).expected, 0x0262)
        XCTAssertEqual(PostFlashTarget(kind: .tftEva01, profile: .mzmix2024).expected, 341)
        XCTAssertEqual(PostFlashTarget(kind: .lightingFirmwareV14, profile: .mzmix2024).expected, 601)
        XCTAssertEqual(PostFlashTarget(kind: .disStock, profile: .mzmix25).expected, 0x0315)
        XCTAssertEqual(PostFlashTarget(kind: .disSpeed, profile: .fz3_110).expected, 0x0E1B)
        for kind in [WriteKind.customTFT, .customDIS, .mmax2TftReference, .mmax2TftCardToggle] {
            let target = PostFlashTarget(kind: kind, profile: .mmax2)
            XCTAssertNil(target.expected)
            XCTAssertEqual(target.result(raw: kind.isTFT ? 0x261 : 0x641, probe: kind.isTFT ? .tft : .dis).outcome, .unverified)
        }
    }

    #if THEME_STORE && !NTM_LOCAL
    func testMarket8BaseVersionAloneCannotVerifyReceiverInstallation() {
        for kind: WriteKind in [.mmax2TftMarket8_257, .mmax2TftMarket8_262] {
            let target = PostFlashTarget(kind: kind, profile: .mmax2)
            let version = kind == .mmax2TftMarket8_257 ? 0x0257 : 0x0262
            XCTAssertEqual(target.result(raw: version, probe: .tft).outcome, .unverified)
        }
    }
    #endif

    func testReconnectCanBindOnlyOneNewGenerationOfOriginalVehicle() {
        let initial = VehicleSession(deviceID: UUID(), serial: "TEST", generation: UUID())
        var pending = PostFlashSession(original: initial)
        XCTAssertFalse(pending.acceptReconnect(initial))
        XCTAssertFalse(pending.acceptReconnect(.init(deviceID: UUID(), serial: initial.serial, generation: UUID())))
        XCTAssertFalse(pending.acceptReconnect(.init(deviceID: initial.deviceID, serial: "OTHER", generation: UUID())))
        XCTAssertEqual(pending.expected, initial)
        let reconnected = VehicleSession(deviceID: initial.deviceID, serial: initial.serial, generation: UUID())
        XCTAssertTrue(pending.acceptReconnect(reconnected))
        XCTAssertFalse(pending.acceptReconnect(.init(deviceID: initial.deviceID, serial: initial.serial, generation: UUID())))
        XCTAssertEqual(pending.expected, reconnected)
    }
}
