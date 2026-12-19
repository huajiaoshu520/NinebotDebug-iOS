import Foundation

/// 支持上游 deltas.json 的 DIS 增量格式。只从随包完整文件还原一层，
/// 始终由 FirmwareCatalog.verifiedBIN 核对原文及最终 BIN 的大小与 SHA-256。
enum FirmwareDeltas {
    private struct Entry: Decodable {
        let base: String
        let patch: String
    }

    private static let table: [String: Entry] = {
        guard let url = Bundle.main.url(forResource: "deltas", withExtension: "json", subdirectory: "Firmware"),
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries
    }()

    static func rebuild(_ fileName: String, expectedSize: Int, readBase: (String) -> Data?) -> Data? {
        guard let entry = table[fileName], entry.base.hasSuffix(".fw"),
              !entry.base.contains("/"), table[entry.base] == nil,
              let base = readBase(entry.base) else { return nil }
        return apply(base: base, patch: entry.patch, expectedSize: expectedSize)
    }

    /// c<偏移>,<长度> 从完整文件复制，l<十六进制> 追加字节。
    static func apply(base: Data, patch: String, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return nil }
        var output = Data()
        for part in patch.split(separator: ";", omittingEmptySubsequences: false) {
            let remaining = expectedSize - output.count
            switch part.first {
            case "c":
                let fields = part.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
                guard fields.count == 2, let offset = Int(fields[0]), let count = Int(fields[1]),
                      offset >= 0, count > 0, count <= remaining, offset <= base.count - count else { return nil }
                let start = base.startIndex + offset
                output.append(base[start..<(start + count)])
            case "l":
                let hex = part.dropFirst()
                guard !hex.isEmpty, hex.count.isMultiple(of: 2), hex.count / 2 <= remaining,
                      hex.allSatisfy({ $0.isHexDigit }) else { return nil }
                let bytes = Hex.data(String(hex))
                guard bytes.count == hex.count / 2 else { return nil }
                output.append(bytes)
            default:
                return nil
            }
        }
        return output.count == expectedSize ? output : nil
    }
}
