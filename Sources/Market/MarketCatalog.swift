import Foundation

enum MarketSource: CaseIterable, Sendable {
    case repository, submissions

    var bases: [URL] {
        switch self {
        case .repository:
            return [
                URL(string: "https://raw.githubusercontent.com/Boos4721/MiOSFlasher/main/themes/")!,
                URL(string: "https://cdn.jsdelivr.net/gh/Boos4721/MiOSFlasher@main/themes/")!
            ]
        case .submissions:
            return [URL(string: "https://ntm-theme-market.boos6.workers.dev/market/")!]
        }
    }
}

struct MarketTheme: Decodable, Identifiable, Sendable {
    let id, name, author, description, version: String
    let size: Int
    let sha256, crc32, preview, download, firmware, license: String

    // Only the endpoint that supplied the index can set its origin.
    fileprivate(set) var source: MarketSource = .repository
    private enum CodingKeys: String, CodingKey {
        case id, name, author, description, version, size, sha256, crc32, preview, download, firmware, license
    }

    // Keep the existing catalog ID. Several unrelated R7 revisions share the filename.
    private static let bmwResource = "BMW_iD6_R7_Boot"
    var isLocal: Bool {
        source == .repository && id == "bmw_id6_compat" && download == Self.bmwResource + ".ntm" &&
            size == 734_208 && crc32 == "0x329e6a73" &&
            sha256 == "4423f51814ed35e168153b7ddaf696943da15788ed7dc702f45ec567e18dffcd"
    }
    var isVendor: Bool { !isLocal && !download.contains("/") }
    var filename: String { (download as NSString).lastPathComponent }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }

    private var validID: Bool {
        // Community IDs may contain capitals and hyphens. Preserve case in both paths.
        (1...64).contains(id.utf8.count) && id.utf8.allSatisfy { byte in
            (97...122).contains(byte) || (48...57).contains(byte) || byte == 95 ||
                (source == .submissions && ((65...90).contains(byte) || byte == 45))
        }
    }

    var valid: Bool {
        guard validID, (129...1_048_576).contains(size),
              sha256.utf8.count == 64, sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              crc32.count == 10, crc32.hasPrefix("0x"), UInt32(crc32.dropFirst(2), radix: 16) != nil,
              !name.isEmpty, name.count < 128, author.count < 100, version.count < 80,
              description.count <= 2048, license.count <= 2048, firmware.count <= 256 else { return false }
        if isLocal { return preview.isEmpty }
        if isVendor { return download == id + ".ntm" && preview.isEmpty }
        return download == "\(id)/\(id).ntm" && (preview == "\(id)/preview.png" || preview == "\(id)/preview.jpg")
    }

    var downloadURLs: [URL] {
        guard valid, !isLocal else { return [] }
        return (isVendor ? MarketCatalog.vendor : source.bases).map { $0.appendingPathComponent(download) }
    }

    var previewURL: URL? {
        guard valid, !preview.isEmpty else { return nil }
        return source.bases.first?.appendingPathComponent(preview)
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

    var bundledCover: URL? {
        // Only locally pinned content may use an embedded dashboard thumbnail.
        guard valid, source == .repository, isLocal || isVendor || bundled != nil else { return nil }
        return Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "Market")
    }

    var bundled: URL? {
        if isLocal && valid { return Bundle.main.url(forResource: Self.bmwResource, withExtension: "ntm") }
        if source == .repository && !isVendor && id == "pure_minimal" && sha256 == "7c0b752ea60c4418ece1fd033f88887f4925af4495a48aaecfd826fadc10ff54" {
            return Bundle.main.url(forResource: id, withExtension: "ntm", subdirectory: "Market")
        }
        return nil
    }
}

struct MarketCatalog: Decodable, Sendable {
    let version: Int
    private struct Entry: Decodable {
        let theme: MarketTheme?
        init(from decoder: Decoder) throws {
            theme = try? MarketTheme(from: decoder)
        }
    }
    private let themes: [Entry]
    static let vendor = [
        URL(string: "https://raw.githubusercontent.com/ampm801031-ux/ninebot-tft-miui-firmware/59565c57b491f58cb254a01d3eed24af0887ca40/themes/")!,
        URL(string: "https://github.com/ampm801031-ux/ninebot-tft-miui-firmware/releases/download/v1.7.0/")!
    ]

    static func decode(_ data: Data, source: MarketSource = .repository) throws -> [MarketTheme] {
        let index = try JSONDecoder().decode(Self.self, from: data)
        let invalid = NTMFile.Failure("主题目录格式不正确。")
        guard index.version == 1, index.themes.count <= 512 else { throw invalid }
        var ids = Set<String>()
        var rows: [MarketTheme] = []
        for entry in index.themes {
            var candidate = entry.theme
            candidate?.source = source
            guard let theme = candidate, theme.valid, !theme.isVendor, !theme.isLocal,
                  ids.insert(theme.id).inserted else {
                // A single malformed contribution must not hide all other authors.
                if source == .submissions { continue }
                throw invalid
            }
            rows.append(theme)
        }
        guard !rows.isEmpty || (source == .submissions && index.themes.isEmpty) else { throw invalid }
        return rows
    }

    static func merged(featured: [MarketTheme], repository: [MarketTheme], submissions: [MarketTheme]) -> [MarketTheme] {
        let reserved = Set(featured.map(\.id))
        let existing = featured.filter(\.isLocal) + repository.filter { !reserved.contains($0.id) } + featured.filter(\.isVendor)
        var ids = Set(existing.map(\.id))
        var hashes = Set(existing.map(\.sha256))
        return existing + submissions.filter {
            guard !ids.contains($0.id), !hashes.contains($0.sha256) else { return false }
            ids.insert($0.id)
            hashes.insert($0.sha256)
            return true
        }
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

private final class SubmissionRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// 目录和下载内容分开缓存。以 SHA-256 为文件名，只接受固定站点的相对路径。
actor MarketLibrary {
    private struct SubmissionCache: Codable {
        let body: Data
        let etag: String?
    }
    private var submissionsURL: URL { directory.appendingPathComponent("submissions.json") }
    private let directory: URL
    private let session: URLSession
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ThemeLibrary"),
         session: URLSession? = nil) {
        self.directory = directory
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 25
        self.session = session ?? URLSession(configuration: config)
    }

    private func save(_ data: Data, at destination: URL) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try data.write(to: destination, options: .atomic)
    }

    private func fetch(_ url: URL, limit: Int, source: MarketSource,
                       etag: String? = nil, exactURL: Bool = false) async throws -> (body: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: url)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let restrictOrigin = source == .submissions || exactURL
        let delegate = restrictOrigin ? SubmissionRequest() : nil
        let (stream, result) = try await session.bytes(for: request, delegate: delegate)
        defer { stream.task.cancel() }
        guard let http = result as? HTTPURLResponse, result.url?.scheme == "https",
              !restrictOrigin || result.url == url else {
            throw NTMFile.Failure("主题来源与目录不符。")
        }
        if http.statusCode == 304, etag != nil { return (Data(), http) }
        guard http.statusCode == 200, result.expectedContentLength <= limit else {
            throw NTMFile.Failure("未能获取主题资源，稍后再试。")
        }
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in stream {
            guard data.count < limit else { throw NTMFile.Failure("主题资源超出大小限制。") }
            data.append(byte)
        }
        try Task.checkCancellation()
        return (data, http)
    }

    private func submissionEntries(refresh: Bool) async throws -> [MarketTheme] {
        let saved = try? JSONDecoder().decode(SubmissionCache.self, from: Data(contentsOf: submissionsURL))
        let cached = saved.flatMap { try? MarketCatalog.decode($0.body, source: .submissions) }
        guard refresh else { return cached ?? [] }
        let url = MarketSource.submissions.bases[0].appendingPathComponent("index.json")
        let (body, response) = try await fetch(url, limit: 524288, source: .submissions,
                                               etag: cached == nil ? nil : saved?.etag)
        if response.statusCode == 304, let cached { return cached }
        let entries = try MarketCatalog.decode(body, source: .submissions)
        let etag = response.value(forHTTPHeaderField: "ETag")
        let cache = SubmissionCache(body: body, etag: etag)
        try? save(JSONEncoder().encode(cache), at: submissionsURL)
        return entries
    }

    func entries(refresh: Bool, source: MarketSource = .repository) async throws -> [MarketTheme] {
        if source == .submissions { return try await submissionEntries(refresh: refresh) }
        if !refresh {
            if let cached = try? MarketCatalog.decode(Data(contentsOf: indexURL)) { return cached }
            return try MarketCatalog.decode(MarketCatalog.seed("index"))
        }
        for base in source.bases {
            do {
                let raw = try await fetch(base.appendingPathComponent("index.json"), limit: 524288, source: source).body
                let entries = try MarketCatalog.decode(raw)
                try? save(raw, at: indexURL)
                return entries
            } catch { try Task.checkCancellation() }
        }
        throw NTMFile.Failure("无法更新在线目录，正在显示离线内容。")
    }

    func submissionCover(_ theme: MarketTheme) async throws -> Data {
        guard theme.source == .submissions, let url = theme.previewURL else {
            throw NTMFile.Failure("主题缺少预览图。")
        }
        return try await fetch(url, limit: 2_097_152, source: .submissions).body
    }

    func coverData(_ theme: MarketTheme) async throws -> Data {
        if theme.source == .submissions { return try await submissionCover(theme) }
        guard theme.previewURL != nil else { throw NTMFile.Failure("主题缺少预览图。") }
        for base in theme.source.bases {
            do {
                let url = base.appendingPathComponent(theme.preview)
                return try await fetch(url, limit: 2_097_152, source: theme.source, exactURL: true).body
            } catch { try Task.checkCancellation() }
        }
        throw NTMFile.Failure("暂时无法获取主题封面。")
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
                let bytes = try await fetch(url, limit: theme.size, source: theme.source).body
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
