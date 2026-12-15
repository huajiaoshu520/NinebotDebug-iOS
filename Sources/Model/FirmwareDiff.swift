import Foundation

/// 直接对比内置的明文固件，逐字节说明各变体到底改了什么。
enum FirmwareDiff {

    struct Sample: Identifiable {
        let id = UUID()
        let offset: Int
        let baseHex: String
        let variantHex: String
    }

    struct Comparison: Identifiable {
        let id = UUID()
        let title: String
        let baseName: String
        let variantName: String
        let summary: String
        let runs: [ClosedRange<Int>]
        let samples: [Sample]
        let failed: Bool
    }

    static func compareAll(profile: FirmwareProfile) -> [Comparison] {
        guard let baseAsset = FirmwareCatalog.stock(for: profile) else {
            return [Comparison(title: "无法对比固件", baseName: "", variantName: "",
                               summary: "此方案暂无原厂包", runs: [], samples: [], failed: true)]
        }
        guard case .plainDIS = baseAsset.storage else {
            return [Comparison(title: "无法对比固件", baseName: baseAsset.fileName, variantName: "",
                               summary: "原厂包未通过封装校验，无法对比明文", runs: [], samples: [], failed: true)]
        }
        guard let base = FirmwareCatalog.readBundled(baseAsset.bundledFileName) else {
            return [Comparison(title: "无法读取基线", baseName: "", variantName: "",
                               summary: "内置固件缺失", runs: [], samples: [], failed: true)]
        }

        var variants: [(String, FirmwareAsset)] = []
        if let speed = FirmwareCatalog.speed(for: profile), speed.fileName != baseAsset.fileName {
            let title = profile.manualFirmwareWriteNote == nil ? "显示解锁" : speed.label
            variants.append((title, speed))
        }
        if let v = FirmwareCatalog.voltage(for: profile, stock: true) { variants.append(("原厂 + 时间电压", v)) }
        if let v = FirmwareCatalog.voltage(for: profile, stock: false) { variants.append(("显示解锁 + 时间电压", v)) }
        if let v = FirmwareCatalog.rescue(for: profile) { variants.append(("救砖包", v)) }
        if let v = FirmwareCatalog.tft(for: profile) { variants.append(("TFT", v)) }

        var results: [Comparison] = []
        for (title, asset) in variants {
            guard case .plainDIS = asset.storage else {
                let message = asset.storage == .encryptedTFT
                    ? "TFT 和 DIS 属于不同板卡，无法逐字节比较。"
                    : "此固件仅供核对哈希。"
                results.append(Comparison(title: title, baseName: baseAsset.fileName, variantName: asset.fileName,
                                          summary: message, runs: [], samples: [], failed: false))
                continue
            }
            guard let variant = FirmwareCatalog.readBundled(asset.bundledFileName) else {
                results.append(Comparison(title: title, baseName: baseAsset.fileName, variantName: asset.fileName,
                                          summary: "文件缺失", runs: [], samples: [], failed: true))
                continue
            }
            results.append(diff(title: title, baseName: baseAsset.fileName, variantName: asset.fileName,
                                base: base, variant: variant))
        }
        return results
    }

    private static func diff(title: String, baseName: String, variantName: String,
                             base: Data, variant: Data) -> Comparison {
        let a = [UInt8](base)
        let b = [UInt8](variant)
        guard a.count == b.count else {
            return Comparison(
                title: title, baseName: baseName, variantName: variantName,
                summary: "尺寸不同：\(a.count) B vs \(b.count) B（不同板型或容器，不能逐字节比较）",
                runs: [], samples: [], failed: false
            )
        }

        var runs: [ClosedRange<Int>] = []
        var start = -1
        var last = -1
        var count = 0
        for i in 0..<a.count where a[i] != b[i] {
            count += 1
            if start < 0 {
                start = i
            } else if i - last > 16 {
                runs.append(start...last)
                start = i
            }
            last = i
        }
        if start >= 0 { runs.append(start...last) }

        let samples = runs.prefix(3).map { range -> Sample in
            let from = max(0, range.lowerBound - 6)
            let to = min(a.count - 1, range.upperBound + 6)
            let baseHex = a[from...to].map { String(format: "%02X", $0) }.joined(separator: " ")
            let variantHex = b[from...to].map { String(format: "%02X", $0) }.joined(separator: " ")
            return Sample(offset: from, baseHex: baseHex, variantHex: variantHex)
        }

        let summary = count == 0
            ? "与基线完全一致"
            : "\(count) 字节不同，\(runs.count) 段" + (runs.isEmpty ? "" : "：" + runs.prefix(4).map { String(format: "0x%05X–0x%05X", $0.lowerBound, $0.upperBound) }.joined(separator: "、"))

        return Comparison(title: title, baseName: baseName, variantName: variantName,
                          summary: summary, runs: runs, samples: Array(samples), failed: false)
    }
}
