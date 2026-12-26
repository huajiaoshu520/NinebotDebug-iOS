import Foundation

struct PostFlashStatus: Equatable {
    enum Outcome { case pending, match, mismatch, unverified }

    let outcome: Outcome
    let message: String
    var pending: Bool { outcome == .pending }
}

/// 只构造两字节的版本读取。TFT 直读顺序来自 MiOSFlasher VehicleSession.probeVersions。
/// DIS 版本及经 DIS 转报的彩屏版本复用本项目已有的 BfgRegister。
enum PostFlashProbe {
    case tft, alternateTft, reportedTft, dis

    var request: Data {
        switch self {
        case .tft, .alternateTft:
            return Data([0x5A, 0xA5, 1, 0x3E, 0x23, 1, self == .tft ? 1 : 0x1A, 2])
        case .reportedTft: return BfgRegister.colorVersion.request
        case .dis: return BfgRegister.dashVersion.request
        }
    }

    func version(in reply: Data) -> Int? {
        let raw: Int?
        switch self {
        case .tft, .alternateTft:
            guard reply.count == 9,
                  reply.starts(with: [0x5A, 0xA5, 2, 0x23, 0x3E, 4, self == .tft ? 1 : 0x1A])
            else { return nil }
            raw = reply.u16le(7)
        case .reportedTft: raw = BfgRegister.colorVersion.value(in: reply)
        case .dis: raw = BfgRegister.dashVersion.value(in: reply)
        }
        guard let raw, raw != 0, raw != 0xFFFF else { return nil }
        return raw
    }
}

struct PostFlashTarget {
    let isTFT: Bool
    let expected: Int?

    var board: String { isTFT ? "TFT" : "DIS" }
    var probes: [PostFlashProbe] { isTFT ? [.tft, .alternateTft, .reportedTft] : [.dis] }

    init(kind: WriteKind, profile: FirmwareProfile) {
        isTFT = kind.isTFT
        // 不从导入文件名、车型或主题修订号推断自定义固件版本。
        guard let asset = kind.bundledAsset(for: profile) else {
            expected = nil
            return
        }
        if isTFT {
            // 同版本的八槽功能不能由原厂版本号证明，提示在仪表端核对。
            guard !FirmwareCatalog.market8Assets.contains(where: { $0.sha256 == asset.sha256 }) else {
                expected = nil
                return
            }
            switch asset.tftVersion {
            case "341": expected = 341
            case "342": expected = 342
            case "607", "2.5.15": expected = 0x025F
            case "2.6.2": expected = 0x0262
            // 2.5.17 的末段超出 4 位，不能截断为 2.5.1 或进位为 2.6.1。
            default: expected = nil
            }
            return
        }
        // 来源为 FirmwareCatalog 内置载荷的基础版本。没有明确对应关系时仅报告读数。
        switch profile {
        case .mzmix2024, .untested: expected = 601
        case .mmax2: expected = 0x0641
        case .mzmax2025, .mzmix25: expected = 0x0315
        case .fz3_110: expected = 0x0E1B
        case .cz90: expected = 1323
        case .f2z110: expected = 865
        case .f2z110max: expected = 2401
        case .f90m: expected = 0x025B
        case .vzmix: expected = 0x0327
        case .mz1_30: expected = 0x0204
        // NZMIX 的文件名 v314 和说明 1.3.14 不一致。其他包没有明确的寄存器版本。
        case .nzmix, .fz330, .mz3_30, .mmax110mk2: expected = nil
        }
    }

    static func formatted(_ raw: Int) -> String {
        let hex = String(format: "0x%04X", raw)
        guard raw <= 0x0FFF else { return hex }
        return "\(BfgReadings(values: [.dashVersion: raw]).version(.dashVersion))（\(hex)）"
    }

    func result(raw: Int, probe: PostFlashProbe) -> PostFlashStatus {
        let observed = "\(board) \(Self.formatted(raw))"
        guard probes.contains(probe), raw > 0, raw < 0xFFFF else {
            return .init(outcome: .unverified, message: "未读到有效的 \(board) 版本，请手动核对。")
        }
        // DIS 中的转报值可能尚未刷新，不能用来证明彩屏完成了本次更新。
        if probe == .reportedTft {
            return .init(outcome: .unverified, message: "彩屏未直接应答。仪表报告 \(observed)，请手动核对。")
        }
        guard let expected else {
            return .init(outcome: .unverified, message: "已回读 \(observed)。此固件没有可比对的版本号，请手动核对。")
        }
        guard raw == expected else {
            return .init(outcome: .mismatch, message: "版本不符。回读 \(observed)，预期 \(Self.formatted(expected))。请核对所选固件。")
        }
        return .init(outcome: .match, message: "\(observed) 与预期相符。同版本修改内容仍需手动确认。")
    }
}

/// 未断开的原会话仍可读取。若已断开，仅接纳由本次核对发起、身份相同的新连接。
struct PostFlashSession {
    let original: VehicleSession
    private(set) var expected: VehicleSession

    init(original: VehicleSession) {
        self.original = original
        expected = original
    }

    mutating func acceptReconnect(_ candidate: VehicleSession) -> Bool {
        guard expected == original, candidate.generation != original.generation,
              candidate.deviceID == original.deviceID, candidate.serial == original.serial else { return false }
        expected = candidate
        return true
    }
}
