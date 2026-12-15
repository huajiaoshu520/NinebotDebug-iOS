import XCTest
@testable import NinebotDebug

final class DiagnosticLogPrivacyTests: XCTestCase {
    func testIdentityKeepsOnlySerialSuffixAndSavedKeyFlag() {
        let input = "[ID] SN=1RDA1234567890 savedKey=true auth=0123456789ABCDEF0123456789ABCDEF"
        let expected = "[ID] SN=****7890 savedKey=true auth=****"
        XCTAssertEqual(DiagnosticLogPrivacy.redact(input), expected)
        XCTAssertEqual(DiagnosticLogPrivacy.redact(expected), expected)
        XCTAssertEqual(DiagnosticLogPrivacy.redact("[ID] SN=ZZZZABCDEFGHIJ savedKey=false auth=00"),
                       "[ID] SN=****GHIJ savedKey=false auth=****")
    }

    func testConnectionAndKeyDerivationHideArbitraryNamesAndIdentifiers() {
        let name = "小车 🛵 (home)\nAlice"
        for line in [
            "[BLE] 直连 \(name) (1234ABCD)",
            "[BLE] 连接 \(name) (****12345)",
            "[BLE] 用于派生密钥的广播名: \(name) (14 字符)",
            "[BLE] 采用 GAP 名派生密钥：\(name)"
        ] {
            let result = DiagnosticLogPrivacy.redact(line)
            XCTAssertTrue(result.hasSuffix("****"))
            for value in ["小车", "home", "Alice", "1234ABCD", "12345"] {
                XCTAssertFalse(result.contains(value))
            }
        }
    }

    func testCredentialsWithSpacesAndPunctuationAreFullyHidden() {
        for field in ["key", "pairingKey", "sessionKey", "savedKey", "authParameter", "SSID",
                      "passphrase", "password", "Wi-Fi 密码", "认证参数", "配对密钥", "热点名称"] {
            let input = "[BLE] \(field)：ab CD,ef 12!🔒\n34 status=4"
            XCTAssertEqual(DiagnosticLogPrivacy.redact(input), "[BLE] \(field)：**** status=4")
        }
        XCTAssertEqual(DiagnosticLogPrivacy.redact("ssid=home wifi passphrase=1234 5678"), "ssid=****")
    }

    func testSensitiveFramesOnlyRetainDiagnosticHeaders() {
        for header in ["RX 5A A5 1E 04 3E 5B 01", "RX 5A A5 02 04 3E 5C 00",
                       "RX 5A A5 02 04 3E 5D 01", "RX 5A A5 10 23 3E 04 E3",
                       "RX 5A A5 08 23 3E 04 EB", "RX 5aa504233e04ef"] {
            XCTAssertEqual(DiagnosticLogPrivacy.redact(header + " DE AD BE EF"), header + " ****")
        }
        XCTAssertEqual(DiagnosticLogPrivacy.redact("TX 5A A5 00 12 34 56 78 00 00 00 00 00 00"),
                       "TX 5A A5 00 ****")
    }

    func testUnrelatedDiagnosticsAndFirmwareDigestsSurvive() {
        let digest = String(repeating: "0123456789abcdef", count: 4)
        for line in [
            "RX 5A A5 02 01 3E 04 5B 20 00",
            "[BLE] 连接失败：超时",
            "[AUTH] 使用本机密钥完成认证",
            "[MODEL] 根据 SN 前缀 1RDA 自动切换方案：Mmax2 110P",
            "[OTA] DIS IAP WRITE 失败，status=2，packet=9",
            "[FW] 自定义 DIS 固件 size=123 sha256=\(digest.prefix(16))…",
            "[FW] 加载 TFT test.bin (123 字节) SHA-256 \(digest)"
        ] {
            XCTAssertEqual(DiagnosticLogPrivacy.redact(line), line)
        }
        XCTAssertEqual(DiagnosticLogPrivacy.redact("[FW] 加载 0WDA12345678901_stock.bin SHA-256 \(digest)"),
                       "[FW] 加载 ****8901_stock.bin SHA-256 \(digest)")
    }

    @MainActor
    func testImmediateAndBufferedLogsAreRedactedBeforeDisplayAndCopy() async {
        let model = AppModel()
        model.appendLog("[ID] SN=1RDA1234567890 savedKey=false auth=DEADBEEF")
        model.client.onLog?("RX 5A A5 1E 04 3E 5B 01 DE AD BE EF")
        let copied = model.logTextForCopy()
        XCTAssertEqual(copied, model.logLines.joined(separator: "\n"))
        XCTAssertTrue(copied.contains("SN=****7890 savedKey=false auth=****"))
        XCTAssertTrue(copied.contains("RX 5A A5 1E 04 3E 5B 01 ****"))
        for value in ["1RDA1234567890", "DEADBEEF", "DE AD BE EF"] {
            XCTAssertFalse(copied.contains(value))
        }
    }
}
