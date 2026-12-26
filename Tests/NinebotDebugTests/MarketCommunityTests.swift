import Foundation
import XCTest
@testable import NinebotDebug

private func contribution(_ id: String = "author_1") throws -> [String: Any] {
    let seed = try JSONSerialization.jsonObject(with: MarketCatalog.seed("index")) as? [String: Any]
    let themes = seed?["themes"] as? [[String: Any]]
    var row = try XCTUnwrap(themes?.first { $0["id"] as? String == "pure_minimal" })
    row["id"] = id
    row["download"] = "\(id)/\(id).ntm"
    row["preview"] = "\(id)/preview.png"
    row["source"] = "repository"
    return row
}

private func catalog(_ rows: [Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["version": 1, "themes": rows])
}

private class MarketResponse: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            let status: Int
            let body: Data
            let etag = "\"catalog-v1\""
            if url.host == "raw.githubusercontent.com" {
                XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
                status = 200
                body = try MarketCatalog.seed("index")
            } else {
                XCTAssertEqual(url.host, "ntm-theme-market.boos6.workers.dev")
                switch url.path {
                case "/market/index.json":
                    if let prior = request.value(forHTTPHeaderField: "If-None-Match") {
                        XCTAssertEqual(prior, etag)
                        status = 304
                        body = Data()
                    } else {
                        status = 200
                        body = try catalog([contribution()])
                    }
                case "/market/author_1/author_1.ntm":
                    status = 200
                    let entries = try MarketCatalog.decode(MarketCatalog.seed("index"))
                    body = try Data(contentsOf: XCTUnwrap(entries.first { $0.id == "pure_minimal" }?.bundled))
                case "/market/author_1/preview.png":
                    status = 200
                    body = Data([1, 2, 3])
                default:
                    XCTFail("Unexpected URL \(url)")
                    status = 404
                    body = Data()
                }
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                                        headerFields: ["ETag": etag, "Content-Length": "\(body.count)"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

private final class FailedMarketResponse: MarketResponse {
    override func startLoading() {
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"catalog-v1\"")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

final class MarketCommunityTests: XCTestCase {
    private func library(_ folder: URL, _ stub: URLProtocol.Type = MarketResponse.self) -> MarketLibrary {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.protocolClasses = [stub]
        return MarketLibrary(directory: folder, session: URLSession(configuration: config))
    }

    func testOriginCannotBeChosenByContributor() throws {
        let data = try catalog([contribution("pure_minimal")])
        let entry = try XCTUnwrap(MarketCatalog.decode(data, source: .submissions).first)
        XCTAssertEqual(entry.source, .submissions)
        XCTAssertNil(entry.bundled)
        let root = "https://ntm-theme-market.boos6.workers.dev/market/pure_minimal/"
        XCTAssertEqual(entry.downloadURLs.map(\.absoluteString), [root + "pure_minimal.ntm"])
        XCTAssertEqual(entry.previewURL?.absoluteString, root + "preview.png")
    }

    func testCommunityIDsPreserveCaseAndHyphensWithoutAllowingPathSeparators() throws {
        let mixedCase = try catalog([contribution("EVA-normal")])
        XCTAssertThrowsError(try MarketCatalog.decode(mixedCase))
        let theme = try XCTUnwrap(MarketCatalog.decode(mixedCase, source: .submissions).first)
        XCTAssertEqual(theme.downloadURLs.first?.path, "/market/EVA-normal/EVA-normal.ntm")
        XCTAssertEqual(theme.previewURL?.path, "/market/EVA-normal/preview.png")
        for id in ["../A", "A%2FB", "A/B", "A\\B", "A?x", "A#fragment", "A..B", ""] {
            XCTAssertThrowsError(try MarketCatalog.decode(catalog([contribution(id)]), source: .submissions))
        }
    }

    func testInvalidRowsIsolatedOnlyForCommunityAndInvalidIndexRejected() throws {
        var bad = try contribution()
        bad["download"] = "../other.ntm"
        var unsafeCover = try contribution()
        unsafeCover["preview"] = "https://example.org/preview.png"
        let broken: [Any] = [bad, unsafeCover, ["id": false], 0]
        let mixed = try catalog(broken + [contribution(), contribution()])
        XCTAssertThrowsError(try MarketCatalog.decode(mixed))
        XCTAssertEqual(try MarketCatalog.decode(mixed, source: .submissions).map(\.id), ["author_1"])
        XCTAssertThrowsError(try MarketCatalog.decode(catalog(broken), source: .submissions))
        XCTAssertThrowsError(try MarketCatalog.decode(catalog(Array(repeating: contribution(), count: 513)), source: .submissions))
        XCTAssertTrue(try MarketCatalog.decode(catalog([]), source: .submissions).isEmpty)
    }

    func testCollisionsDoNotShadowBundledOrRepositoryThemes() throws {
        let repository = try MarketCatalog.decode(MarketCatalog.seed("index"))
        let featured = MarketCatalog.featured
        var collision = try contribution("bmw_id6_compat")
        collision["sha256"] = String(repeating: "b", count: 64)
        var fresh = try contribution("new_id")
        fresh["sha256"] = String(repeating: "a", count: 64)
        let rows = try MarketCatalog.decode(catalog([collision, contribution(), fresh]), source: .submissions)
        let combined = MarketCatalog.merged(featured: featured, repository: repository, submissions: rows)
        XCTAssertEqual(combined.count, featured.count + repository.count + 1)
        XCTAssertEqual(combined.filter { $0.source == .submissions }.map(\.id), ["new_id"])
        XCTAssertTrue(combined.first?.isLocal == true)
    }

    func testRemoteIndexesCannotClaimTheBundledBMWEntry() throws {
        let raw = try JSONSerialization.jsonObject(with: MarketCatalog.seed("featured"))
        let featured = try XCTUnwrap(raw as? [[String: Any]])
        var bmw = try XCTUnwrap(featured.first { $0["id"] as? String == "bmw_id6_compat" })
        bmw["source"] = "repository"
        let data = try catalog([bmw, contribution()])
        XCTAssertThrowsError(try MarketCatalog.decode(data))
        XCTAssertEqual(try MarketCatalog.decode(data, source: .submissions).map(\.id), ["author_1"])
    }

    func testETagRefreshAndOfflineRecoveryKeepSourcesSeparate() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = library(dir)
        let first = try await store.entries(refresh: true, source: .submissions)
        let original = try await store.entries(refresh: true)
        let next = try await library(dir).entries(refresh: true, source: .submissions)
        XCTAssertEqual(first.map(\.id), ["author_1"])
        XCTAssertEqual(next.map(\.id), first.map(\.id))
        let offline = library(dir, FailedMarketResponse.self)
        do {
            _ = try await offline.entries(refresh: true, source: .submissions)
            XCTFail("Expected offline failure")
        } catch { XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet) }
        let cached = try await offline.entries(refresh: false, source: .submissions)
        let repo = try await offline.entries(refresh: false)
        XCTAssertEqual(cached.map(\.id), first.map(\.id))
        XCTAssertEqual(repo.map(\.id), original.map(\.id))
        XCTAssertFalse(repo.contains { $0.source == .submissions })
        try Data("invalid".utf8).write(to: dir.appendingPathComponent("submissions.json"))
        let repaired = try await store.entries(refresh: true, source: .submissions)
        XCTAssertEqual(repaired.map(\.id), first.map(\.id))
    }

    func testCommunityPreviewAndVerifiedOfflineDownload() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = library(dir)
        let entries = try await store.entries(refresh: true, source: .submissions)
        let entry = try XCTUnwrap(entries.first)
        let cover = try await store.submissionCover(entry)
        XCTAssertEqual(cover, Data([1, 2, 3]))
        let file = try await store.load(entry)
        let cached = try await library(dir, FailedMarketResponse.self).load(entry)
        XCTAssertEqual(cached.data, file.data)
        XCTAssertEqual(sha256Hex(file.data), entry.sha256)
        var corrupt = file.data
        corrupt[256] ^= 1
        XCTAssertThrowsError(try entry.verify(corrupt))
    }
}
