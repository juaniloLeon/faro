import Foundation
import Darwin

/// Error con código de salida (igual que FaroError en la CLI de Windows).
public struct FaroError: Error, LocalizedError {
    public let message: String
    public let code: Int32
    public init(_ message: String, code: Int32 = 1) { self.message = message; self.code = code }
    public var errorDescription: String? { message }
}

public enum Level: Int, Codable {
    case green = 0, yellow = 1, red = 2

    public static func parse(_ s: String?) -> Level {
        switch (s ?? "").lowercased() {
        case "red": return .red
        case "yellow": return .yellow
        default: return .green
        }
    }

    public var name: String {
        switch self {
        case .green: return "green"
        case .yellow: return "yellow"
        case .red: return "red"
        }
    }
}

/// Petición de la CLI al daemon. Mismos nombres de campo que en Windows (JSON camelCase).
public struct FaroRequest: Codable {
    public var type: String
    public var level: String?
    public var title: String?
    public var body: String?
    public var source: String?
    public var hwnd: Int64
    public var name: String?
    public var reason: String?
    public var ttlMinutes: Int
    public var timeoutSeconds: Int
    public var exitCode: Int

    public init(type: String, level: String? = nil, title: String? = nil, body: String? = nil,
                source: String? = nil, hwnd: Int64 = 0, name: String? = nil, reason: String? = nil,
                ttlMinutes: Int = 0, timeoutSeconds: Int = 0, exitCode: Int = 0) {
        self.type = type; self.level = level; self.title = title; self.body = body
        self.source = source; self.hwnd = hwnd; self.name = name; self.reason = reason
        self.ttlMinutes = ttlMinutes; self.timeoutSeconds = timeoutSeconds; self.exitCode = exitCode
    }

    enum CodingKeys: String, CodingKey {
        case type, level, title, body, source, hwnd, name, reason, ttlMinutes, timeoutSeconds, exitCode
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        level = try c.decodeIfPresent(String.self, forKey: .level)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        hwnd = try c.decodeIfPresent(Int64.self, forKey: .hwnd) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
        ttlMinutes = try c.decodeIfPresent(Int.self, forKey: .ttlMinutes) ?? 0
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 0
        exitCode = try c.decodeIfPresent(Int.self, forKey: .exitCode) ?? 0
    }
}

public struct FaroResponse: Codable {
    public var ok: Bool
    public var id: String?
    public var error: String?
    public var message: String?

    public init(ok: Bool, id: String? = nil, error: String? = nil, message: String? = nil) {
        self.ok = ok; self.id = id; self.error = error; self.message = message
    }

    public static func success(_ message: String? = nil, id: String? = nil) -> FaroResponse {
        FaroResponse(ok: true, id: id, message: message)
    }
    public static func fail(_ error: String) -> FaroResponse { FaroResponse(ok: false, error: error) }
}

public enum FaroJSON {
    public static func encode<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
    public static let decoder = JSONDecoder()
}

// MARK: - Transporte: una línea JSON por petición sobre un socket Unix.

enum Socket {
    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) { p in
            p.withMemoryRebound(to: CChar.self, capacity: bytes.count) { dst in
                for (i, b) in bytes.enumerated() { dst[i] = b }
            }
        }
        return addr
    }

    static func setTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, size)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, size)
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var sent = 0
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            while sent < data.count {
                let n = write(fd, base + sent, data.count - sent)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    /// Lee hasta el primer salto de línea. Devuelve nil si se cierra o expira.
    static func readLine(_ fd: Int32) -> Data? {
        var buf = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { return buf.isEmpty ? nil : buf }
            if let nl = chunk[0..<n].firstIndex(of: 10) {
                buf.append(contentsOf: chunk[0..<nl])
                return buf
            }
            buf.append(contentsOf: chunk[0..<n])
            if buf.count > 1_000_000 { return nil }
        }
    }
}

/// Cliente (lo usa la CLI).
public enum PipeClient {
    public static func send(_ req: FaroRequest, responseTimeout: Int = 10) throws -> FaroResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw FaroError("no pude crear el socket") }
        defer { close(fd) }
        Socket.setTimeout(fd, seconds: responseTimeout)
        guard var addr = Socket.address(FaroPaths.socket) else { throw FaroError("ruta de socket demasiado larga") }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { throw FaroError("faro no está en marcha") }
        var line = try FaroJSON.encode(req)
        line.append(10)
        guard Socket.writeAll(fd, line) else { throw FaroError("no pude enviar la petición") }
        guard let reply = Socket.readLine(fd) else {
            throw FaroError("faro no respondió a tiempo")
        }
        return try FaroJSON.decoder.decode(FaroResponse.self, from: reply)
    }

    public static func isUp() -> Bool {
        (try? send(FaroRequest(type: "ping"), responseTimeout: 2))?.ok ?? false
    }
}

/// Servidor (lo usa el daemon). Cada conexión: una petición, una respuesta.
public final class PipeServer {
    public typealias Handler = (FaroRequest) async -> FaroResponse
    private let handler: Handler
    private var listenFd: Int32 = -1

    public init(handler: @escaping Handler) { self.handler = handler }

    public func start() throws {
        unlink(FaroPaths.socket)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var addr = Socket.address(FaroPaths.socket) else { throw FaroError("no pude abrir el socket") }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0, listen(fd, 16) == 0 else { throw FaroError("no pude escuchar en \(FaroPaths.socket)") }
        chmod(FaroPaths.socket, 0o600)
        listenFd = fd
        let thread = Thread { [weak self] in self?.acceptLoop() }
        thread.name = "faro-accept"
        thread.start()
    }

    public func stop() {
        if listenFd >= 0 { close(listenFd); listenFd = -1 }
        unlink(FaroPaths.socket)
    }

    private func acceptLoop() {
        while listenFd >= 0 {
            let client = accept(listenFd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                usleep(100_000)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { self.serve(client) }
        }
    }

    private func serve(_ fd: Int32) {
        Socket.setTimeout(fd, seconds: 60)
        guard let line = Socket.readLine(fd),
              let req = try? FaroJSON.decoder.decode(FaroRequest.self, from: line) else {
            close(fd)
            return
        }
        let handler = self.handler
        Task.detached {
            let resp = await handler(req)
            var out = (try? FaroJSON.encode(resp)) ?? Data("{\"ok\":false}".utf8)
            out.append(10)
            _ = Socket.writeAll(fd, out)
            close(fd)
        }
    }
}

/// Evita dos daemons a la vez (equivale al Mutex de App.xaml.cs).
public enum SingleInstance {
    public static func acquire(_ path: String) -> Int32? {
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return nil }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        close(fd)
        return nil
    }
}
