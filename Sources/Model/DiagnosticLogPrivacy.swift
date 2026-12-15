import Foundation

/// 在日志入队前处理一条消息。脱敏不依赖当前连接，断开或换车后的回调也适用。
enum DiagnosticLogPrivacy {
    private static let hidden = "****"

    // TX 是加密后的蓝牙帧，只有帧头及长度可读。RX 是解密帧，身份、配对、
    // 认证和 TFT 热点应答只保留七字节头（含命令和状态或寄存器号）。
    private static let frameHeader = #"5A\s*A5\s*[0-9A-F]{2}"#
    private static let sensitiveFrame = try! NSRegularExpression(
        pattern: #"""
        ^(
            TX\s+\#(frameHeader)
          | RX\s+\#(frameHeader)\s* (?:
                (?:[0-9A-F]{2}\s*){2} 5[BCD]\s*[0-9A-F]{2}
              | 23\s*3E\s*04\s*E[3BF]
            )
        ).*$
        """#,
        options: [.caseInsensitive, .dotMatchesLineSeparators, .allowCommentsAndWhitespace]
    )

    // 用户可以手动输入任意广播名，包含空格、括号甚至换行。忽略整个动态部分。
    private static let namePrefixes = [
        "[BLE] 直连 ", "[BLE] 连接 ", "[BLE] 用于派生密钥的广播名: ", "[BLE] 采用 GAP 名派生密钥："
    ]

    // 车辆 SN 为 14–15 位。也处理文件名和错误描述中的独立编号，不截断更长的哈希。
    private static let serial = try! NSRegularExpression(
        pattern: #"""
        (?<![A-Z0-9])
        ( (?:SN|serial(?:Number)?|序列号)\s*[:=：]\s* | (?=[A-Z0-9]{0,14}[0-9]) )
        [A-Z0-9]{10,11} ([A-Z0-9]{4}) (?![A-Z0-9])
        """#,
        options: [.caseInsensitive, .allowCommentsAndWhitespace]
    )

    // 密码和密钥可能含空格、标点或字节数组。只在遇到已知的诊断字段时恢复显示。
    private static let credential = try! NSRegularExpression(
        pattern: #"""
        ( (?<![A-Z0-9]) (?:
              (?:pairing|session|ble)?key | savedKey(?!\s*[:=：]\s*(?:true|false)\b)
            | auth(?:Parameter)? | secret | (?:wifi)?(?:password|passphrase|pwd|ssid)
            | bluetoothName | deviceName | 广播名 | 密钥 | 认证参数 | 密码 | 热点名称
        ) \s*[:=：]\s* )
        .*? (?= \s+(?:SHA-?256\b|(?:size|status|rssi|savedKey)\s*=) | \z )
        """#,
        options: [.caseInsensitive, .dotMatchesLineSeparators, .allowCommentsAndWhitespace]
    )

    static func redact(_ text: String) -> String {
        // 高频收发只检查帧头，避免每个数据包都扫描一遍文本字段。
        if text.hasPrefix("RX 5") || text.hasPrefix("TX 5") {
            return sensitiveFrame.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1 " + hidden
            )
        }
        if let prefix = namePrefixes.first(where: { text.hasPrefix($0) }) {
            return prefix + hidden
        }
        let masked = serial.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1" + hidden + "$2"
        )
        return credential.stringByReplacingMatches(
            in: masked, range: NSRange(masked.startIndex..., in: masked), withTemplate: "$1" + hidden
        )
    }
}
