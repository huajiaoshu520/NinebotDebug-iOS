import Foundation

struct MarketTheme: Codable, Identifiable, Sendable {
    let id, name, author, description, version: String
    let size: Int
    let sha256, crc32, preview, download, firmware, license: String

    var isLocal: Bool { download == "BMW_iD6_V27_Compat.ntm" }
    var isVendor: Bool { !isLocal && !download.contains("/") }
    var filename: String { (download as NSString).lastPathComponent }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }

    var valid: Bool {
        guard (1...64).contains(id.utf8.count), (129...1_048_576).contains(size),
              id.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }),
              sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              crc32.count == 10, crc32.hasPrefix("0x"), UInt32(crc32.dropFirst(2), radix: 16) != nil,
              !name.isEmpty, name.count < 128, author.count < 100, version.count < 80,
              description.count <= 2048, license.count <= 2048, firmware.count <= 256 else { return false }
        if isLocal { return id == "bmw_id6_compat" && preview.isEmpty }
        if isVendor { return download == id + ".ntm" && preview.isEmpty }
        return download == "\(id)/\(id).ntm" && (preview == "\(id)/preview.png" || preview == "\(id)/preview.jpg")
    }

    var downloadURLs: [URL] {
        guard valid, !isLocal else { return [] }
        return (isVendor ? MarketCatalog.vendor : MarketCatalog.community).map { $0.appendingPathComponent(download) }
    }

    func verify(_ data: Data) throws -> NTMFile {
        guard valid, data.count == size, sha256Hex(data) == sha256 else {
            throw NTMFile.Failure("文件大小或 SHA-256 与目录不符，已停止导入。")
        }
        let file = try NTMFile(data: data, name: filename)
        guard file.sum == UInt32(crc32.dropFirst(2), radix: 16) else {
            throw NTMFile.Failure("主题 CRC32 不匹配，已停止导入。")
        }
        return file
    }

    var bundled: URL? {
        if isLocal { return Bundle.main.url(forResource: "BMW_iD6_V27_Compat", withExtension: "ntm") }
        if !isVendor && id == "pure_minimal" && sha256 == "7c0b752ea60c4418ece1fd033f88887f4925af4495a48aaecfd826fadc10ff54" {
            return Bundle.main.url(forResource: id, withExtension: "ntm", subdirectory: "Market")
        }
        return nil
    }
}

struct MarketCatalog: Decodable, Sendable {
    let version: Int
    let themes: [MarketTheme]
    static let community = [
        URL(string: "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/")!,
        URL(string: "https://cdn.jsdelivr.net/gh/Boos4721/MiOSFlasher@main/themes/")!
    ]
    static let vendor = [
        URL(string: "https://raw.githubusercontent.com/ampm801031-ux/ninebot-tft-miui-firmware/59565c57b491f58cb254a01d3eed24af0887ca40/themes/")!,
        URL(string: "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.7.0/")!
    ]

    static func decode(_ data: Data) throws -> [MarketTheme] {
        let index = try JSONDecoder().decode(Self.self, from: data)
        guard index.version == 1, (1...512).contains(index.themes.count),
              Set(index.themes.map(\.id)).count == index.themes.count,
              index.themes.allSatisfy({ $0.valid && !$0.isVendor && !$0.isLocal }) else {
            throw NTMFile.Failure("主题目录格式不正确。")
        }
        return index.themes
    }

    static func seed(_ name: String) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Market") else {
            throw NTMFile.Failure("缺少离线主题目录。")
        }
        return try Data(contentsOf: url)
    }

    static var featured: [MarketTheme] {
        guard let entries = try? JSONDecoder().decode([MarketTheme].self, from: seed("featured")) else { return [] }
        return entries.filter(\.valid)
    }
}

/// 目录和下载内容分开缓存。以 SHA-256 为文件名，只接受固定站点的相对路径。
actor MarketLibrary {
    private let directory: URL
    private let session: URLSession
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ThemeLibrary")) {
        self.directory = directory
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 25
        session = URLSession(configuration: config)
    }

    private func save(_ data: Data, at destination: URL) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try data.write(to: destination, options: .atomic)
    }

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        let (stream, result) = try await session.bytes(from: url)
        defer { stream.task.cancel() }
        guard let http = result as? HTTPURLResponse, http.statusCode == 200,
              result.url?.scheme == "https", result.expectedContentLength <= limit else {
            throw NTMFile.Failure("未能获取主题资源，稍后再试。")
        }
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in stream {
            guard data.count < limit else { throw NTMFile.Failure("主题资源超出大小限制。") }
            data.append(byte)
        }
        try Task.checkCancellation()
        return data
    }

    func entries(refresh: Bool) async throws -> [MarketTheme] {
        if !refresh {
            if let cached = try? MarketCatalog.decode(Data(contentsOf: indexURL)) { return cached }
            return try MarketCatalog.decode(MarketCatalog.seed("index"))
        }
        for base in MarketCatalog.community {
            do {
                let raw = try await fetch(base.appendingPathComponent("index.json"), limit: 524288)
                let entries = try MarketCatalog.decode(raw)
                try? save(raw, at: indexURL)
                return entries
            } catch { try Task.checkCancellation() }
        }
        throw NTMFile.Failure("无法更新在线目录，正在显示离线内容。")
    }

    private func cachedURL(_ theme: MarketTheme) -> URL {
        directory.appendingPathComponent(theme.sha256 + ".ntm")
    }

    func downloaded(_ entries: [MarketTheme]) -> Set<String> {
        Set(entries.filter { $0.valid && FileManager.default.fileExists(atPath: cachedURL($0).path) }.map(\.sha256))
    }

    func remove(_ theme: MarketTheme) throws {
        guard theme.valid, theme.bundled == nil else { return }
        try FileManager.default.removeItem(at: cachedURL(theme))
    }

    func load(_ theme: MarketTheme) async throws -> NTMFile {
        guard theme.valid else { throw NTMFile.Failure("主题条目无效。") }
        if let bundled = theme.bundled { return try theme.verify(Data(contentsOf: bundled)) }
        let path = cachedURL(theme)
        if let saved = try? Data(contentsOf: path) {
            do { return try theme.verify(saved) }
            catch {
                try? FileManager.default.removeItem(at: path)
                throw NTMFile.Failure("本机主题校验失败，已移除损坏副本，请重新下载。")
            }
        }
        var failure: Error = NTMFile.Failure("下载未完成，请检查互联网连接。")
        for url in theme.downloadURLs {
            do {
                let bytes = try await fetch(url, limit: theme.size)
                let file = try theme.verify(bytes)
                try Task.checkCancellation()
                try save(bytes, at: path)
                return file
            } catch {
                try Task.checkCancellation()
                failure = error
            }
        }
        throw failure
    }
}
