import Foundation
import CoreGraphics

enum WorkshopError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

enum WorkshopTheme: String, CaseIterable, Identifiable {
    case asuka, eva01, chiren, green
    var id: String { rawValue }
    var title: String {
        switch self {
        case .asuka: return "明日香 EVA-02"
        case .eva01: return "初号机 EVA-01"
        case .chiren: return "赤刃"
        case .green: return "绿色（自定义主题）"
        }
    }
    /// 准星配色
    var accent: (r: Double, g: Double, b: Double) {
        switch self {
        case .asuka: return (0xce / 255.0, 0x1e / 255.0, 0x09 / 255.0)
        case .eva01: return (0x7b / 255.0, 0x3f / 255.0, 0xa0 / 255.0)
        case .chiren: return (0xa0 / 255.0, 0x16 / 255.0, 0x16 / 255.0)
        case .green: return (0xa5 / 255.0, 0x3c / 255.0, 0x29 / 255.0)
        }
    }
}

struct WorkshopOptions {
    var theme: WorkshopTheme = .asuka
    var wallpaper: CGImage?
    var wallScale: CGFloat = 1
    var offX: CGFloat = 0
    var offY: CGFloat = 0
    var crosshair: Bool = false
    var tint: Bool = false
}

struct WorkshopResult {
    let data: Data
    let name: String
    let info: String
}

/// 明文来源（App 里由 FirmwareCatalog 提供；测试里由文件提供）
struct WorkshopSources {
    let asukaMenuPlain: () throws -> [UInt8]
    let chirenPlain: () throws -> [UInt8]
    let customEva01Plain: () throws -> [UInt8]
    let customGreenPlain: () throws -> [UInt8]
}

final class WorkshopEngine {
    static func bundled() throws -> WorkshopEngine { WorkshopEngine() }

    /// 仅替换 Menu8 模板中已有的壁纸，保留原始资源分配和菜单配置。
    func generate(_ opt: WorkshopOptions, sources: WorkshopSources) throws -> WorkshopResult {
        var plain: [UInt8]
        let variant: String
        switch opt.theme {
        case .asuka:
            plain = try sources.asukaMenuPlain()
            variant = "Asuka"
        case .eva01:
            plain = try sources.customEva01Plain()
            variant = "EVA01"
        case .chiren:
            plain = try sources.chirenPlain()
            variant = "Red"
        case .green:
            plain = try sources.customGreenPlain()
            variant = "Green"
        }
        guard plain.count == 1_813_732 else { throw WorkshopError.message("模板长度异常") }
        guard plain.starts(with: "RAW4TFT".utf8) else {
            throw WorkshopError.message("模板不是 RAW4TFT 固件，已中止生成")
        }
        try FirmwareCatalog.validateWorkshopImage(Data(plain))
        var wallInfo = "保留原壁纸"
        let wallOff = 0x16B940
        if let img = opt.wallpaper {
            let dim = readU32(plain, wallOff + 8)
            let w = Int(dim & 0xFFFF), h = Int((dim >> 16) & 0xFFFF)
            let origComp = Int(readU32(plain, wallOff + 28))
            guard w == 240, h == 118, Int(readU32(plain, wallOff + 36)) == w * h * 2,
                  origComp > 0, origComp <= plain.count - wallOff - 48 else {
                throw WorkshopError.message("模板壁纸尺寸或容量异常，已停止生成。")
            }
            var chosen: (raw: [UInt8], comp: [UInt8], bits: Int)?
            for bits in [8, 7, 6, 5, 4, 3, 2, 1] {
                let raw = try rgb565(image: img, w: w, h: h, bits: bits, wallRect: (236, 118), opt: opt)
                let comp = lzoEncode(raw)
                let dec = lzoDecodeCount(comp)
                let ok = dec.data.count == raw.count && dec.m1 == 0 && dec.flr == 0 && dec.data == raw
                if !ok { throw WorkshopError.message("壁纸 LZO 自校验失败，已中止生成") }
                chosen = (raw, comp, bits)
                if comp.count <= origComp { break }
            }
            guard let c = chosen, c.comp.count <= origComp else {
                throw WorkshopError.message("壁纸压缩后 \(chosen?.comp.count ?? 0) B，超过模板原壁纸 \(origComp) B，请换更简单的图片。")
            }
            for i in 0..<origComp { plain[wallOff + 48 + i] = 0 }
            plain.replaceSubrange((wallOff + 48)..<(wallOff + 48 + c.comp.count), with: c.comp)
            putU32(&plain, wallOff + 28, UInt32(c.comp.count))
            putU32(&plain, wallOff + 32, adler32(c.comp))
            putU32(&plain, wallOff + 36, UInt32(c.raw.count))
            putU32(&plain, wallOff + 40, adler32(c.raw))
            putU32(&plain, wallOff + 44, adler32(Array(plain[(wallOff + 12)..<(wallOff + 44)])))
            wallInfo = "壁纸 \(w)×\(h)，压缩 \(c.comp.count) B（原 \(origComp) B，色阶 \(c.bits)bit，零 M1/FLR）"
        }
        let out = try finalize(&plain)
        let name = "TFT_MZMIX24_Custom_\(variant)_Menu8_NOS_blueEncrypt.bin"
        let sha = sha256Hex(out)
        let info = "已生成 \(name)，\(out.count) 字节，SHA-256 \(sha.prefix(16))…。\(wallInfo)。已更新 MD5 和采样 CRC，回读校验通过。"
        return WorkshopResult(data: out, name: name, info: info)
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

    // MARK: 图像 → RGB565

    private func rgb565(image: CGImage, w: Int, h: Int, bits: Int,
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
        let shift = max(0, 8 - bits)
        func mask(_ v: UInt8) -> UInt8 {
            if bits >= 8 { return v }
            return (v >> shift) << shift
        }
        for i in 0..<(w * h) {
            let r = mask(pixels[i * 4])
            let g = mask(pixels[i * 4 + 1])
            let b = mask(pixels[i * 4 + 2])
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

    struct LzoDecoded {
        let data: [UInt8]
        let m1: Int
        let flr: Int
    }

    /// LZO1X 解码计数（只用作编码自检：必须零 M1/FLR 且还原一致）
    func lzoDecodeCount(_ src: [UInt8]) -> LzoDecoded {
        let n = src.count
        guard n >= 3, src.suffix(3).elementsEqual([0x11, 0, 0]) else {
            return LzoDecoded(data: [], m1: 0, flr: 0)
        }
        func get(_ i: Int) -> Int { i >= 0 && i < n ? Int(src[i]) : 0 }
        var ip = 0
        var out: [UInt8] = []
        out.reserveCapacity(n * 2)
        var m1 = 0, flr = 0
        func copyMatch(_ offset: Int, _ len: Int) {
            if offset <= 0 || offset > out.count || len <= 0 { return }
            for _ in 0..<len { out.append(out[out.count - offset]) }
        }
        var state = 0 // 0 loop, 1 flr, 2 mn
        if n > 0 && src[0] > 17 {
            let cnt = Int(src[0]) - 17
            for k in 0..<cnt { out.append(UInt8(get(1 + k))) }
            ip = 1 + cnt
            state = 1
        }
        func doMatch(_ t: Int) -> Bool {
            if t >= 64 {
                let offset = 1 + ((t >> 2) & 7) + (get(ip) << 3)
                ip += 1
                copyMatch(offset, (t >> 5) + 1)
            } else if t >= 32 {
                var len = t & 31
                if len == 0 {
                    while ip < n && get(ip) == 0 { len += 255; ip += 1 }
                    len += 31 + get(ip); ip += 1
                }
                let offset = 1 + ((get(ip) | (get(ip + 1) << 8)) >> 2)
                ip += 2
                copyMatch(offset, len + 2)
            } else if t >= 16 {
                var offset = 1 + ((t & 8) << 11)
                var len = t & 7
                if len == 0 {
                    while ip < n && get(ip) == 0 { len += 255; ip += 1 }
                    len += 7 + get(ip); ip += 1
                }
                offset += ((get(ip) | (get(ip + 1) << 8)) >> 2)
                ip += 2
                if offset == 1 { return false }
                copyMatch(offset + 16383, len + 2)
            } else {
                m1 += 1
                let offset = 1 + (t >> 2) + (get(ip) << 2)
                ip += 1
                copyMatch(offset, 2)
            }
            return true
        }
        while ip < n {
            if state == 0 {
                let t = get(ip); ip += 1
                if t < 16 {
                    var len = t
                    if len == 0 {
                        while ip < n && get(ip) == 0 { len += 255; ip += 1 }
                        len += 15 + get(ip); ip += 1
                    }
                    let cnt = len + 3
                    for _ in 0..<cnt { out.append(UInt8(get(ip))); ip += 1 }
                    state = 1
                    continue
                }
                if !doMatch(t) { break }
            } else if state == 1 {
                let t = get(ip); ip += 1
                if t < 16 {
                    flr += 1
                    let offset = 2049 + (t >> 2) + (get(ip) << 2)
                    ip += 1
                    copyMatch(offset, 3)
                } else if !doMatch(t) { break }
            } else {
                let t = get(ip); ip += 1
                if !doMatch(t) { break }
            }
            let trail = get(ip - 2) & 3
            if trail > 0 {
                for _ in 0..<trail { out.append(UInt8(get(ip))); ip += 1 }
                state = 2
            } else {
                state = 0
            }
        }
        return LzoDecoded(data: out, m1: m1, flr: flr)
    }

    // MARK: 小工具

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
