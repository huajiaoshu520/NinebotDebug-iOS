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

/// Jun28-CncU/NinebotDebug-iOS 222c782、02aef32 的扩展读数。不同板卡可使用相同寄存器号。
enum BfgRegister: CaseIterable {
    case soc, capacity, packVoltage, meterVersion, dashVersion, colorVersion, centreVersion

    private var address: (board: UInt8, index: UInt8) {
        switch self {
        case .soc: return (0x10, 0x02)
        case .capacity: return (0x10, 0x1C)
        case .packVoltage: return (0x01, 0xB1)
        case .meterVersion: return (0x01, 0x3D)
        case .dashVersion: return (0x01, 0x1A)
        case .colorVersion: return (0x01, 0xD1)
        case .centreVersion: return (0x09, 0x02)
        }
    }

    var timeout: TimeInterval {
        self == .colorVersion || self == .centreVersion ? 3 : 4
    }

    var request: Data {
        Data([0x5A, 0xA5, 1, 0x3E, address.board, 1, address.index, self == .soc ? 1 : 2])
    }

    func value(in reply: Data) -> Int? {
        let length = reply.count - 7
        guard length == 2 || (self == .soc && length == 1),
              reply.starts(with: [0x5A, 0xA5, UInt8(length), address.board, 0x3E, 4, address.index])
        else { return nil }
        return self == .soc ? reply.u8(7) : reply.u16le(7)
    }
}

struct BfgReadings: Equatable {
    enum Mode: String {
        case standard = "标准完整回读"
        case compatible = "兼容模式"
        case unknown = "未验证通信组合"
    }

    var values: [BfgRegister: Int] = [:]

    var soc: Int? {
        guard let value = values[.soc], (0...100).contains(value) else { return nil }
        return value
    }

    func mode(for profile: BfgProfile?) -> Mode {
        guard let profile, soc != nil else { return .unknown }
        return values[.capacity] == profile.capacityMAh ? .standard : .compatible
    }

    func version(_ register: BfgRegister) -> String {
        guard let raw = values[register] else { return "未知" }
        return "\((raw >> 8) & 15).\((raw >> 4) & 15).\(raw & 15)"
    }
}
