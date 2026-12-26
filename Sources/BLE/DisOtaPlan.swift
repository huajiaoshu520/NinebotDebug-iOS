import Foundation

/// 只规划 DIS 传输分包。BEGIN 和 CRC 始终使用未补齐的原始固件。
struct DisOtaPlan {
    private static let standardLength = 128
    private static let fastLength = 224
    private static let sectorSize = 4096

    let locked: Bool
    let fast: Bool
    private let firmware: Data
    private let ranges: [Range<Int>]

    var packetCount: Int { ranges.count }
    var mode: String {
        if locked { return "128B 标准模式（F90M 兼容锁定）" }
        return fast ? "224B 扇区对齐模式" : "128B 标准模式"
    }

    /// payloadLimit 已扣除协议开销。只有无应答写入的限额代表单个 ATT 包容量。
    init?(firmware: Data, profile: FirmwareProfile, serial: String?, payloadLimit: Int, withoutResponse: Bool) {
        guard !firmware.isEmpty, payloadLimit >= Self.standardLength else { return nil }
        self.firmware = firmware
        // F90M 要求每 1024 字节都有分包边界。手选共用方案或车辆身份匹配均锁定。
        locked = profile == .f90m || VehicleModelCatalog.isF90mSerial(serial)
        fast = !locked && withoutResponse && payloadLimit >= Self.fastLength
        let limit = fast ? Self.fastLength : Self.standardLength
        var ranges: [Range<Int>] = []
        var offset = 0
        while offset < firmware.count {
            let sectorRemaining = Self.sectorSize - offset % Self.sectorSize
            let length = min(limit, sectorRemaining, firmware.count - offset)
            ranges.append(offset..<(offset + length))
            offset += length
        }
        self.ranges = ranges
    }

    func acknowledgedBytes(_ count: Int) -> Int {
        guard count > 0, !ranges.isEmpty else { return 0 }
        return ranges[min(count, ranges.count) - 1].upperBound
    }

    func packet(_ index: Int) -> Data {
        let range = ranges[index]
        var chunk = firmware.slice(range.lowerBound, range.upperBound)
        if !fast, chunk.count < Self.standardLength {
            chunk.append(Data(repeating: 0, count: Self.standardLength - chunk.count))
        }
        return chunk
    }
}
