import Foundation

/// 仅处理常规寄存器读写。认证、固件传输和电池档位设置沿用各自的操作流程。
struct DiagnosticFrame {
    let bytes: Data
    var isWrite: Bool { bytes.u8(5) == 2 }
    var address: String { String(format: "模块 %02X · 寄存器 %02X", bytes.u8(4), bytes.u8(6)) }

    static func read(module: UInt8, index: String) throws -> Self {
        let value = index.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...2).contains(value.count), value.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let i = UInt8(value, radix: 16) else {
            throw BLEError.message("寄存器索引应在 00 到 FF 之间。")
        }
        return try DiagnosticFrame(Data([0x5A, 0xA5, 1, 0x3E, module, 1, i, 2]))
    }

    init(hex: String) throws {
        let compact = hex.filter { !$0.isWhitespace }
        guard (16...524).contains(compact.count), compact.count.isMultiple(of: 2),
              compact.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw BLEError.message("请按完整字节输入十六进制数据，可用空格分隔。")
        }
        try self.init(Hex.data(compact))
    }

    private init(_ data: Data) throws {
        guard data.starts(with: [0x5A, 0xA5]), data.u8(2) + 7 == data.count,
              data.u8(3) == 0x3E, [0x01, 0x10, 0x04].contains(data.u8(4)) else {
            throw BLEError.message("请核对帧头、长度和目标模块。")
        }
        switch data.u8(5) {
        case 1:
            guard data.count == 8, data.u8(7) > 0 else { throw BLEError.message("读取帧须指定读取长度。") }
        case 2:
            guard data.u8(4) != 0x10 || data.u8(6) != 0 else {
                throw BLEError.message("请在「电池容量」中设置档位，以便备份和回读。")
            }
            guard (1...2).contains(data.u8(2)) else { throw BLEError.message("仅支持单个寄存器写入。") }
        default:
            throw BLEError.message("调试台仅支持寄存器读取和写入。")
        }
        bytes = data
    }

    func matches(_ reply: Data) -> Bool {
        reply.count >= 7 && reply.starts(with: [0x5A, 0xA5]) && reply.u8(2) + 7 == reply.count
            && reply.u8(3) == bytes.u8(4) && reply.u8(4) == bytes.u8(3)
            && reply.u8(5) == bytes.u8(5) + 3
            && (reply.u8(6) == bytes.u8(6) || (isWrite && reply.u8(6) == 0))
            && (isWrite || (1...bytes.u8(7)).contains(reply.u8(2)))
    }
}
