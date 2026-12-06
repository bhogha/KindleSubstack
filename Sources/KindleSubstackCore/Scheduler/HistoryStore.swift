import Foundation

public actor HistoryStore {
    private let fileURL: URL

    public init(directoryURL: URL? = nil) {
        let baseDir = directoryURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KindleSubstack", isDirectory: true)
        self.fileURL = baseDir.appendingPathComponent("history.json")
    }

    public func loadEntries() -> [DigestHistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([DigestHistoryEntry].self, from: data) else {
            return []
        }
        return entries.sorted { $0.createdAt > $1.createdAt }
    }

    public func append(_ entry: DigestHistoryEntry) throws {
        var entries = loadEntries()
        entries.insert(entry, at: 0)
        try save(entries)
    }

    public func sentMessageIDs() -> Set<String> {
        let entries = loadEntries().filter { $0.status == .sent }
        return Set(entries.flatMap(\.sentMessageIDs))
    }

    public func hasSentDigest(forWeekKey weekKey: String) -> Bool {
        loadEntries().contains { $0.weekKey == weekKey && $0.status == .sent }
    }

    public func clear() throws {
        try save([])
    }

    private func save(_ entries: [DigestHistoryEntry]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}
