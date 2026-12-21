import XCTest
@testable import NinebotDebug

final class DisOtaPlanTests: XCTestCase {
    func testSharedProfileAndF90mDisplayPrivacy() {
        for name in ["N9DF0000001234", " n9df00000001234 "] {
            XCTAssertTrue(VehicleModelCatalog.isKnownSerial(name))
            XCTAssertEqual(VehicleModelCatalog.scanLabel(name), "F90M")
            XCTAssertEqual(VehicleModelCatalog.visibleDeviceName(name), "****1234")
            XCTAssertEqual(VehicleModelCatalog.preferredName(["other", name]), name)
            XCTAssertEqual(VehicleModelCatalog.firmwareProfiles(for: name), [.f90m])
        }
        for name in ["N9DP0000001234", " n9dp00000001234 "] {
            XCTAssertTrue(VehicleModelCatalog.isKnownSerial(name))
            XCTAssertEqual(VehicleModelCatalog.scanLabel(name), "Fz110 (N9DP)")
            XCTAssertEqual(VehicleModelCatalog.visibleDeviceName(name), name)
            XCTAssertEqual(VehicleModelCatalog.firmwareProfiles(for: name), [.f90m])
        }
        XCTAssertEqual(VehicleModelCatalog.visibleDeviceName(" n9df "), "****")
        XCTAssertFalse(VehicleModelCatalog.isKnownSerial("N9DP"))
        XCTAssertTrue(VehicleModelCatalog.firmwareProfiles(for: "N9DX0000000000").isEmpty)
        XCTAssertEqual(FirmwareProfile.restoring("F90M / 老款 FZMix"), .f90m)
        for profile in FirmwareProfile.allCases {
            XCTAssertEqual(FirmwareProfile.restoring(profile.rawValue), profile)
        }
    }

    func testF90mAndFz110UseSameStandardPacketsForBothVerifiedImages() throws {
        let images = [
            (FirmwareCatalog.f90mStock, "f81b55eac73154d1d172dd04fd499adad5d2af99d95bb5639476117db5721e17"),
            (FirmwareCatalog.f90mSpeed, "a55c25797249abb41282b1095c1d096d46562d8d8e8e663c3e4d99c56ea9a12c"),
        ]
        for (asset, digest) in images {
            let firmware = try FirmwareCatalog.load(asset)
            XCTAssertEqual(firmware.count, 103_688)
            XCTAssertEqual(sha256Hex(firmware), digest)
            XCTAssertTrue(asset.label.contains("F90M / Fz110 / 老款 FZMix DIS v2.5.11"))
            XCTAssertEqual(try FirmwareCatalog.externalFirmwareLabel(sha256: digest, isTFT: false), asset.label)
            for mtu in [185, 239, 240, 517] {
                // 3 bytes ATT + 13 bytes Encryption2
                let limit = mtu - 3 - 13
                let choices: [(FirmwareProfile, String?)] = [
                    (.f90m, nil), (.f90m, "N9DP0000001234"), (.mmax2, " n9df0000001234 "),
                ]
                for (profile, serial) in choices {
                    let plan = try XCTUnwrap(DisOtaPlan(firmware: firmware, profile: profile, serial: serial,
                                                       payloadLimit: limit, withoutResponse: true))
                    XCTAssertTrue(plan.locked)
                    XCTAssertFalse(plan.fast)
                    XCTAssertEqual(plan.packetCount, 811)
                    checkPackets(plan, firmware: firmware)
                }
                let other = try XCTUnwrap(DisOtaPlan(firmware: firmware, profile: .fz3_110, serial: "36DB0000001234",
                                                     payloadLimit: limit, withoutResponse: true))
                XCTAssertFalse(other.locked)
                XCTAssertEqual(other.fast, mtu >= 240)
                XCTAssertEqual(other.packetCount, mtu >= 240 ? 481 : 811)
                checkPackets(other, firmware: firmware)
            }
        }
    }

    private func checkPackets(_ plan: DisOtaPlan, firmware: Data) {
        var joined = Data()
        for i in 0..<plan.packetCount {
            let packet = plan.packet(i)
            let length = plan.fast ? min(224, 4096 - joined.count % 4096, firmware.count - joined.count) : 128
            guard packet.count == length else { return XCTFail("分包 \(i + 1) 长度不正确") }
            joined.append(packet)
        }
        XCTAssertEqual(joined.prefix(firmware.count), firmware)
        XCTAssertEqual(joined.dropFirst(firmware.count), Data(repeating: 0, count: plan.fast ? 0 : 120))
    }

    func testWriteLimitAndResponseModeStillRestrictPackets() throws {
        let data = Data(repeating: 1, count: 256)
        XCTAssertNil(DisOtaPlan(firmware: data, profile: .f90m, serial: nil, payloadLimit: 127, withoutResponse: true))
        let plan = try XCTUnwrap(DisOtaPlan(firmware: data, profile: .mmax2, serial: nil,
                                           payloadLimit: 512, withoutResponse: false))
        XCTAssertFalse(plan.fast)
        XCTAssertFalse(plan.locked)
        XCTAssertEqual(plan.packetCount, 2)
        XCTAssertEqual(plan.packet(0) + plan.packet(1), data)
    }
}
