import Foundation

/// MTH1 FS_STAT / FS_LIST layouts from MiOSFlasherCore MthClient.swift.
/// File names are for display only. The only directory requested is /data/mios.
struct ThemeStorage: Sendable, Equatable {
    struct Entry: Identifiable, Sendable, Equatable {
        let name: String
        let size: Int
        let isDirectory: Bool
        let tag: Int
        var id: String { name }

        init?(record: Data) {
            guard record.count == 72, record.u8(4) <= 1,
                  let end = record.dropFirst(8).firstIndex(of: 0),
                  let text = String(data: record[record.startIndex + 8..<end], encoding: .utf8),
                  !text.isEmpty, text != ".", text != "..",
                  !text.contains("/"), !text.contains("\\"),
                  text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            name = text
            size = Int(record.u32le(0))
            isDirectory = record.u8(4) == 1
            tag = record.u8(5)
        }
    }

    let totalBytes: Int
    let freeBytes: Int
    let usedBytes: Int
    let miosBytes: Int
    let orphanBytes: Int
    let blockSize: Int
    let miosFiles: Int
    let orphanFiles: Int
    let reclaimedBytes: Int
    let reclaimedFiles: Int
    private(set) var session: VehicleSession?
    var entries: [Entry]?
    var usedFraction: Double { Double(usedBytes) / Double(totalBytes) }
    var canClean: Bool { session != nil && orphanFiles > 0 && orphanBytes > 0 }

    mutating func invalidateCleanup() { session = nil }

    init?(payload: Data, session: VehicleSession?, reclaimedBytes: Int = 0, reclaimedFiles: Int = 0) {
        guard payload.count == 24 else { return nil }
        totalBytes = Int(payload.u32le(0))
        freeBytes = Int(payload.u32le(4))
        usedBytes = Int(payload.u32le(8))
        miosBytes = Int(payload.u32le(12))
        orphanBytes = Int(payload.u32le(16))
        blockSize = payload.u16le(20)
        miosFiles = payload.u8(22)
        orphanFiles = payload.u8(23)
        guard totalBytes > 0, freeBytes + usedBytes == totalBytes,
              blockSize > 0, blockSize <= totalBytes,
              orphanBytes <= miosBytes, miosBytes <= usedBytes, orphanFiles <= miosFiles,
              orphanBytes == 0 || orphanFiles > 0 else { return nil }
        self.session = session
        self.reclaimedBytes = reclaimedBytes
        self.reclaimedFiles = reclaimedFiles
    }
}
