import WebKit
import XCTest
@testable import NinebotDebug

final class ThemePreviewTests: XCTestCase {
    func testParkReverseAndChargeUseSimulatedSpeeds() {
        var controls = NTMPreviewControls(gear: "S", speed: 52)
        XCTAssertEqual(controls.currentSpeed, 52)
        controls.gear = "R"
        XCTAssertEqual(controls.currentSpeed, 8)
        for gear in ["P", "H"] {
            controls.gear = gear
            XCTAssertEqual(controls.currentSpeed, 0)
        }
        controls.gear = "D"
        controls.charge = true
        XCTAssertEqual(controls.currentSpeed, 0)
        XCTAssertEqual(controls.arguments["gear"] as? String, "P")
        controls.charge = false
        XCTAssertEqual(controls.currentSpeed, 52)
    }

    @MainActor
    func testBundledThemeRendersInIsolatedWebKitAndRejectsDamagedCopy() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "BMW_iD6_V27_Compat", withExtension: "ntm"))
        var data = try Data(contentsOf: url)
        let renderer = NTMPreviewRenderer()
        let webView = renderer.webView
        webView.frame = CGRect(x: 0, y: 0, width: 854, height: 480)
        XCTAssertFalse(webView.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        let parked = NTMPreviewControls(gear: "P", playing: false)
        renderer.start(data, controls: parked)
        try await waitForLoad(renderer)
        XCTAssertEqual(renderer.status, .ready(boot: true, charge: false))
        let snapshot = "return document.getElementById('screen').toDataURL()"
        let first = try await webView.callAsyncJavaScript(snapshot, arguments: [:], in: nil, contentWorld: .defaultClient)
        renderer.apply(NTMPreviewControls(gear: "S", speed: 65, playing: false))
        let second = try await webView.callAsyncJavaScript(snapshot, arguments: [:], in: nil, contentWorld: .defaultClient)
        let a = try XCTUnwrap(first as? String)
        let b = try XCTUnwrap(second as? String)
        XCTAssertTrue(a.hasPrefix("data:image/png;base64,"))
        XCTAssertTrue(a != b, "行驶与驻车应渲染不同的画面")

        data[data.count - 1] ^= 1
        renderer.start(data, controls: parked)
        try await waitForLoad(renderer)
        guard case .failed = renderer.status else { return XCTFail("校验失败的主题不应显示") }
    }

    @MainActor
    private func waitForLoad(_ renderer: NTMPreviewRenderer) async throws {
        while renderer.status == .loading {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }
}
