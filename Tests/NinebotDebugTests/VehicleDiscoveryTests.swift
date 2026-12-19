import CoreBluetooth
import XCTest
@testable import NinebotDebug

final class VehicleDiscoveryTests: XCTestCase {
    func testUnknownSerialIsOnlyAScanCandidate() {
        for serial in ["2TDA1234ABCDEF", " 2tda1234abcdefg\n"] {
            XCTAssertTrue(VehicleModelCatalog.looksLikeSerial(serial))
            XCTAssertFalse(VehicleModelCatalog.isKnownSerial(serial))
            XCTAssertEqual(VehicleModelCatalog.scanLabel(serial), "未知车型 (2TDA)")
            XCTAssertNil(VehicleModelCatalog.find(serial))
            XCTAssertTrue(VehicleModelCatalog.firmwareProfiles(for: serial).isEmpty)
            XCTAssertNotNil(VehicleModelCatalog.firmwareWarning(for: serial, profile: .mmax2))
        }
    }

    func testRejectsNavigationChannelsAndInvalidCandidates() {
        for name in ["", "2TDA123ABCDEFG", "2TDA1234ABCDE", "2TDA1234ABCDEFGH",
                     "2TDA12345-ABCD", "2TDA12345仪表AB", "NBNavi12345678", "nbnavi123456789"] {
            XCTAssertFalse(VehicleModelCatalog.looksLikeSerial(name), name)
            XCTAssertNil(VehicleModelCatalog.scanLabel(name), name)
        }
    }

    func testKnownAndLegacyNamesTakePriorityWithoutChangingTheSelectedName() {
        let unknown = "2TDA1234ABCDEF"
        let legacy = "0WXXABCDEFGHIJ"
        let known = "1rdaabcdefghij"
        XCTAssertTrue(VehicleModelCatalog.isKnownSerial(known))
        XCTAssertTrue(VehicleModelCatalog.looksLikeSerial(legacy))
        XCTAssertEqual(VehicleModelCatalog.preferredName([unknown, legacy, known]), known)
        XCTAssertEqual(VehicleModelCatalog.preferredName([unknown, legacy]), legacy)
        XCTAssertEqual(VehicleModelCatalog.preferredName(["", "other", unknown]), unknown)
        XCTAssertEqual(VehicleModelCatalog.preferredName([known, "4LDA1234567890"]), known)
        XCTAssertEqual(VehicleModelCatalog.preferredName(["", "other", "next"]), "other")
        XCTAssertEqual(VehicleModelCatalog.firmwareProfiles(for: "0KDK1234567890"), [.f2z110max])
        XCTAssertEqual(VehicleModelCatalog.firmwareProfiles(for: "4LDB1234567890"), [.mz3_30])
        XCTAssertEqual(VehicleModelCatalog.firmwareProfiles(for: "2PDD1234567890"), [.mzmix25])
    }

    func testOnlyActiveConnectionsToTheSameDeviceAreDuplicates() {
        let current = UUID()
        let other = UUID()
        for state in [CBPeripheralState.connecting, .connected] {
            XCTAssertTrue(VehicleBLEClient.isDuplicateConnection(to: current, current: current, state: state))
            XCTAssertFalse(VehicleBLEClient.isDuplicateConnection(to: other, current: current, state: state))
        }
        XCTAssertFalse(VehicleBLEClient.isDuplicateConnection(to: current, current: current, state: .disconnected))
    }
}
