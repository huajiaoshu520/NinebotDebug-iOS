import XCTest
@testable import NinebotDebug

final class ThemeHotspotTests: XCTestCase {
    private let session = VehicleSession(deviceID: UUID(), serial: "test", generation: UUID())
    private let hotspot = TftWiFiInfo(ssid: "DIRECT-example", passphrase: "local-example", host: "192.168.1.1")

    func testFailedAutoJoinOffersManualThemeRetry() throws {
        let retry = try XCTUnwrap(ThemeHotspotRecovery(session: session, hotspot: hotspot,
                                                        reason: .configurationFailed(8)))
        XCTAssertFalse(retry.localizedDescription.contains(hotspot.passphrase))
        let request = try retry.confirmed(.userConfirmedSSID, for: session)
        XCTAssertEqual(request.info.ssid, hotspot.ssid)
        XCTAssertEqual(request.info.host, hotspot.host)
        let mode = request.mode.verification
        XCTAssertEqual(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: request.info, allowing: mode), .userConfirmedSSID)
        for other in ["", "DIRECT-wrong"] {
            XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: other, hotspot: request.info, allowing: mode))
        }
    }

    func testSystemCheckDoesNotGrantManualException() throws {
        let retry = try XCTUnwrap(ThemeHotspotRecovery(session: session, hotspot: hotspot,
                                                        reason: .associationUnconfirmed))
        let request = try retry.confirmed(.systemSSID, for: session)
        XCTAssertThrowsError(try TftWiFiNetwork.validate(currentSSID: nil, hotspot: hotspot,
                                                         allowing: request.mode.verification))
        XCTAssertEqual(try TftWiFiNetwork.validate(currentSSID: hotspot.ssid, hotspot: hotspot,
                                                    allowing: request.mode.verification), .systemSSID)
    }

    func testThemeConfirmationExpiresOnNewSessionOrDisconnect() throws {
        let retry = try XCTUnwrap(ThemeHotspotRecovery(session: session, hotspot: hotspot, reason: .ssidUnavailable))
        let reconnect = VehicleSession(deviceID: session.deviceID, serial: session.serial, generation: UUID())
        let different = VehicleSession(deviceID: UUID(), serial: "other", generation: session.generation)
        for current in [nil, reconnect, different] {
            XCTAssertThrowsError(try retry.confirmed(.userConfirmedSSID, for: current))
        }
    }

    func testNoThemeRetryOnDenialOrBackground() {
        for reason in [TftWiFiNetwork.JoinError.userDenied, .notInForeground] {
            XCTAssertNil(ThemeHotspotRecovery(session: session, hotspot: hotspot, reason: reason))
        }
    }
}
