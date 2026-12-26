import Foundation

extension NTMFile {
    /// Describes the original file, never the capabilities of a connected receiver.
    /// Old cockpit-only receivers and motion receivers share the MKT2 wire format.
    struct Scenes: Equatable {
        let boot: Bool
        let charge: Bool
        // The new firmware recognizes this exact R7 revision and supplies
        // its own charging screen. Never infer this from the slug alone.
        let bmwCharge: Bool

        init(_ bytes: Data) {
            let flags = bytes.u32le(24)
            let count = bytes.u16le(114), directory = Int(bytes.u32le(116))
            let ops = Int(bytes.u32le(120)), total = Int(bytes.u32le(124))
            func containsProgram(_ id: Int) -> Bool {
                guard (1...16).contains(count), directory >= 128, directory <= bytes.count - count * 8,
                      (1...65535).contains(total), ops >= 128, ops <= bytes.count - total * 16 else { return false }
                var found = false
                for index in 0..<count {
                    let entry = directory + index * 8
                    guard bytes.u16le(entry) == id else { continue }
                    let start = bytes.u16le(entry + 2), length = bytes.u16le(entry + 4)
                    guard !found, (1...16384).contains(length), start + length <= total else { return false }
                    found = true
                }
                return found
            }
            boot = flags & 1 != 0 && containsProgram(0)
            charge = flags & 128 != 0 && containsProgram(8)
            bmwCharge = bytes.count == 734_208 &&
                sha256Hex(bytes) == "4423f51814ed35e168153b7ddaf696943da15788ed7dc702f45ec567e18dffcd"
        }

        var description: String {
            var names = ["主仪表"]
            if boot { names.append("开机动画") }
            if charge { names.append("充电画面") }
            return names.joined(separator: " · ")
        }
    }

    var scenes: Scenes { Scenes(data) }

    /// Only these exact revisions depend on the new renderer. File names and
    /// community metadata can change independently of the actual program.
    static let market2Digests: Set<String> = [
        "6bfce2b6486d51de5bfbf761a129de78b257e4d16bc8621b65090e365d2e3868", // xiaomi_os
        "6c7fb59516074534d0b3b14eaca3068e937c5e8960c2eaea07be3344538711ac", // event_horizon
        "1ce1e802e5daa19d5df0bfbd476d4227a0d5798b4eba1dee0f82da47b3bfb6bb", // crimson_glitch
        "e31530c459e474f3ba395fb63f288000fc1b29cf418f583811457212115b0354", // chuunibyou_r30
        "51709bffe665ec2089e5b1d57e1b1e204f9c1992942534668703e595cf6464a1", // asuka_eva02
        "920cd1792ed277a1c9d0381baa3d32d9495a3c952c91e095a2b964e8226961a2", // asuka_ignition
        "c559ef74cf57e74aed892e55b084d9abd3b4ed1b32246256cb3c0d707cd051af", // rei_redsea_v41
        "0c99ad4e28f1fc13a24c490a4e5d29fbc3b6890e9a62903356a6f277ec361d2e", // horizon_os21_src
        "3371eafc74b3a6b0f22fdf2b818d89f0137cadb74936a126938b0b3bcb4ce1da", // redeye
        "fd9b581711e8310d332a0d23adec082e0036a94a389a403319e97e1c02dc73ca", // ultrazero
    ]
    var requiresMarket2: Bool { Self.market2Digests.contains(sha256Hex(data)) }
    static let market2Reason = "该主题需要 MKT2 商店八槽版。请核对仪表接收端版本，未发送主题。"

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
