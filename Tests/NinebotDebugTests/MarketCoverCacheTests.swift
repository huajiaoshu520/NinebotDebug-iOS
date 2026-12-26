import Foundation
import XCTest
@testable import NinebotDebug

private actor CoverProbe {
    private(set) var calls = 0
    private(set) var peak = 0
    private var active = 0
    private var blocked: CheckedContinuation<Void, Never>?
    private var released = false

    func fetch(_ data: Data, hold: Bool = false) async -> Data {
        calls += 1
        active += 1
        peak = max(peak, active)
        if hold && !released {
            await withCheckedContinuation { blocked = $0 }
        } else {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        active -= 1
        return data
    }

    func release() {
        released = true
        blocked?.resume()
        blocked = nil
    }
}

final class MarketCoverCacheTests: XCTestCase {
    private func row(_ index: Int) -> MarketTheme {
        let id = "thumb_\(index)"
        return MarketTheme(id: id, name: id, author: "", description: "", version: "", size: 129,
                           sha256: String(repeating: "a", count: 64), crc32: "0x00000000",
                           preview: "\(id)/preview.png", download: "\(id)/\(id).ntm", firmware: "", license: "")
    }

    private func png() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "pure_minimal", withExtension: "png", subdirectory: "Market")))
    }

    func testBoundedPreloadSharesRequestsAndReadsOffline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let probe = CoverProbe(), data = try png()
        let cache = MarketCoverCache(directory: dir) { _ in await probe.fetch(data) }
        let rows = (0..<12).map(row)
        async let preload: Void = cache.preload(rows + rows, generation: 0)
        async let visible = cache.image(rows[0], generation: 0, online: true)
        _ = await (preload, visible)
        let calls = await probe.calls, peak = await probe.peak
        XCTAssertEqual(calls, rows.count)
        XCTAssertLessThanOrEqual(peak, 4)
        let offline = MarketCoverCache(directory: dir) { _ in XCTFail("Unexpected request"); return Data() }
        let image = await offline.image(rows[0], generation: 0, online: false)
        XCTAssertNotNil(image)
        XCTAssertLessThanOrEqual(image?.width ?? Int.max, 336)
        let size = try await offline.size()
        XCTAssertEqual(size, Int64(data.count * rows.count))
        let sentinel = Data([9, 8, 7])
        let other = ["saved.ntm", "index.json", "submissions.json", "unrelated.cover"].map { dir.appendingPathComponent($0) }
        for url in other { try sentinel.write(to: url) }
        try await offline.clear()
        let remaining = try await offline.size()
        XCTAssertEqual(remaining, 0)
        for url in other { XCTAssertEqual(try Data(contentsOf: url), sentinel) }
    }

    func testClearInvalidatesInFlightAndQueuedWork() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let probe = CoverProbe(), data = try png()
        let cache = MarketCoverCache(directory: dir) { _ in await probe.fetch(data, hold: true) }
        let entry = row(1)
        let task = Task { await cache.image(entry, generation: 0, online: true) }
        for _ in 0..<200 {
            if await probe.calls > 0 { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try await cache.clear()
        await probe.release()
        let stale = await task.value
        XCTAssertNil(stale)
        await cache.preload([row(2)], generation: 0)
        let size = try await cache.size(), count = await probe.calls
        XCTAssertEqual(size, 0)
        XCTAssertEqual(count, 1)
    }

    func testCorruptCoverIsRemovedAndCanBeFetchedAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let probe = CoverProbe(), data = try png()
        let cache = MarketCoverCache(directory: dir) { _ in await probe.fetch(data) }
        await cache.preload([row(7)], generation: 0)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let path = try XCTUnwrap(files.first)
        try Data([1, 2, 3]).write(to: path)
        let damaged = await cache.image(row(7), generation: 0, online: false)
        XCTAssertNil(damaged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        let restored = await cache.image(row(7), generation: 0, online: true)
        let calls = await probe.calls
        XCTAssertNotNil(restored)
        XCTAssertEqual(calls, 2)
    }

    func testOversizedOrInvalidImagesAreNotStored() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        var large = try png()
        large.append(Data(count: 2_097_153 - large.count))
        for invalid in [Data([0, 1, 2]), large] {
            let cache = MarketCoverCache(directory: dir) { _ in invalid }
            let result = await cache.image(row(0), generation: 0, online: true)
            let size = try await cache.size()
            XCTAssertNil(result)
            XCTAssertEqual(size, 0)
        }
    }
}
