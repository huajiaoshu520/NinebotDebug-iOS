import Foundation

enum FirmwareWriteBattery {
    static let cutoff = 10
    // The stock DIS exposes the vehicle battery percentage as the first byte of this field.
    static let register = 0xB5

    enum CheckError: LocalizedError, Equatable {
        case tooLow(Int)
        case unavailable

        var title: String {
            switch self {
            case .tooLow: return "车辆电量不足"
            case .unavailable: return "无法确认车辆电量"
            }
        }

        var errorDescription: String? {
            switch self {
            case .tooLow(let percent):
                return "当前车辆电量为 \(percent)%。请充电至高于 \(FirmwareWriteBattery.cutoff)% 后再写入固件。"
            case .unavailable:
                return "未能读取有效的车辆电量，已阻止固件写入。请保持车辆蓝牙连接并重新认证后重试。"
            }
        }
    }

    static func matchesReply(_ frame: Data, board: Int, destination: Int, command: Int) -> Bool {
        frame.count >= 7 && frame.starts(with: [0x5A, 0xA5])
            && frame.u8(3) == board && frame.u8(4) == destination
            && frame.u8(5) == command && frame.u8(6) == register
    }

    static func percentage(from reply: Data) -> Int? {
        let length = reply.count - 7
        guard (1...2).contains(length), reply.u8(2) == length else { return nil }
        let percent = reply.u8(7)
        return percent <= 100 ? percent : nil
    }

    static func checkedPercentage(_ percent: Int?) throws -> Int {
        guard let percent, (0...100).contains(percent) else { throw CheckError.unavailable }
        guard percent > cutoff else { throw CheckError.tooLow(percent) }
        return percent
    }
}
