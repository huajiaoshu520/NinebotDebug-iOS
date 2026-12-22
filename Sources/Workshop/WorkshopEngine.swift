import Foundation
import CoreGraphics

enum WorkshopError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

struct WorkshopResult {
    let data: Data
    let name: String
    let info: String
}

/// 明文来源（App 里由 FirmwareCatalog 提供；测试里由文件提供）
struct WorkshopSources {
    let stockPlain: () throws -> [UInt8]
    let asukaMenuPlain: () throws -> [UInt8]
    let chirenPlain: () throws -> [UInt8]
    let customEva01Plain: () throws -> [UInt8]
    let customGreenPlain: () throws -> [UInt8]
}

final class WorkshopEngine {
    private let branches: [String: Any]
    private let overlay: [UInt8]

    // MARK: 初始化

    static func bundled() throws -> WorkshopEngine {
        guard let p = Bundle.main.url(forResource: "ws-patches", withExtension: "json", subdirectory: "Workshop"),
              let o = Bundle.main.url(forResource: "mzmix24_unit02_overlay_raw", withExtension: "bin", subdirectory: "Workshop")
        else { throw WorkshopError.message("工坊资源缺失（ws-patches.json / overlay）") }
        return try WorkshopEngine(patchesJSON: try Data(contentsOf: p),
                                  overlay: [UInt8](try Data(contentsOf: o)))
    }

    /// 测试用：直接从目录读
    static func fromDirectory(_ dir: URL) throws -> WorkshopEngine {
        let p = try Data(contentsOf: dir.appendingPathComponent("ws-patches.json"))
        let o = [UInt8](try Data(contentsOf: dir.appendingPathComponent("mzmix24_unit02_overlay_raw.bin")))
        return try WorkshopEngine(patchesJSON: p, overlay: o)
    }

    init(patchesJSON: Data, overlay: [UInt8]) throws {
        // 这些文件按上游固定版本配套。先锁定两份原始资源，再解析或应用补丁。
        guard patchesJSON.count == 111_603,
              sha256Hex(patchesJSON) == "185f5b1861c8e3411ed07c4a3c08068298459847311af92e5bb09681e86c763c",
              overlay.count == 268_942,
              sha256Hex(Data(overlay)) == "8166b255350c491013024c6104fa0fe2c1e369f386a4b2473ad7d7a525241722" else {
            throw WorkshopError.message("工坊资源大小或 SHA-256 校验失败，已停止生成。")
        }
        guard let obj = try JSONSerialization.jsonObject(with: patchesJSON) as? [String: Any],
              let b = obj["branches"] as? [String: Any] else {
            throw WorkshopError.message("补丁表解析失败")
        }
        self.branches = b
        self.overlay = overlay
    }

    // MARK: 生成与默认壁纸

    private static let wallOffset = 0x16B940

    func generate(_ requested: WorkshopOptions, sources: WorkshopSources) throws -> WorkshopResult {
        guard (0...100).contains(requested.opacity), (-1...1).contains(requested.voltCorr),
              (0.5...3).contains(requested.wallScale),
              (-120...120).contains(requested.offX), (-120...120).contains(requested.offY) else {
            throw WorkshopError.message("请核对底板明暗、电压修正和壁纸参数。")
        }
        let opt = requested.normalized
        var plain = try baseImage(for: opt, sources: sources)
        let wallInfo = try updateWallpaper(&plain, options: opt)
        if !opt.isTemplate { try applyLayout(&plain, options: opt) }
        let out = try finalize(&plain)
        let suffix: String
        if opt.isCustomMode {
            let names: [WorkshopTheme: String] = [.asuka: "Asuka", .eva01: "EVA01", .chiren: "Red", .green: "Green"]
            suffix = "Custom_\(names[opt.theme] ?? opt.theme.rawValue)_Menu8_NOS"
        } else {
            let kind = opt.isTemplate ? "workshop" : "mode\(opt.meter.code)_overlay"
            suffix = "\(opt.theme.rawValue)\(opt.menu ? "_Menu" : "")_\(opt.nos.rawValue)_\(kind)"
        }
        let name = "TFT_MZMIX24_\(suffix)_blueEncrypt.bin"
        var details = [opt.theme.title, opt.menu ? "含二级菜单" : "无二级菜单", opt.meter.title, opt.nos.title]
        if opt.supportsVoltage {
            details.append(String(format: "电压修正 %+.2f V", Double(voltCorrCV(opt.voltCorr)) / 100))
        }
        details.append(wallInfo)
        details.append("\(out.count) 字节，SHA-256 \(sha256Hex(out).prefix(16))…，回读校验通过")
        return WorkshopResult(data: out, name: name, info: details.joined(separator: " · "))
    }

    private func baseImage(for opt: WorkshopOptions, sources: WorkshopSources) throws -> [UInt8] {
        if !opt.isTemplate {
            var stock = try sources.stockPlain()
            guard stock.count == 1_791_276,
                  sha256Hex(Data(stock)) == "eb809308aa043a356abac550c10ca100f64c8b3a29fe4d31fd1ba040aa735abf" else {
                throw WorkshopError.message("原厂 TFT v341 底包不匹配，已停止生成。")
            }
            try applyOverlay(&stock)
            return stock
        }
        let plain: [UInt8]
        switch opt.theme {
        case .asuka: plain = try sources.asukaMenuPlain()
        case .eva01: plain = try sources.customEva01Plain()
        case .chiren: plain = try sources.chirenPlain()
        case .green: plain = try sources.customGreenPlain()
        default: throw WorkshopError.message("该主题没有 Menu8 模板。")
        }
        guard plain.count == 1_813_732, plain.starts(with: "RAW4TFT".utf8) else {
            throw WorkshopError.message("工坊模板格式不匹配。")
        }
        try FirmwareCatalog.validateWorkshopImage(Data(plain))
        return plain
    }

    static func defaultWallpaper(for options: WorkshopOptions) throws -> CGImage {
        let engine = try bundled()
        let opt = options.normalized
        var plain = try engine.baseImage(for: opt, sources: .bundled())
        var original = opt
        original.wallpaper = nil
        _ = try engine.updateWallpaper(&plain, options: original)
        let pixels = try FirmwareCatalog.validateWorkshopWallpaper(Data(plain))
        let size = engine.readU32(plain, wallOffset + 8)
        let w = Int(size & 0xffff), h = Int(size >> 16)
        var rgba = [UInt8]()
        rgba.reserveCapacity(w * h * 4)
        for i in stride(from: 0, to: pixels.count, by: 2) {
            let rgb = Int(pixels[i]) | (Int(pixels[i + 1]) << 8)
            rgba.append(UInt8((rgb >> 11) * 255 / 31))
            rgba.append(UInt8(((rgb >> 5) & 63) * 255 / 63))
            rgba.append(UInt8((rgb & 31) * 255 / 31))
            rgba.append(255)
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw WorkshopError.message("无法预览默认壁纸。")
        }
        return image
    }

    // 先解出原图，避免后续布局覆盖图尾。所有容量都从压缩数据首字节计算，扣除 48 字节图片头。
    private func updateWallpaper(_ plain: inout [UInt8], options opt: WorkshopOptions) throws -> String {
        let offset = Self.wallOffset
        let source = Data(plain)
        let oldLength = Int(source.u32le(offset + 28))
        let original = try FirmwareCatalog.validateWorkshopWallpaper(source)
        let reservedStart = opt.meter == .drain ? 1_511_424 : 1_519_562
        let capacity = opt.isTemplate ? oldLength : reservedStart - (offset + 48)
        if opt.wallpaper == nil && oldLength <= capacity { return "保留默认壁纸" }

        let raw: [UInt8], width: Int, height: Int
        if let image = opt.wallpaper {
            (width, height) = opt.wallSize
            let rect = (w: opt.isTemplate ? 236 : width, h: height)
            raw = try rgb565(image: image, w: width, h: height, wallRect: rect, opt: opt)
        } else {
            width = source.u16le(offset + 8)
            height = source.u16le(offset + 10)
            raw = original
        }
        // RGB565 每通道最多 6 位。先无损重压，再按上游顺序逐步减少色阶。
        for bits in stride(from: 6, through: 1, by: -1) {
            let pixels = quantize(raw, bits: bits)
            let compressed = lzoEncode(pixels)
            guard compressed.count <= capacity else { continue }
            let decoded = lzoDecodeCount(compressed)
            guard decoded.m1 == 0, decoded.flr == 0, decoded.data == pixels else {
                throw WorkshopError.message("壁纸压缩自检失败，已停止生成。")
            }
            let lzpi = packLzpi(header: Array(plain[offset..<(offset + 48)]), raw: pixels, w: width, h: height, comp: compressed)
            let end = offset + 48 + max(oldLength, compressed.count)
            guard end <= plain.count else { throw WorkshopError.message("工坊壁纸超出资源范围。") }
            plain.replaceSubrange(offset..<(offset + lzpi.count), with: lzpi)
            for i in (offset + lzpi.count)..<end { plain[i] = 0 }
            let title = opt.wallpaper == nil ? "默认壁纸重压" : "自选壁纸"
            return "\(title) \(width)×\(height)，\(compressed.count) B，\(bits) 位色阶"
        }
        throw WorkshopError.message("壁纸压缩后仍超过 \(capacity) 字节，请换一张更简单的图片。")
    }

    private func quantize(_ raw: [UInt8], bits: Int) -> [UInt8] {
        if bits >= 6 { return raw }
        let rb = (31 >> (5 - bits)) << (5 - bits)
        let g = (63 >> (6 - bits)) << (6 - bits)
        let mask = rb | (g << 5) | (rb << 11)
        var output = raw
        for i in stride(from: 0, to: raw.count, by: 2) {
            output[i] &= UInt8(truncatingIfNeeded: mask)
            output[i + 1] &= UInt8(mask >> 8)
        }
        return output
    }

    // MARK: v341 主题布局

    private func applyLayout(_ plain: inout [UInt8], options opt: WorkshopOptions) throws {
        let mode = opt.meter.code
        guard let nb = branches["nosMode_applyNosMode"] as? [String: Any] else {
            throw WorkshopError.message("补丁表缺少 nosMode_applyNosMode")
        }
        let blKey = mode == 0 ? "mode0" : "mode_nonzero_common"
        if let blk = nb[blKey] as? [String: Any], let bl = blk["bl"] as? [[String: Any]] {
            try applyPatchList(&plain, bl, "NOS 模式")
        } else {
            throw WorkshopError.message("补丁表缺少 NOS 块 \(blKey)")
        }
        if mode != 0 {
            let mbKey = mode == 2 ? "mode2" : "mode1_and_any_nonzero_except2"
            guard let mb = nb[mbKey] as? [String: Any],
                  let hex = mb["blob_hex"] as? String, let off = mb["blob_offset"] as? Int else {
                throw WorkshopError.message("仪表模式资源缺失。")
            }
            let blob = try checkedHex(hex)
            guard off >= 0, off + blob.count <= plain.count else { throw WorkshopError.message("仪表模式资源越界。") }
            plain.replaceSubrange(off..<(off + blob.count), with: blob)
            if mode == 1 {
                guard let extra = mb["extra_mode1_only"] as? [String: Any] else {
                    throw WorkshopError.message("蓄能喷射资源缺失。")
                }
                try applyPatchList(&plain, [extra], "蓄能喷射")
            }
        }
        if mode == 1 {
            guard let a = branches["applyMz24Layout_fill_array_data"] as? [String: Any],
                  let entries = a["entries"] as? [[String: Any]], entries.count == 124 else {
                throw WorkshopError.message("仪表布局资源不完整。")
            }
            try applyPatchList(&plain, entries, "左屏布局")
            try applyVoltDefault(&plain, cv: voltCorrCV(opt.voltCorr))
        }
        if opt.supportsOpacity {
            let glass = opt.theme == .glass ? "Glass0" : "Glass2"
            let key = glass + "_berserk" + (glass == "Glass2" ? "T" : "F") + "_hideF"
            if let gb = branches["glass_berserk_hide"] as? [String: Any],
               let g = gb[key] as? [String: Any], let patches = g["patches"] as? [[String: Any]] {
                try applyPatchList(&plain, patches, glass)
            } else {
                throw WorkshopError.message("补丁表缺少 \(key)")
            }
            try adjustColors(&plain, options: opt)
        } else {
            // 按上游表内 combos 取实际块名，不能在找不到短名称 B_if_nosGate 时跳过。
            let silver = opt.theme == .silver
            let gate = opt.nos == .nos50
            let selection = "silver=\(silver ? "T" : "F"),nosGate=\(gate ? "T" : "F")"
            guard let layout = branches["silver_nosGate_non_glass_NbLayout"] as? [String: Any],
                  let combinations = layout["combos"] as? [String: String],
                  let command = combinations[selection],
                  let blocks = layout["blocks"] as? [String: Any] else {
                throw WorkshopError.message("工坊布局配置缺失。")
            }
            if command != "no NbLayout patches" {
                for part in command.split(separator: "+") {
                    let keys = blocks.keys.filter { $0.hasPrefix(String(part) + "_if_") }
                    guard keys.count == 1, let key = keys.first,
                          let block = blocks[key] as? [String: Any],
                          let patches = block["patches"] as? [[String: Any]], !patches.isEmpty,
                          patches.count == block["count"] as? Int else {
                        throw WorkshopError.message("工坊布局配置不完整，已停止生成。")
                    }
                    try applyPatchList(&plain, patches, key)
                }
            }
        }
        if opt.menu {
            guard opt.supportsOpacity && opt.meter == .drain && opt.nos == .power else {
                throw WorkshopError.message("所选主题布局不支持追加二级菜单。")
            }
            guard let emb = branches["embedded_NbMenu"] as? [String: Any],
                  let pre = emb["pre_patches_via_Glass0_patch"] as? [String: Any],
                  let prePatches = pre["patches"] as? [[String: Any]],
                  let app = emb["append"] as? [String: Any],
                  let extendTo = app["extend_to"] as? Int,
                  let blobHex = app["blob_hex"] as? String,
                  let blobOff = app["blob_offset"] as? Int else {
                throw WorkshopError.message("补丁表缺少 embedded_NbMenu")
            }
            try applyPatchList(&plain, prePatches, "菜单预补丁")
            let blob = try checkedHex(blobHex)
            guard extendTo >= plain.count, blobOff >= 0, blobOff + blob.count <= extendTo else {
                throw WorkshopError.message("菜单追加越界")
            }
            var ext = [UInt8](repeating: 0, count: extendTo)
            ext.replaceSubrange(0..<plain.count, with: plain)
            ext.replaceSubrange(blobOff..<(blobOff + blob.count), with: blob)
            plain = ext
        }
    }

    private func adjustColors(_ plain: inout [UInt8], options opt: WorkshopOptions) throws {
        if opt.panelBrightness == 100 { return }
        let start = Int(readU32(plain, 1_511_660)) - 0x0C028000
        let isGlass = opt.theme == .glass
        // 透明主题以七个文字项开头。普通初号机的前三个条目是底板，按文字类型遍历会直接退出。
        let count = isGlass ? 7 : 3
        guard start == (isGlass ? 1_513_800 : 1_513_892) else {
            throw WorkshopError.message("主题颜色表位置不匹配。")
        }
        for item in 0..<count {
            let p = start + item * 16
            guard plain[p] == (isGlass ? 2 : 1) else { throw WorkshopError.message("主题颜色表类型不匹配。") }
            let rgb = Int(plain[p + 6]) | (Int(plain[p + 7]) << 8)
            let value = opt.panelRGB565(rgb)
            plain[p + 6] = UInt8(value & 255)
            plain[p + 7] = UInt8(value >> 8)
        }
    }

    private func finalize(_ plain: inout [UInt8]) throws -> Data {
        try FirmwareCatalog.validateWorkshopWallpaper(Data(plain))
        let md5Length = Int(readU32(plain, 0x0C))
        guard md5Length > 0, md5Length <= plain.count - 1024 else {
            throw WorkshopError.message("固件头记录的长度异常，已停止生成。")
        }
        let md5Source = Data(plain[1024..<(1024 + md5Length)])
        let digest = [UInt8](md5(md5Source))
        plain.replaceSubrange(0x1C..<(0x1C + 16), with: digest)
        let crc = try FirmwareCatalog.workshopSampledCRC(Data(plain))
        putU32(&plain, 0x10, crc)
        try FirmwareCatalog.validateWorkshopImage(Data(plain))
        let out = NinebotTEA().encrypt(Data(plain))
        guard try NinebotTEA().decrypt(out) == Data(plain) else {
            throw WorkshopError.message("生成包 TEA 回读不一致，已中止")
        }
        return out
    }

    // MARK: 数据来源

    private func applyOverlay(_ plain: inout [UInt8]) throws {
        guard overlay.count >= 12, String(bytes: overlay[0..<4], encoding: .ascii) == "U02O" else {
            throw WorkshopError.message("overlay 签名无效")
        }
        let baseLen = Int(readU32(overlay, 4))
        let count = Int(readU32(overlay, 8))
        guard baseLen == plain.count else { throw WorkshopError.message("overlay 基线长度不匹配") }
        var p = 12
        for _ in 0..<count {
            guard p + 8 <= overlay.count else { throw WorkshopError.message("overlay 截断") }
            let off = Int(readU32(overlay, p)); let len = Int(readU32(overlay, p + 4)); p += 8
            guard off + len <= plain.count, p + len <= overlay.count else {
                throw WorkshopError.message("overlay 数据块越界")
            }
            plain.replaceSubrange(off..<(off + len), with: overlay[p..<(p + len)])
            p += len
        }
    }

    // MARK: 补丁应用

    private func applyPatchList(_ plain: inout [UInt8], _ patches: [[String: Any]], _ label: String) throws {
        for p in patches {
            guard let off = p["offset"] as? Int, off >= 0,
                  let newHex = p["new_hex"] as? String, !newHex.isEmpty, newHex.utf8.count.isMultiple(of: 2) else {
                throw WorkshopError.message("工坊补丁表条目缺失或格式不符。")
            }
            let nb = try checkedHex(newHex)
            let oldHex = (p["old_hex"] as? String) ?? (p["expected_old_hex"] as? String) ?? ""
            if !oldHex.isEmpty {
                let ob = try checkedHex(oldHex)
                for i in 0..<ob.count {
                    guard off + i < plain.count else { throw WorkshopError.message("\(label) 补丁越界 @\(off)") }
                    if plain[off + i] != ob[i] {
                        throw WorkshopError.message("主题布局与 24 Mz MIX v341 不匹配（\(label) @\(off)）")
                    }
                }
            }
            guard off >= 0, off + nb.count <= plain.count else { throw WorkshopError.message("\(label) 补丁越界 @\(off)") }
            plain.replaceSubrange(off..<(off + nb.count), with: nb)
        }
    }

    private func applyVoltDefault(_ plain: inout [UInt8], cv: Int) throws {
        let off = 1517364
        guard off + 4 <= plain.count, plain[off] == 20, plain[off + 1] == 33, plain[off + 2] == 73, plain[off + 3] == 66 else {
            throw WorkshopError.message("电压修正位置与原厂布局不匹配，已停止生成。")
        }
        plain[off] = UInt8(abs(cv))
        // 非负值保留加载常量的两个字节，仅移除后面的取负操作。
        if cv >= 0 {
            plain[off + 2] = 0
            plain[off + 3] = 0xBF
        }
    }

    private func voltCorrCV(_ v: Double) -> Int {
        Int((max(-1, min(1, v)) * 100).rounded())
    }

    private func packLzpi(header: [UInt8], raw: [UInt8], w: Int, h: Int, comp: [UInt8]) -> [UInt8] {
        // 保留模板实际的像素格式和压缩格式，只更新尺寸、长度和校验。
        var lzpi = header
        putU32(&lzpi, 8, UInt32(w) | (UInt32(h) << 16))
        putU32(&lzpi, 28, UInt32(comp.count))
        putU32(&lzpi, 32, adler32(comp))
        putU32(&lzpi, 36, UInt32(raw.count))
        putU32(&lzpi, 40, adler32(raw))
        putU32(&lzpi, 44, adler32(Array(lzpi[12..<44])))
        lzpi.append(contentsOf: comp)
        return lzpi
    }

    // MARK: 图像 → RGB565

    private func rgb565(image: CGImage, w: Int, h: Int,
                        wallRect: (w: Int, h: Int), opt: WorkshopOptions) throws -> [UInt8] {
        let srcW = CGFloat(image.width), srcH = CGFloat(image.height)
        let scale = max(CGFloat(w) / srcW, CGFloat(h) / srcH) * opt.wallScale
        let dw = srcW * scale, dh = srcH * scale
        let x = (CGFloat(w) - dw) / 2 + opt.offX * (CGFloat(w) / CGFloat(wallRect.w))
        let yTop = (CGFloat(h) - dh) / 2 + opt.offY * (CGFloat(h) / CGFloat(wallRect.h))

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        try pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw WorkshopError.message("无法创建画布")
            }
            ctx.interpolationQuality = .high
            // CG 坐标原点在左下，将顶部位置换算成底部位置
            ctx.draw(image, in: CGRect(x: x, y: CGFloat(h) - (yTop + dh), width: dw, height: dh))
            if opt.tint {
                ctx.setBlendMode(.multiply)
                ctx.setFillColor(red: 150 / 255.0, green: 60 / 255.0, blue: 60 / 255.0, alpha: 0.55)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                ctx.setBlendMode(.normal)
                ctx.setFillColor(red: 90 / 255.0, green: 8 / 255.0, blue: 8 / 255.0, alpha: 0.22)
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            }
            if opt.crosshair {
                let ac = opt.theme.accent
                ctx.setStrokeColor(red: CGFloat(ac.r), green: CGFloat(ac.g), blue: CGFloat(ac.b), alpha: 1)
                ctx.setLineWidth(max(2, CGFloat(Int((CGFloat(w) / 120).rounded()))))
                let mx = CGFloat(w) * 0.04, my = CGFloat(h) * 0.06
                let cx = CGFloat(w) * 0.16, cy = CGFloat(h) * 0.24
                ctx.beginPath()
                for (px, py, sx, sy) in [(mx, my, CGFloat(1), CGFloat(1)),
                                         (CGFloat(w) - mx, my, CGFloat(-1), CGFloat(1)),
                                         (mx, CGFloat(h) - my, CGFloat(1), CGFloat(-1)),
                                         (CGFloat(w) - mx, CGFloat(h) - my, CGFloat(-1), CGFloat(-1))] {
                    ctx.move(to: CGPoint(x: px + sx * cx, y: CGFloat(h) - py))
                    ctx.addLine(to: CGPoint(x: px, y: CGFloat(h) - py))
                    ctx.addLine(to: CGPoint(x: px, y: CGFloat(h) - (py + sy * cy)))
                }
                ctx.move(to: CGPoint(x: CGFloat(w) / 2 - CGFloat(w) * 0.07, y: CGFloat(h) / 2))
                ctx.addLine(to: CGPoint(x: CGFloat(w) / 2 + CGFloat(w) * 0.07, y: CGFloat(h) / 2))
                ctx.move(to: CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2 - CGFloat(h) * 0.13))
                ctx.addLine(to: CGPoint(x: CGFloat(w) / 2, y: CGFloat(h) / 2 + CGFloat(h) * 0.13))
                ctx.strokePath()
            }
        }

        var raw = [UInt8](repeating: 0, count: w * h * 2)
        for i in 0..<(w * h) {
            let r = pixels[i * 4]
            let g = pixels[i * 4 + 1]
            let b = pixels[i * 4 + 2]
            let v = (UInt16(r >> 3) << 11) | (UInt16(g >> 2) << 5) | UInt16(b >> 3)
            raw[i * 2] = UInt8(v & 0xFF)
            raw[i * 2 + 1] = UInt8((v >> 8) & 0xFF)
        }
        return raw
    }

    // MARK: 校验和

    func adler32(_ data: [UInt8]) -> UInt32 {
        FirmwareCatalog.workshopAdler32(data)
    }

    // MARK: LZO1X 编码（只用 M2/M3/M4 + 字面量，零 M1/FLR）

    func lzoEncode(_ src: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(src.count)
        let n = src.count

        func pushExt(_ v: Int, _ base: Int) {
            var rem = v - base
            while rem > 255 { out.append(0); rem -= 255 }
            out.append(UInt8(rem))
        }
        func emitLiteralRun(_ start: Int, _ len: Int) {
            let v = len - 3
            if v < 16 && v > 0 {
                out.append(UInt8(v))
            } else if v == 0 {
                out.append(0); out.append(0)
            } else {
                out.append(0); pushExt(v, 15)
            }
            out.append(contentsOf: src[start..<(start + len)])
        }
        func emitMatch(_ offset: Int, _ len: Int, _ trail: Int) {
            if offset <= 2048 && len <= 8 {
                out.append(UInt8((((len - 1) << 5) + (((offset - 1) & 7) << 2) + trail) & 0xFF))
                out.append(UInt8(((offset - 1) >> 3) & 0xFF))
            } else if offset <= 16384 {
                let v = len - 2
                if v <= 31 { out.append(UInt8(32 + v)) } else { out.append(32); pushExt(v, 31) }
                let u = ((offset - 1) << 2) + trail
                out.append(UInt8(u & 0xFF)); out.append(UInt8((u >> 8) & 0xFF))
            } else {
                let o = offset - 16384
                let v = len - 2
                let token = 16 + (o >= 16384 ? 8 : 0) + (v < 7 ? v : 0)
                out.append(UInt8(token))
                if v >= 7 { pushExt(v, 7) }
                let u = ((o & 16383) << 2) + trail
                out.append(UInt8(u & 0xFF)); out.append(UInt8((u >> 8) & 0xFF))
            }
        }

        let hashBits = 15, hashSize = 1 << hashBits
        var head = [Int](repeating: -1, count: hashSize)
        var prev = [Int](repeating: -1, count: n)
        func hashAt(_ i: Int) -> Int {
            let v = (UInt32(src[i]) << 16) ^ (UInt32(src[i + 1]) << 8) ^ UInt32(src[i + 2])
            return Int(((v &* 0x9E3779B1) >> (32 - hashBits)) & 0x7FFF)
        }
        func insert(_ i: Int) {
            if i + 2 < n {
                let h = hashAt(i)
                prev[i] = head[h]
                head[h] = i
            }
        }

        struct Match { let pos: Int; let off: Int; let len: Int }
        var matches: [Match] = []
        var i = 0
        while i + 2 < n {
            var bestLen = 0, bestOff = 0
            if i >= 3 {
                var cand = head[hashAt(i)]
                var tries = 0
                while cand >= 0 && i - cand <= 49151 && tries < 32 {
                    var len = 0
                    while i + len < n && src[cand + len] == src[i + len] { len += 1 }
                    let off = i - cand
                    var usable = len
                    if off > 16384 && usable == 9 { usable = 8 }
                    if usable >= 3 && usable > bestLen {
                        bestLen = usable; bestOff = off
                        if usable >= 64 { break }
                    }
                    cand = prev[cand]
                    tries += 1
                }
            }
            if bestLen >= 3 && (bestOff <= 2048 || bestLen >= 4) {
                matches.append(Match(pos: i, off: bestOff, len: bestLen))
                var k = i
                while k < i + bestLen { insert(k); k += 1 }
                i += bestLen
            } else {
                insert(i)
                i += 1
            }
        }

        var pos = 0
        for idx in 0..<matches.count {
            let m = matches[idx]
            let litLen = m.pos - pos
            let nextPos = idx + 1 < matches.count ? matches[idx + 1].pos : n
            let gap = nextPos - (m.pos + m.len)
            let trailLen = gap <= 3 ? gap : 0
            if idx == 0 {
                if litLen == 3 {
                    out.append(20)
                    for k in 0..<3 { out.append(src[pos + k]) }
                } else if litLen > 3 {
                    emitLiteralRun(pos, litLen)
                } else if litLen > 0 {
                    emitLiteralRun(pos, 3)
                }
            } else if litLen > 3 {
                emitLiteralRun(pos, litLen)
            }
            emitMatch(m.off, m.len, trailLen)
            if trailLen > 0 {
                for k in 0..<trailLen { out.append(src[m.pos + m.len + k]) }
            }
            pos = m.pos + m.len + trailLen
        }
        let rest = n - pos
        if matches.isEmpty {
            if rest > 3 {
                emitLiteralRun(0, rest)
            } else if rest > 0 {
                out.append(UInt8(17 + rest))
                out.append(contentsOf: src)
            }
        } else if rest > 0 {
            emitLiteralRun(pos, rest)
        }
        // LZO1X 的 EOF 标记与内置模板保持一致。0x10 会让标准解码器继续读长度。
        out.append(contentsOf: [0x11, 0, 0])
        return out
    }

    func lzoDecodeCount(_ src: [UInt8]) -> WorkshopLZO.Decoded {
        WorkshopLZO.decode(src, limit: 240 * 320 * 2) ?? .init(data: [], m1: 0, flr: 0)
    }

    // MARK: 小工具

    private func checkedHex(_ hex: String) throws -> [UInt8] {
        guard !hex.isEmpty, hex.utf8.count.isMultiple(of: 2), hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            throw WorkshopError.message("主题资源编码异常。")
        }
        return Hex.data(hex).byteArray
    }

    private func readU32(_ a: [UInt8], _ off: Int) -> UInt32 {
        UInt32(a[off]) | (UInt32(a[off + 1]) << 8) | (UInt32(a[off + 2]) << 16) | (UInt32(a[off + 3]) << 24)
    }

    private func putU32(_ a: inout [UInt8], _ off: Int, _ v: UInt32) {
        a[off] = UInt8(v & 0xFF)
        a[off + 1] = UInt8((v >> 8) & 0xFF)
        a[off + 2] = UInt8((v >> 16) & 0xFF)
        a[off + 3] = UInt8((v >> 24) & 0xFF)
    }
}
