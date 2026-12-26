import Foundation
import ImageIO
import XCTest
@testable import NinebotDebug

final class MarketCatalogTests: XCTestCase {
    func testPinnedCoverThumbnailsDecodeWithoutNetwork() throws {
        let catalog = try MarketCatalog.decode(MarketCatalog.seed("index"))
        for theme in MarketCatalog.featured + catalog {
            if theme.bundled == nil && !theme.isVendor {
                XCTAssertNil(theme.bundledCover)
                continue
            }
            let path = try XCTUnwrap(theme.bundledCover)
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(path as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertGreaterThanOrEqual(image.width, 112)
            XCTAssertGreaterThanOrEqual(image.height, 63)
        }
    }

    func testBundledCatalogAndVerifiedOfflinePackages() async throws {
        let library = MarketLibrary(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let community = try await library.entries(refresh: false)
        let featured = MarketCatalog.featured
        XCTAssertEqual(community.count, 3)
        XCTAssertEqual(featured.count, 5)
        for theme in community + featured {
            if theme.bundled != nil {
                let file = try await library.load(theme)
                XCTAssertEqual(sha256Hex(file.data), theme.sha256)
                var damaged = file.data
                damaged[301] ^= 1
                XCTAssertThrowsError(try theme.verify(damaged))
            }
            if !theme.isLocal {
                XCTAssertEqual(theme.downloadURLs.count, 2)
                XCTAssertTrue(theme.downloadURLs.allSatisfy { $0.scheme == "https" })
            }
        }
    }

    func testRemoteCatalogCannotRedirectToExternalOrBundledPaths() throws {
        let seed = try MarketCatalog.seed("index")
        let source = String(decoding: seed, as: UTF8.self)
        for destination in ["https://example.com/t.ntm", "../theme.ntm", "theme.ntm", "BMW_iD6_V27_Compat.ntm", "pure_minimal%2Fpure_minimal.ntm"] {
            let raw = Data(source.replacingOccurrences(of: "pure_minimal/pure_minimal.ntm", with: destination).utf8)
            XCTAssertThrowsError(try MarketCatalog.decode(raw))
        }
        let duplicate = source.replacingOccurrences(of: "ranger", with: "pure_minimal")
        XCTAssertThrowsError(try MarketCatalog.decode(Data(duplicate.utf8)))
    }

    func testCachedThemeMustStillMatchSHAAndCRC() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = MarketLibrary(directory: folder)
        let index = try await library.entries(refresh: false)
        let source = try XCTUnwrap(index.first { $0.id == "pure_minimal" })
        let verified = try await library.load(source)
        let copy = MarketTheme(id: "copy", name: "copy", author: "", description: "", version: "", size: source.size,
                               sha256: source.sha256, crc32: source.crc32, preview: "copy/preview.png",
                               download: "copy/copy.ntm", firmware: "", license: "")
        let path = folder.appendingPathComponent(source.sha256 + ".ntm")
        try verified.data.write(to: path)
        let offline = try await library.load(copy)
        XCTAssertEqual(offline.data, verified.data)
        let mismatch = MarketTheme(id: "copy", name: "copy", author: "", description: "", version: "", size: source.size,
                                   sha256: source.sha256, crc32: "0x00000000", preview: copy.preview,
                                   download: copy.download, firmware: "", license: "")
        XCTAssertThrowsError(try mismatch.verify(offline.data))
        try await library.remove(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }
}

extension MarketCatalogTests {
    func testOnlyXiaomiAmongFeaturedRequiresMarket2() throws {
        let catalog = MarketCatalog.featured
        XCTAssertEqual(catalog.filter { NTMFile.market2Digests.contains($0.sha256) }.map(\.id), ["xiaomi_os"])
        XCTAssertFalse(try NTMFile.bundledAlternative().requiresMarket2)
    }
}
