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
        let theme = try XCTUnwrap(MarketCatalog.featured.first { $0.id == "bmw_id6_compat" })
        let url = try XCTUnwrap(theme.bundled)
        XCTAssertEqual(url.lastPathComponent, "BMW_iD6_R7_Boot.ntm")
        var data = try theme.verify(Data(contentsOf: url)).data
        let renderer = NTMPreviewRenderer()
        let webView = renderer.webView
        webView.frame = CGRect(x: 0, y: 0, width: 854, height: 480)
        XCTAssertFalse(webView.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)

        let parked = NTMPreviewControls(gear: "P", playing: false)
        renderer.start(data, controls: parked)
        try await waitForLoad(renderer)
        XCTAssertEqual(renderer.status, .ready(boot: true, charge: true))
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
    func testID6R7UsesOriginalDialPaletteInWebKit() async throws {
        let theme = try XCTUnwrap(MarketCatalog.featured.first { $0.id == "bmw_id6_compat" })
        let url = try XCTUnwrap(theme.bundled)
        let data = try theme.verify(Data(contentsOf: url)).data
        let renderer = NTMPreviewRenderer()
        let webView = renderer.webView
        webView.frame = CGRect(x: 0, y: 0, width: 854, height: 480)
        renderer.start(data, controls: NTMPreviewControls(gear: "P", playing: false))
        try await waitForLoad(renderer)
        XCTAssertEqual(renderer.status, .ready(boot: true, charge: true))

        // RAW palette entry 122 is visible here, clear of both the speed
        // digits and the needle at 0 and 48 km/h. Check the final canvas.
        let readPixel = """
        const ctx = document.getElementById('screen').getContext('2d');
        return Array.from(ctx.getImageData(275, 164, 1, 1).data);
        """
        let cases = [
            ("P", [35, 53, 83, 255]), ("A", [27, 61, 75, 255]),
            ("E", [25, 62, 70, 255]), ("D", [45, 58, 78, 255]),
            ("S", [53, 23, 36, 255]), ("X1", [29, 53, 83, 255]),
            ("X2", [45, 50, 83, 255]), ("C", [32, 58, 83, 255]),
            ("F", [53, 23, 36, 255])
        ]
        for (gear, expected) in cases {
            renderer.apply(NTMPreviewControls(gear: gear, speed: 48, playing: false))
            let value = try await webView.callAsyncJavaScript(readPixel, arguments: [:], in: nil, contentWorld: .defaultClient)
            XCTAssertEqual(try XCTUnwrap(value as? [Int]), expected, "R7 RAW \(gear)")
        }
    }

    @MainActor
    func testID6R7FirmwareChargingScreenInWebKit() async throws {
        let theme = try XCTUnwrap(MarketCatalog.featured.first { $0.id == "bmw_id6_compat" })
        let url = try XCTUnwrap(theme.bundled)
        let file = try theme.verify(Data(contentsOf: url))
        XCTAssertFalse(file.scenes.charge, "R7 的充电页由仪表提供")
        let renderer = NTMPreviewRenderer()
        let webView = renderer.webView
        webView.frame = CGRect(x: 0, y: 0, width: 854, height: 480)
        let charging = NTMPreviewControls(battery: 76, playing: false, charge: true)
        renderer.start(file.data, controls: charging)
        try await waitForLoad(renderer)
        XCTAssertEqual(renderer.status, .ready(boot: true, charge: true))

        // FNV-1a over all 854 × 480 RGBA pixels. Reference values come
        // from the firmware's paint() with the original CHG and FONT data.
        let checkFrame = """
        const ctx = document.getElementById('screen').getContext('2d');
        const bytes = ctx.getImageData(0, 0, 854, 480).data;
        let hash = 2166136261;
        for (let i = 0; i < bytes.length; i++) hash = Math.imul(hash ^ bytes[i], 16777619);
        return (hash >>> 0).toString(16);
        """
        let active = try await webView.callAsyncJavaScript(checkFrame, arguments: [:], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(active as? String, "363dc172", "76% · 36 分钟 · 41 km")

        var noEstimate = charging.arguments
        noEstimate["charge_rem_min"] = -1
        let wait = try await webView.callAsyncJavaScript("window.preview.update(state);\n" + checkFrame,
            arguments: ["state": noEstimate], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(wait as? String, "d9a46007", "无估时应显示等待")

        renderer.apply(NTMPreviewControls(battery: 100, playing: false, charge: true))
        let full = try await webView.callAsyncJavaScript(checkFrame, arguments: [:], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(full as? String, "6a8b5157", "充电完成 · 54 km")

        renderer.apply(NTMPreviewControls(gear: "F", speed: 48, playing: false))
        let dial = try await webView.callAsyncJavaScript(
            "return Array.from(document.getElementById('screen').getContext('2d').getImageData(275, 164, 1, 1).data)",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        XCTAssertEqual(dial as? [Int], [53, 23, 36, 255], "退出充电后应恢复主表")
    }

    @MainActor
    private func waitForLoad(_ renderer: NTMPreviewRenderer) async throws {
        while renderer.status == .loading {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }
}
