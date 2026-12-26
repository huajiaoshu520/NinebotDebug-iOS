import Foundation
import ImageIO

/// One queue for visible rows and background preloads. A market session keeps
/// its original generation so even queued work cannot refill a cleared cache.
actor MarketCoverCache {
    typealias Loader = @Sendable (MarketTheme) async throws -> Data
    static let shared = MarketCoverCache()
    private static let limit = 4
    private static let maxBytes = 2_097_152
    private let directory: URL
    private let load: Loader
    private(set) var generation = 0
    private var requests: [String: Task<CGImage?, Never>] = [:]
    private var active = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MarketCovers", isDirectory: true),
         load: @escaping Loader = { [library = MarketLibrary()] in try await library.coverData($0) }) {
        self.directory = directory
        self.load = load
    }

    private static func thumbnail(_ data: Data) -> CGImage? {
        guard data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let type = CGImageSourceGetType(source) as String?, type == "public.png" || type == "public.jpeg",
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w * h <= 16_777_216 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 336
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func image(_ theme: MarketTheme, generation token: Int, online: Bool) async -> CGImage? {
        guard token == generation, !Task.isCancelled, let url = theme.previewURL, theme.bundled == nil else { return nil }
        let key = sha256Hex(Data((url.absoluteString + "|" + theme.sha256).utf8))
        let path = directory.appendingPathComponent(key + ".cover")
        if let metadata = try? path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) {
            guard metadata.isRegularFile == true else { return nil }
            if let size = metadata.fileSize, size <= Self.maxBytes, let data = try? Data(contentsOf: path),
               let image = Self.thumbnail(data) { return image }
            try? FileManager.default.removeItem(at: path)
        }
        guard online else { return nil }
        if let pending = requests[key] { return await pending.value }
        let request = Task<CGImage?, Never> {
            if active < Self.limit {
                active += 1
            } else {
                await withCheckedContinuation { waiting.append($0) }
            }
            defer {
                if waiting.isEmpty { active -= 1 } else { waiting.removeFirst().resume() }
                if token == generation { requests[key] = nil }
            }
            guard token == generation, !Task.isCancelled,
                  let bytes = try? await load(theme), token == generation, !Task.isCancelled,
                  let image = Self.thumbnail(bytes) else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? bytes.write(to: path, options: .atomic)
            return image
        }
        requests[key] = request
        return await request.value
    }

    func preload(_ themes: [MarketTheme], generation token: Int) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, theme) in themes.enumerated() {
                if index >= Self.limit { await group.next() }
                guard token == generation, !Task.isCancelled else { return }
                group.addTask { _ = await self.image(theme, generation: token, online: true) }
            }
        }
    }

    private func files() throws -> [URL] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            .filter { url in
                let name = url.deletingPathExtension().lastPathComponent
                return url.pathExtension == "cover" && name.count == 64 && name.allSatisfy(\.isHexDigit)
                    && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
    }

    func size() throws -> Int64 {
        try files().reduce(Int64(0)) { total, url in
            total + Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
    }

    func clear() throws {
        generation += 1
        for task in requests.values { task.cancel() }
        requests.removeAll()
        for file in try files() { try FileManager.default.removeItem(at: file) }
    }
}
