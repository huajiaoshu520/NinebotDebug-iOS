import Foundation

/// Receives only the redacted snapshots shown by AppModel. The previous run
/// is consumed once at launch and kept in memory until cleared or replaced.
final class SessionLogStore {
    static let limit = 2_000
    private let file: URL
    private let queue = DispatchQueue(label: "ninebot.session-log", qos: .utility)
    // Only accessed on queue. Coalesce bursts without delaying live UI updates.
    private var pending: [String]?
    private var scheduled = false

    init(directory: URL) {
        file = directory.appendingPathComponent("session.json")
    }

    static func applicationStore() -> SessionLogStore? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return SessionLogStore(directory: base.appendingPathComponent("DiagnosticLogs", isDirectory: true))
    }

    func takePrevious() -> [String] {
        queue.sync {
            guard let data = try? Data(contentsOf: file) else { return [] }
            try? FileManager.default.removeItem(at: file)
            guard let lines = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return Array(lines.suffix(Self.limit))
        }
    }

    func save(_ redactedLines: [String]) {
        queue.async {
            self.pending = redactedLines
            guard !self.scheduled else { return }
            self.scheduled = true
            self.queue.asyncAfter(deadline: .now() + .milliseconds(250)) {
                self.scheduled = false
                self.writePending()
            }
        }
    }

    func flush() {
        queue.sync { writePending() }
    }

    func clear() {
        queue.sync {
            pending = nil
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func writePending() {
        guard let lines = pending else { return }
        pending = nil
        do {
            var directory = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let data = try JSONEncoder().encode(lines.suffix(Self.limit))
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Local storage may be unavailable. Keep live diagnostics usable.
            try? FileManager.default.removeItem(at: file)
        }
    }
}
