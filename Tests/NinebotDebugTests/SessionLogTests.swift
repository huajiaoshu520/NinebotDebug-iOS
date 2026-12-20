import XCTest
@testable import NinebotDebug

final class SessionLogTests: XCTestCase {
    private func makeDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testBoundedSnapshotIsConsumedOnlyOnce() {
        let directory = makeDirectory()
        let writer = SessionLogStore(directory: directory)
        writer.save(["obsolete"])
        writer.save((0..<2005).map(String.init))
        writer.flush()
        let reader = SessionLogStore(directory: directory)
        let previous = reader.takePrevious()
        XCTAssertEqual(previous.count, 2000)
        XCTAssertEqual(previous.first, "5")
        XCTAssertEqual(previous.last, "2004")
        XCTAssertTrue(reader.takePrevious().isEmpty)
    }

    func testClearCancelsQueuedSaveAndLaterLogsSurvive() {
        let directory = makeDirectory()
        let store = SessionLogStore(directory: directory)
        store.save(["old"])
        store.flush()
        store.save(["pending"])
        store.clear()
        store.flush()
        XCTAssertTrue(SessionLogStore(directory: directory).takePrevious().isEmpty)
        store.save(["new"])
        store.flush()
        XCTAssertEqual(SessionLogStore(directory: directory).takePrevious(), ["new"])
    }

    @MainActor
    func testPreviousSessionUsesMaskedDataAndIndependentCopyAndClear() {
        let directory = makeDirectory()
        let model = AppModel(logStore: SessionLogStore(directory: directory))
        model.appendLog("[ID] SN=1RDA1234567890 auth=synthetic-value")
        model.client.onLog?("RX 5A A5 1E 04 3E 5B 01 DE AD BE EF")
        model.saveLogsBeforeSuspension()
        let next = AppModel(logStore: SessionLogStore(directory: directory))
        let previous = next.logTextForCopy(previous: true)
        XCTAssertTrue(previous.contains("SN=****7890 auth=****"))
        XCTAssertTrue(previous.contains("5B 01 ****"))
        XCTAssertFalse(previous.contains("DE AD BE EF"))
        XCTAssertFalse(previous.contains("synthetic-value"))
        XCTAssertFalse(previous.contains("1RDA1234567890"))
        next.clearLog()
        XCTAssertEqual(next.logTextForCopy(previous: true), previous)
        next.appendLog("new session")
        next.clearPreviousLog()
        XCTAssertTrue(next.logTextForCopy(previous: true).isEmpty)
        XCTAssertTrue(next.logTextForCopy().contains("new session"))
        next.saveLogsBeforeSuspension()
        XCTAssertTrue(SessionLogStore(directory: directory).takePrevious().last?.contains("new session") == true)
    }

    @MainActor
    func testLiveLogKeepsLatest2000Lines() {
        let model = AppModel()
        model.clearLog()
        for number in 0..<2004 { model.client.onLog?("RX entry \(number)") }
        _ = model.logTextForCopy()
        XCTAssertEqual(model.logLines.count, 2000)
        XCTAssertTrue(model.logLines.first?.hasSuffix("RX entry 4") == true)
        XCTAssertTrue(model.logLines.last?.hasSuffix("RX entry 2003") == true)
    }
}
