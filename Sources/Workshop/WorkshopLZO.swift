/// LZPI 内嵌的 LZO1X。读取文件时限制输出长度，并要求输入恰好在 EOF 结束。
enum WorkshopLZO {
    struct Decoded {
        let data: [UInt8]
        let m1: Int
        let flr: Int
    }

    static func decode(_ src: [UInt8], limit: Int) -> Decoded? {
        guard limit >= 0, limit <= 240 * 320 * 2, src.count >= 3,
              src.suffix(3).elementsEqual([0x11, 0, 0]) else { return nil }
        var ip = 0, state = 0, m1 = 0, flr = 0
        var out: [UInt8] = []
        out.reserveCapacity(limit)

        func byte() -> Int? {
            guard ip < src.count else { return nil }
            defer { ip += 1 }
            return Int(src[ip])
        }
        func length(_ value: Int, _ base: Int) -> Int? {
            if value != 0 { return value }
            var count = base
            while let extra = byte() {
                if extra != 0 { return count + extra }
                count += 255
                if count > limit { return nil }
            }
            return nil
        }
        func literals(_ count: Int) -> Bool {
            guard count <= src.count - ip, count <= limit - out.count else { return false }
            out.append(contentsOf: src[ip..<(ip + count)])
            ip += count
            state = min(count, 4)
            return true
        }
        if src[0] > 17 {
            ip = 1
            guard literals(Int(src[0]) - 17) else { return nil }
        }
        while let token = byte() {
            let distance: Int, count: Int, trail: Int
            if token >= 64 {
                guard let high = byte() else { return nil }
                distance = 1 + ((token >> 2) & 7) + (high << 3)
                count = (token >> 5) + 1
                trail = token & 3
            } else if token >= 16 {
                let mask = token >= 32 ? 31 : 7
                guard let run = length(token & mask, mask), let lo = byte(), let hi = byte() else { return nil }
                let offset = ((hi << 8) | lo) >> 2
                if token >= 32 {
                    distance = 1 + offset
                } else {
                    let far = ((token & 8) << 11) + offset
                    if far == 0 {
                        guard token == 17, lo == 0, ip == src.count else { return nil }
                        return Decoded(data: out, m1: m1, flr: flr)
                    }
                    distance = 16384 + far
                }
                count = run + 2
                trail = lo & 3
            } else if state == 0 {
                guard let run = length(token, 15), literals(run + 3) else { return nil }
                continue
            } else {
                guard let high = byte() else { return nil }
                let afterRun = state == 4
                if afterRun { flr += 1 } else { m1 += 1 }
                distance = (afterRun ? 2049 : 1) + (token >> 2) + (high << 2)
                count = afterRun ? 3 : 2
                trail = token & 3
            }
            guard distance <= out.count, count <= limit - out.count else { return nil }
            for _ in 0..<count { out.append(out[out.count - distance]) }
            guard literals(trail) else { return nil }
        }
        return nil
    }
}
