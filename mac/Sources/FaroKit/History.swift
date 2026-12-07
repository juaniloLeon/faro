import Foundation

public struct HistoryEntry: Codable, Identifiable {
    public var id: String
    public var kind: String
    public var level: String
    public var title: String
    public var body: String?
    public var source: String?
    public var hwnd: Int64
    public var time: Date

    public init(id: String, kind: String, level: String, title: String, body: String?,
                source: String?, hwnd: Int64, time: Date) {
        self.id = id; self.kind = kind; self.level = level; self.title = title
        self.body = body; self.source = source; self.hwnd = hwnd; self.time = time
    }
}

/// Historial en JSONL (igual que en Windows: history.jsonl, máx. ~2000 entradas).
public enum HistoryStore {
    static let keep = 2000

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func append(_ entry: HistoryEntry) {
        guard var line = try? encoder.encode(entry) else { return }
        line.append(10)
        if !FileManager.default.fileExists(atPath: FaroPaths.history.path) {
            FileManager.default.createFile(atPath: FaroPaths.history.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: FaroPaths.history) else { return }
        h.seekToEndOfFile()
        h.write(line)
        try? h.close()
    }

    /// Más reciente primero, por fecha real.
    public static func load(max: Int = 300) -> [HistoryEntry] {
        guard let text = try? String(contentsOf: FaroPaths.history, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n").map(String.init)
        if lines.count > Int(Double(keep) * 1.5) {
            lines = Array(lines.suffix(keep))
            try? (lines.joined(separator: "\n") + "\n").write(to: FaroPaths.history, atomically: true, encoding: .utf8)
        }
        let entries = lines.compactMap { try? decoder.decode(HistoryEntry.self, from: Data($0.utf8)) }
        return Array(entries.sorted { $0.time > $1.time }.prefix(max))
    }

    public static func clear() {
        try? FileManager.default.removeItem(at: FaroPaths.history)
    }
}
