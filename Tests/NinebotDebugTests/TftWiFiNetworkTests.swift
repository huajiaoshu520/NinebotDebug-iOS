import XCTest
@testable import NinebotDebug

final class TftWiFiNetworkTests: XCTestCase {
    private let hotspot = TftWiFiInfo(ssid: "DIRECT-test-instrument", passphrase: "", host: "192.168.1.1")

    func testMatchingSSIDIsVerifiedBySystem() throws {
        let result = try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot)
        XCTAssertEqual(result, .systemSSID)
    }

    func testMatchingSSIDTakesPrecedenceWhenAvailableAgain() throws {
        let manual = try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot, allowing: .userConfirmedSSID)
        XCTAssertEqual(manual, .userConfirmedSSID)
        let result = try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot, allowing: manual)
        XCTAssertEqual(result, .systemSSID)
    }

    func testMissingSSIDStopsVerification() {
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot)) { error in
            XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .ssidUnavailable)
        }
        let mode = TftWiFiNetwork.JoinMode.manual(.systemSSID)
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot, allowing: mode.verification)) { error in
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
        for verification in [TftWiFiNetwork.HotspotVerification.systemSSID, .userConfirmedSSID] {
            XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: decomposed, hotspot: composed,
                                                            allowing: verification)) { error in
                XCTAssertEqual(error as? TftWiFiNetwork.JoinError, .differentNetwork)
            }
        }
    }

    func testMissingSSIDBeforeBeginStopsEvenAfterSuccessfulCheck() async throws {
        try await assertBlockedBeforeBegin(currentSSID: nil, expected: .ssidUnavailable)
    }

    func testNetworkChangeBeforeBeginStopsEvenAfterSuccessfulCheck() async throws {
        try await assertBlockedBeforeBegin(currentSSID: "DIRECT-other", expected: .differentNetwork)
    }

    func testDifferentOrEmptySSIDBlocksBeginAfterManualConfirmation() async throws {
        for ssid in ["DIRECT-other", ""] {
            try await assertBlockedBeforeBegin(currentSSID: ssid, expected: .differentNetwork,
                                               mode: .manual(.userConfirmedSSID))
        }
    }

    func testManualConfirmationForMissingSSIDIsLimitedToCurrentAttempt() async throws {
        let mode = TftWiFiNetwork.JoinMode.manual(.userConfirmedSSID)
        let dash = TftMockDash()
        let pipe = PipeConnection(dash: dash)
        let firmware = Reference.firmware(count: 300)
        let events = TftWiFiOTAClient.Events(validateConnection: { [hotspot] in
            let result = try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot, allowing: mode.verification)
            XCTAssertEqual(result, .userConfirmedSSID)
        })
        try await TftWiFiOTAClient.transfer(firmware: firmware, connection: pipe, events: events)
        XCTAssertTrue(dash.verified)
        XCTAssertEqual(dash.stream, firmware)
        try await assertBlockedBeforeBegin(currentSSID: nil, expected: .ssidUnavailable, mode: .automatic)
    }

    private func assertBlockedBeforeBegin(currentSSID: String?, expected: TftWiFiNetwork.JoinError,
                                          mode: TftWiFiNetwork.JoinMode = .automatic) async throws {
        let firstSSID = mode.verification == .userConfirmedSSID ? nil : hotspot.ssid
        let initial = try TftWiFiNetwork.validate(currentSSID: firstSSID, hotspot: hotspot, allowing: mode.verification)
        XCTAssertEqual(initial, mode.verification)
        let pipe = PipeConnection(dash: TftMockDash())
        let events = TftWiFiOTAClient.Events(validateConnection: { [hotspot] in
            _ = try TftWiFiNetwork.validate(currentSSID: currentSSID, hotspot: hotspot, allowing: mode.verification)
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
