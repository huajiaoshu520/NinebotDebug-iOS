import Foundation

extension NTMFile {
    // In the MKT1 bench test this exact file did not establish a readable speed.
    // A matching name alone is not enough to reject a different revision.
    static let previewOnlyDigest = "6bfce2b6486d51de5bfbf761a129de78b257e4d16bc8621b65090e365d2e3868"
    var previewOnly: Bool { data.count == 868600 && sha256Hex(data) == Self.previewOnlyDigest }
    static let previewOnlyReason = "此版本的启动画面无法确认车速显示，仅支持手机预览。"

    /// 仅预判 Manual8 在提交时一定会拒绝的主表指令。nil 不代表已通过仪表试绘。
    var manual8Incompatibility: String? { Self.manual8Incompatibility(in: data) }

    static func manual8Incompatibility(in bytes: Data) -> String? {
        // NTM1 的外层格式、长度和 CRC 已由 NTMFile 检查。这里只读程序目录和指令表。
        guard bytes.count >= 128 else { return nil }
        let programCount = bytes.u16le(114)
        let programs = Int(bytes.u32le(116))
        let ops = Int(bytes.u32le(120))
        let opCount = Int(bytes.u32le(124))
        guard (1...16).contains(programCount), programs >= 128, programs <= bytes.count - programCount * 8,
              (1...65535).contains(opCount), ops >= 128, ops <= bytes.count - opCount * 16 else { return nil }

        // engine.h 的 valid() 仅限制 ID 1 的长度。开机动画等程序可以包含其他指令。
        for i in 0..<programCount {
            let entry = programs + i * 8
            guard bytes.u16le(entry) == 1 else { continue }
            let start = bytes.u16le(entry + 2), count = bytes.u16le(entry + 4)
            guard count > 0, start + count <= opCount else { return nil }
            guard count <= 4096 else {
                return "主题主表有 \(count) 条指令，超过 Manual8 八槽版的 4096 条上限。请选用兼容主题。"
            }
            // 三款 Manual8 接收端的 check() 允许相同指令。指令 10 只支持 iD6 R7 的两路指针。
            let isID6 = bytes.dropFirst(28).starts(with: "bmw_id6_full\0".utf8)
            for index in start..<(start + count) {
                let offset = ops + index * 16
                let opcode = bytes.u8(offset)
                switch opcode {
                case 0...9, 13...17, 19, 20, 26, 27, 31, 32, 34, 35, 38:
                    continue
                case 10:
                    let channel = (bytes.u8(offset + 1), bytes.u8(offset + 2), bytes.u8(offset + 3))
                    guard isID6, channel == (0, 2, 62) || channel == (1, 55, 63) else {
                        return "Manual8 八槽版不支持此主题的平滑指针指令（10）。请选用兼容主题。"
                    }
                default:
                    return "Manual8 八槽版不支持此主题的主表指令 \(opcode)。请选用兼容主题。"
                }
            }
            break
        }
        return nil
    }
}
