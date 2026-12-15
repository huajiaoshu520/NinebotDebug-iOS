import Foundation

/// Jun28-CncU/NinebotDebug-iOS 8b83eb3, BfgCatalog.swift. 低四位是电压，高四位是容量索引。
struct BfgProfile: Equatable {
    static let voltages = [72, 60, 48]
    private static let capacityTable = [
        20_000, 10_500, 18_000, 36_000, 10_500, 26_000, 14_000, 38_000,
        13_000, 22_000, 39_000, 45_000, 46_000, 55_000, 52_000, 18_000
    ]

    let raw: UInt8
    let voltage: Int
    let capacityMAh: Int

    init?(raw: UInt8) {
        self.raw = raw
        let code = Int(raw & 0x0F)
        guard Self.voltages.indices.contains(code) else { return nil }
        voltage = Self.voltages[code]
        capacityMAh = raw == 0x52 ? 24_500 : Self.capacityTable[Int(raw >> 4)]
    }

    // 10.5 和 18 Ah 各有两个编码。选择器只列一次，恢复必须保留备份的原始编码。
    static func options(voltage: Int) -> [BfgProfile] {
        guard let code = voltages.firstIndex(of: voltage) else { return [] }
        var seen = Set<Int>()
        return (0...15).compactMap { index -> BfgProfile? in
            guard let profile = BfgProfile(raw: UInt8(index << 4 | code)),
                  seen.insert(profile.capacityMAh).inserted else { return nil }
            return profile
        }.sorted { $0.capacityMAh < $1.capacityMAh }
    }

    var capacityLabel: String {
        String(format: "%.1f Ah", Double(capacityMAh) / 1000)
    }

    var label: String {
        "\(voltage) V · \(capacityLabel)（\(String(format: "0x%02X", raw))）"
    }
}

enum BfgProfileProtocol {
    // 主界面按两字节请求，计量模块可能只返回档位字节。
    static let readRequest = Data([0x5A, 0xA5, 1, 0x3E, 0x10, 1, 0, 2])

    static func writeRequest(_ profile: BfgProfile) -> Data {
        Data([0x5A, 0xA5, 1, 0x3E, 0x10, 2, 0, profile.raw])
    }

    private static func isReply(_ frame: Data, command: Int) -> Bool {
        frame.count >= 7 && frame.starts(with: [0x5A, 0xA5]) && frame.u8(2) == frame.count - 7
            && frame.u8(3) == 0x10 && frame.u8(4) == 0x3E
            && frame.u8(5) == command && frame.u8(6) == 0
    }

    static func matchesRead(_ frame: Data) -> Bool {
        (8...9).contains(frame.count) && isReply(frame, command: 4)
    }

    static func matchesWrite(_ frame: Data) -> Bool {
        isReply(frame, command: 5)
    }

    static func decode(_ frame: Data) throws -> BfgProfile {
        guard matchesRead(frame), let profile = BfgProfile(raw: UInt8(frame.u8(7))) else {
            throw BLEError.message("计量模块返回了无法识别的电池档位。请核对车辆是否支持。")
        }
        return profile
    }
}
