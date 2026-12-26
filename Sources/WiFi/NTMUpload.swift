import Foundation

struct NTMFile: Sendable {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ reason: String) { errorDescription = reason }
    }
    let data: Data
    let name: String
    let sum: UInt32
    // Only scan the main display program. The NTM1 envelope also holds optional
    // programs such as the boot animation. HELLO doesn't advertise the opcode set.
    var usesNeedleSmoothing: Bool { Self.usesNeedleSmoothing(in: data) }

    static func usesNeedleSmoothing(in bytes: Data) -> Bool {
        guard bytes.startIndex == 0, bytes.count >= 128 else { return false }
        func read(_ at: Int, _ count: Int) -> Int {
            bytes[at..<(at + count)].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        let programs = read(116, 4), count = read(114, 2)
        let ops = read(120, 4), opCount = read(124, 4)
        guard (1...16).contains(count), programs >= 128, programs <= bytes.count - 8 * count,
              (1...65535).contains(opCount), ops >= 128, ops <= bytes.count - 16 * opCount
        else { return false }
        for i in 0..<count {
            let row = programs + i * 8
            guard read(row, 2) == 1 else { continue }
            let start = read(row + 2, 2), length = read(row + 4, 2)
            guard (1...4096).contains(length), start + length <= opCount else { return false }
            return (start..<(start + length)).contains { bytes[ops + $0 * 16] == 10 }
        }
        return false
    }

    static func crc(_ bytes: Data) -> UInt32 {
        var x = UInt32.max
        for b in bytes {
            x ^= UInt32(b)
            for _ in 0..<8 { x = x & 1 == 1 ? (x >> 1) ^ 0xedb88320 : x >> 1 }
        }
        return ~x
    }
    init(url: URL) throws {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard url.pathExtension.lowercased() == "ntm" else { throw Failure("请选择 .ntm 主题文件") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard (129...1048576).contains(size) else { throw Failure("主题大小无效，最大 1 MiB") }
        try file.seek(toOffset: 0)
        let d = try file.read(upToCount: Int(size)+1) ?? Data()
        guard d.count == size else { throw Failure("读取主题不完整") }
        try self.init(data: d, name: url.lastPathComponent)
    }
    init(data d: Data, name: String) throws {
        let size = d.count
        guard d.startIndex == 0, (129...1048576).contains(size) else { throw Failure("主题大小无效，最大 1 MiB") }
        func word(_ offset: Int) -> UInt32 {
            d[offset..<offset+4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
        guard d.prefix(4) == Data("NTM1".utf8), word(4) == 0x10080,
              word(8) == size, word(20) == 854 + (480 << 16) else { throw Failure("需要 854 × 480 的 NTM1 主题") }
        var header = Data(d.prefix(128))
        header.replaceSubrange(16..<20, with: [0,0,0,0])
        guard Self.crc(header) == word(16), Self.crc(d.dropFirst(128)) == word(12) else { throw Failure("主题校验失败，请重新选择") }
        data = d
        sum = Self.crc(d)
        self.name = name
    }
}
