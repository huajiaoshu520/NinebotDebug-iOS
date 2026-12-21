import Foundation
import zlib

/// 与 Android F2ZFirmwareGenerator.Config 保持相同的模式、颜色和周期。
struct F2ZLightingConfig: Equatable, Sendable {
    var parkingMode = 2
    var parkingShift = 3
    var parkingColor = 0xFF69B4
    var runningEnabled = true
    var runningMode = 2
    var runningShift = 3
    var runningColor = 0x87CEFA
    var displayEnabled = true

    private var parking: String { parkingMode == 2 ? "呼吸" : "常亮" }
    private var running: String { runningEnabled ? (runningMode == 2 ? "呼吸" : "常亮") : "已关闭" }
    var summary: String { "P 档 \(parking) · 行车 \(running)" }
    var fileName: String { "F2Z110MAX_DIS2401_P档\(parking)_行车\(running)_单色_版本六.bin" }
    var displayNote: String {
        displayEnabled ? "保持 DIS 2401 底包的速度显示，未启用 25 km/h 显示限制。" : "恢复 25 km/h 显示限制。"
    }

    fileprivate func words() throws -> [UInt32] {
        func packed(mode: Int, shift: Int, color: Int) throws -> UInt32 {
            guard (mode == 0 || mode == 2), (1...5).contains(shift), (0...0xFFFFFF).contains(color) else {
                throw BLEError.message("灯效模式、呼吸周期或颜色超出范围，请重新选择。")
            }
            // 高字节的模式位和固定 4 Hz 字段按 Android 版本六格式组合。
            return UInt32((mode | (3 << 3)) << 24 | color)
        }
        let p = try packed(mode: parkingMode, shift: parkingShift, color: parkingColor)
        let r = try packed(mode: runningMode, shift: runningShift, color: runningColor)
        return [
            1, 10_000, 3_000, 100, 250, 0, 50, 0x19FF69B4, 0x00D7FF, 3,
            p, 0x00D7FF, UInt32(parkingShift),
            runningEnabled ? r : 0, runningEnabled ? 0xFF4FD8 : 0, runningEnabled ? UInt32(runningShift) : 0,
            displayEnabled ? 1 : 0, 1, 0, 60
        ]
    }
}

/// 春知寒提供的版本六底包仅供生成。绝不将原始底包作为可刷固件交给 DIS 导入入口。
enum F2ZLightingGenerator {
    static let baseName = "F2Z_110MAX_DIS_2401_lighting_base.bin"
    static let baseHash = "eee3fe2abb4b8f6d9bfd48ee614c2651f0749c97040eb074fe95f327917fedaa"
    static let defaultHash = "7dd254148e523a4a1795a79ba817fe2a7533627b0e0bbdc8fe37dc55e078198f"
    static let label = "F2z 110 Max · DIS 2401 半彩屏灯效（春知寒）"
    static let warning = "仅适用于 F2z 110 Max（0KDK）DIS 2401 半彩屏，不适用于 v865 或其他屏幕。未经实车验证，请先核对屏幕和版本，备好原厂恢复固件。"
    private static let magic = Data("RAW D3X2FCT\0".utf8)
    private static let entry = Hex.data("2de9ff5083b00020")
    private static let settings = 0x67BE4..<0x67C34
    private static let payload = 0x400..<(0x400 + 0x68C48)
    private static let crcField = 0x10..<0x14

    static func looksLikePackage(_ name: String) -> Bool {
        name.uppercased().hasPrefix("F2Z110MAX_DIS2401_")
    }

    static func hasLightingMarker(_ image: Data) -> Bool {
        image.starts(with: magic) && (image.u32le(0x67BE0) == 0x4C475636 ||
            (image.count == 430_156 && image.slice(0x67594, 0x6759C) == entry))
    }

    private static func readBase() throws -> Data {
        guard let data = FirmwareCatalog.readBundled(baseName) else {
            throw BLEError.message("未找到 F2z 110 Max 灯效底包。")
        }
        return data
    }

    static func generate(_ config: F2ZLightingConfig) throws -> CustomFirmware {
        let plain = try configuredImage(base: readBase(), config: config)
        let bytes = NinebotTEA().encrypt(plain)
        let digest = sha256Hex(bytes)
        guard bytes.count == 430_160, config != F2ZLightingConfig() || digest == defaultHash,
              try NinebotTEA().decrypt(bytes) == plain else {
            throw BLEError.message("灯效包生成校验失败，已停止。")
        }
        return CustomFirmware(name: config.fileName, data: bytes, sha256: digest,
                              knownLabel: label, containerChecked: true, f2zLighting: config)
    }

    static func configuredImage(base: Data, config: F2ZLightingConfig) throws -> Data {
        guard base.count == 430_156, sha256Hex(base) == baseHash, base.starts(with: magic),
              base.slice(0x67594, 0x6759C) == entry, base.u32le(0x67BE0) == 0x4C475636,
              base.u32le(0x0C) == payload.count, payload.upperBound + 4 == base.count else {
            throw BLEError.message("F2z 110 Max 灯效底包大小、版本或 SHA-256 校验失败。")
        }
        let data = try config.words().reduce(into: Data()) { $0.append(Data.le32($1)) }
        guard data.count == settings.count else { throw BLEError.message("灯效参数长度有误。") }
        var image = Data(base)
        image.replaceSubrange(settings, with: data)
        let checksum = image.withUnsafeBytes { raw in
            crc32(0, raw.bindMemory(to: UInt8.self).baseAddress?.advanced(by: payload.lowerBound), uInt(payload.count))
        }
        image.replaceSubrange(crcField, with: Data.le32(UInt32(checksum)))
        // 只允许修改 20 个配置字和容器 CRC。
        for range in [0..<crcField.lowerBound, crcField.upperBound..<settings.lowerBound,
                      settings.upperBound..<image.count] {
            guard base.slice(range.lowerBound, range.upperBound) == image[range] else {
                throw BLEError.message("检测到灯效参数区外的固件变更，已停止生成。")
            }
        }
        return image
    }

    /// 校验重新导入的 Android 或 iOS 灯效包。即使文件已改名，仍按实际内容限制目标车型。
    static func recognize(_ plain: Data) throws -> F2ZLightingConfig? {
        guard hasLightingMarker(plain) else { return nil }
        let p = Int(plain.u32le(0x67C0C)), r = Int(plain.u32le(0x67C18))
        var config = F2ZLightingConfig()
        config.parkingMode = (p >> 24) & 7
        config.parkingShift = Int(plain.u32le(0x67C14))
        config.parkingColor = p & 0xFFFFFF
        config.runningEnabled = r != 0
        if config.runningEnabled {
            config.runningMode = (r >> 24) & 7
            config.runningShift = Int(plain.u32le(0x67C20))
            config.runningColor = r & 0xFFFFFF
        }
        config.displayEnabled = plain.u32le(0x67C24) == 1
        guard try configuredImage(base: readBase(), config: config) == plain else {
            throw BLEError.message("F2z 110 Max 灯效包与已校验的底包或参数不符，已拒绝导入。")
        }
        return config
    }
}
