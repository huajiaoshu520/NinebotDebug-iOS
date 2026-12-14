import XCTest
@testable import NinebotDebug

final class TftWiFiNetworkTests: XCTestCase {
    private let hotspot = TftWiFiInfo(ssid: "DIRECT-test-instrument", passphrase: "", host: "192.168.1.1")

    func testMatchingSSIDIsVerifiedBySystem() throws {
        let result = try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot)
        XCTAssertEqual(result, .systemSSID)
    }

    func testMatchingSSIDUsesSystemVerificationAfterManualConfirmation() throws {
        let result = try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot,
                                                 allowing: .userConfirmedSSID)
        XCTAssertEqual(result, .systemSSID)
    }

    func testMissingSSIDRequiresExplicitManualConfirmation() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .ssidUnavailable)
        }
    }

    func testManualConfirmationAllowsSystemToWithholdSSID() throws {
        let result = try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot,
                                                 allowing: .userConfirmedSSID)
        XCTAssertEqual(result, .userConfirmedSSID)
    }

    func testKnownDifferentSSIDBlocksSystemAndManuallyConfirmedWrites() {
        for verification in [TftWiFiNetwork.HotspotVerification.systemSSID, .userConfirmedSSID] {
            XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: "DIRECT-other-instrument",
                                                             hotspot: hotspot, allowing: verification)) { error in
                XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
            }
        }
    }

    func testEmptySSIDIsADifferentNetworkEvenAfterManualConfirmation() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: "", hotspot: hotspot,
                                                         allowing: .userConfirmedSSID)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
        }
    }

    func testUnicodeEquivalentSSIDsWithDifferentBytesAreRejected() {
        let composed = TftWiFiInfo(ssid: "caf\u{E9}", passphrase: "", host: hotspot.host)
        let decomposed = "cafe\u{301}"
        XCTAssertEqual(composed.ssid, decomposed)
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: decomposed, hotspot: composed,
                                                         allowing: .userConfirmedSSID)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
        }
    }
}
