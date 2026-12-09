import Foundation

/// Equivalente a FaroPaths (Windows): todo bajo ~/Library/Application Support/faro.
public enum FaroPaths {
    public static let root: URL = ensureDir(
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("faro", isDirectory: true))

    public static var secrets: URL { ensureDir(root.appendingPathComponent("secrets", isDirectory: true)) }
    public static var state: URL { ensureDir(root.appendingPathComponent("state", isDirectory: true)) }
    public static var history: URL { root.appendingPathComponent("history.jsonl") }
    public static var log: URL { root.appendingPathComponent("faro.log") }
    /// Socket de dominio Unix, solo para el usuario actual (equivale al named pipe CurrentUserOnly).
    public static var socket: String { root.appendingPathComponent("faro.sock").path }
    public static var lock: String { root.appendingPathComponent("daemon.lock").path }

    @discardableResult
    static func ensureDir(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    public static func writeLog(_ msg: String) {
        let line = "\(stamp.string(from: Date())) \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        if !FileManager.default.fileExists(atPath: log.path) {
            FileManager.default.createFile(atPath: log.path, contents: nil)
        }
        if let h = try? FileHandle(forWritingTo: log) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        }
    }
}
