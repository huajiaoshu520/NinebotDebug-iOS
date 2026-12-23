import XCTest
@testable import NinebotDebug

@MainActor
final class UpgradeHotspotStub {
    let info = TftWiFiInfo(ssid: "DIRECT-test", passphrase: "test-only-password", host: "invalid")
    var events: [String] = []
    var joinError: TftWiFiNetwork.JoinError?
    var verifyError: TftWiFiNetwork.JoinError?

    var network: TftUpgradeNetwork {
        TftUpgradeNetwork(read: { _, _ in
            self.events.append("read")
            return self.info
        }, withHotspot: { _, mode, _, perform in
            if case .automatic = mode { self.events.append("join") }
            else { self.events.append("manual") }
            if let error = self.joinError { throw error }
            defer { self.events.append("leave") }
            try await perform()
        }, verify: { _, _ in
            self.events.append("verify")
            if let error = self.verifyError { throw error }
        })
    }
}

@MainActor
func waitForHotspotPrompt(_ model: AppModel, title: String = "确认升级") async throws -> ConfirmState {
    for _ in 0..<300 {
        if let prompt = model.confirm {
            XCTAssertEqual(prompt.title, title)
            XCTAssertEqual(prompt.confirmLabel, title)
            return prompt
        }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    model.cancelHotspotPreparation()
    return try XCTUnwrap(model.confirm)
}

@MainActor
func waitUntilIdle(_ model: AppModel) async throws {
    for _ in 0..<300 {
        if model.isOperationIdle { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    model.cancelHotspotPreparation()
    XCTFail("确认完成后仍处于忙碌状态")
}
