import XCTest
@testable import NinebotDebug

final class TftWiFiNetworkTests: XCTestCase {
    private let hotspot = TftWiFiInfo(ssid: "DIRECT-test-instrument", passphrase: "", host: "192.168.1.1")

    func testMatchingSSIDIsVerifiedBySystem() throws {
        try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot)
    }

    func testMissingSSIDStopsVerification() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .ssidUnavailable)
        }
    }

    func testKnownDifferentSSIDStopsVerification() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: "DIRECT-other", hotspot: hotspot)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
        }
    }

    func testEmptySSIDStopsVerification() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: "", hotspot: hotspot)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
        }
    }

    func testUnicodeEquivalentSSIDsWithDifferentBytesAreRejected() {
        let composed = TftWiFiInfo(ssid: "caf\u{E9}", passphrase: "", host: hotspot.host)
        let decomposed = "cafe\u{301}"
        XCTAssertEqual(composed.ssid, decomposed)
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: decomposed, hotspot: composed)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
        }
    }

    func testMissingSSIDBeforeBeginStopsEvenAfterSuccessfulCheck() async throws {
        try await assertBlockedBeforeBegin(currentSSID: nil, expected: .ssidUnavailable)
    }

    func testNetworkChangeBeforeBeginStopsEvenAfterSuccessfulCheck() async throws {
        try await assertBlockedBeforeBegin(currentSSID: "DIRECT-other", expected: .differentNetwork)
    }

    private func assertBlockedBeforeBegin(currentSSID: String?, expected: TftWiFiNetwork.JoinError) async throws {
        try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot)
        let pipe = PipeConnection(dash: TftMockDash())
        let events = TftWiFiOTAClient.Events(validateConnection: { [hotspot] in
            try TftWiFiNetwork.validate(currentSSID: currentSSID, hotspot: hotspot)
        })
        do {
            try await TftWiFiOTAClient.transfer(firmware: Reference.firmware(count: 300), connection: pipe, events: events)
            XCTFail("未确认热点时不应开始写入")
        } catch {
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, expected)
        }
        XCTAssertEqual(pipe.openedCount, 1)
        XCTAssertTrue(pipe.receivedFrames.isEmpty)
        XCTAssertTrue(pipe.closedByClient)
    }
}
