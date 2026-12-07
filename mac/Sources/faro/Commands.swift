import Foundation
import FaroKit

enum Notices {
    static func normLevel(_ s: String?) throws -> String {
        switch (s ?? "green").lowercased() {
        case "green", "verde", "ok", "done", "success": return "green"
        case "yellow", "amarillo", "warn", "warning", "attention": return "yellow"
        case "red", "rojo", "error", "critical", "fail": return "red"
        case let x: throw FaroError("nivel desconocido: \(x) (green | yellow | red)", code: 2)
        }
    }

    static func notify(_ a: Args) throws -> Int32 {
        let level = try normLevel(a.get("level") ?? a.pos.first)
        guard let title = a.get("title") else { throw FaroError("falta --title", code: 2) }
        var body = a.get("body")
        if body == "-" {
            body = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let (hwnd, source) = origin(a, cwd: FileManager.default.currentDirectoryPath)
        let r = try sendNotice(level: level, title: title, body: body, source: source, hwnd: hwnd)
        print(r.ok ? "ok \(r.id ?? "")" : "error: \(r.error ?? "")")
        return r.ok ? 0 : 1
    }

    static func sendNotice(level: String, title: String, body: String?, source: String, hwnd: Int64) throws -> FaroResponse {
        let r = try CLI.call(FaroRequest(type: "notify", level: level, title: title, body: body, source: source, hwnd: hwnd))
        markNotified(hwnd)
        return r
    }

    /// Ventana de origen y etiqueta "Agente · carpeta · host" (igual que en Windows).
    static func origin(_ a: Args?, cwd: String?) -> (Int64, String) {
        let o = WindowLocator.locate(cwd: cwd)
        var hwnd = o.hwnd
        if let forced = (a?.get("hwnd") ?? ProcessInfo.processInfo.environment["FARO_HWND"]).flatMap({ Int64($0) }) {
            hwnd = forced
        }
        let agent = a?.get("agent") ?? o.agent
        let folder = cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let parts = [agent, folder, o.host].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return (hwnd, parts.joined(separator: " · "))
    }

    // Marca de "ya avisé" por ventana, para que los hooks no dupliquen avisos.
    static func notifiedURL(_ hwnd: Int64) -> URL { FaroPaths.state.appendingPathComponent("notified-\(hwnd).txt") }

    static func markNotified(_ hwnd: Int64) {
        try? String(Date().timeIntervalSince1970).write(to: notifiedURL(hwnd), atomically: true, encoding: .utf8)
    }

    static func lastNotified(_ hwnd: Int64) -> Date? {
        guard let s = try? String(contentsOf: notifiedURL(hwnd), encoding: .utf8),
              let t = Double(s) else { return nil }
        return Date(timeIntervalSince1970: t)
    }
}

enum Secrets {
    static let placeholder = "{secret}"

    static func run(_ a: Args) throws -> Int32 {
        let sub = a.pos.first?.lowercased()
        let name = a.pos.dropFirst().first
        switch sub {
        case "request", "ask": return try request(try need(name), a)
        case "exec", "run": return try exec(try need(name), a)
        case "list", "ls": return list()
        case "delete", "rm":
            let n = try need(name)
            let gone = SecretStore.delete(n)
            if PipeClient.isUp() { _ = try? PipeClient.send(FaroRequest(type: "secret-deleted", name: n)) }
            print(gone ? "secreto \(n) borrado" : "el secreto \(n) no existía")
            return 0
        case "get", "show", "read":
            throw FaroError("faro no muestra secretos. Úsalo con: faro secret exec NOMBRE --env VAR -- comando", code: 2)
        default:
            throw FaroError("uso: faro secret request|exec|list|delete NOMBRE ...", code: 2)
        }
    }

    static func need(_ name: String?) throws -> String {
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw FaroError("falta el NOMBRE del secreto", code: 2)
        }
        try SecretStore.validate(name)
        return name
    }

    static func request(_ name: String, _ a: Args) throws -> Int32 {
        if let existing = try SecretStore.meta(name), existing.expires > Date(), !a.has("force") {
            print("OK: el secreto \(name) ya está disponible (caduca \(hhmm(existing.expires))). " +
                  "Úsalo con: faro secret exec \(name) --env VAR -- <comando>")
            return 0
        }
        let timeout = a.int("timeout", 540)
        let (hwnd, source) = Notices.origin(a, cwd: FileManager.default.currentDirectoryPath)
        FileHandle.standardError.write(Data("faro: esperando a que el usuario introduzca \(name) (máx. \(timeout) s)...\n".utf8))
        let r = try CLI.call(FaroRequest(type: "secret-request", source: source, hwnd: hwnd, name: name,
                                         reason: a.get("reason") ?? "", ttlMinutes: a.int("ttl", 60),
                                         timeoutSeconds: timeout), responseTimeout: timeout + 15)
        Notices.markNotified(hwnd)
        guard r.ok else {
            print("NO DISPONIBLE: \(r.error ?? "sin detalle"). No insistas sin preguntar al usuario.")
            return 2
        }
        print("OK: el usuario guardó \(name) (caduca \(r.message ?? "")). " +
              "Úsalo con: faro secret exec \(name) --env VAR -- <comando>  (o --stdin / --arg)")
        return 0
    }

    static func list() -> Int32 {
        let items = SecretStore.list()
        if items.isEmpty { print("(no hay secretos guardados)"); return 0 }
        for m in items {
            let state = m.expires < Date() ? "CADUCADO" : "caduca \(hhmm(m.expires))"
            print("\(m.name)\t\(state)\t\(m.reason ?? "")")
        }
        return 0
    }

    static func exec(_ name: String, _ a: Args) throws -> Int32 {
        if a.rest.isEmpty { throw FaroError("falta el comando tras --", code: 2) }
        let env = a.get("env")
        let useStdin = a.has("stdin")
        let useArg = a.has("arg")
        if env == nil && !useStdin && !useArg {
            throw FaroError("indica cómo pasarlo: --env VAR, --stdin o --arg", code: 2)
        }
        if useArg && !a.rest.contains(where: { $0.contains(placeholder) }) {
            throw FaroError("con --arg, pon \(placeholder) en el argumento donde va el secreto", code: 2)
        }

        let value: String
        do {
            guard let v = try SecretStore.load(name) else {
                throw FaroError("el secreto \(name) no existe o caducó. Pídelo con: faro secret request \(name) --reason \"...\"", code: 4)
            }
            value = v
        } catch let e as FaroError {
            throw e
        } catch {
            throw FaroError("no se pudo leer \(name); pídelo de nuevo con --force", code: 4)
        }

        let cmd = a.rest.map { useArg ? $0.replacingOccurrences(of: placeholder, with: value) : $0 }
        let exe = try resolve(cmd[0])

        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(cmd.dropFirst())
        var environment = ProcessInfo.processInfo.environment
        if let env { environment[env] = value }
        p.environment = environment

        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError = err
        if useStdin { p.standardInput = inp }

        let group = DispatchGroup()
        pump(out.fileHandleForReading, to: .standardOutput, secret: value, group: group)
        pump(err.fileHandleForReading, to: .standardError, secret: value, group: group)
        try p.run()
        if useStdin {
            inp.fileHandleForWriting.write(Data(value.utf8))
            try? inp.fileHandleForWriting.close()
        }
        p.waitUntilExit()
        group.wait()
        let exit = p.terminationStatus

        if a.has("delete-after") && exit == 0 {
            SecretStore.delete(name)
            FileHandle.standardError.write(Data("faro: secreto \(name) usado y borrado del disco.\n".utf8))
        } else if !a.has("keep") {
            let (hwnd, source) = Notices.origin(a, cwd: FileManager.default.currentDirectoryPath)
            if (try? PipeClient.send(FaroRequest(type: "secret-used", source: source, hwnd: hwnd, name: name,
                                                 exitCode: Int(exit)))) != nil {
                FileHandle.standardError.write(Data("faro: secreto \(name) usado; el usuario decidirá si se borra (si no, caduca solo).\n".utf8))
            }
        }
        return exit
    }

    /// Copia la salida del hijo tapando el secreto. Trabaja por líneas completas, igual que la versión de Windows.
    static func pump(_ from: FileHandle, to: FileHandle, secret: String, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global().async {
            var pending = Data()
            while true {
                let chunk = from.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                while let nl = pending.firstIndex(of: 10) {
                    let line = Data(pending[...nl])
                    pending.removeSubrange(...nl)
                    to.write(mask(line, secret))
                }
            }
            if !pending.isEmpty { to.write(mask(pending, secret)) }
            group.leave()
        }
    }

    static func mask(_ data: Data, _ secret: String) -> Data {
        guard secret.count >= 4 else { return data }
        return Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: secret, with: "***").utf8)
    }

    /// Busca el ejecutable como lo haría el shell: directorio actual y luego PATH.
    static func resolve(_ cmd: String) throws -> String {
        let fm = FileManager.default
        if cmd.contains("/") {
            let full = URL(fileURLWithPath: cmd).standardizedFileURL.path
            if fm.isExecutableFile(atPath: full) { return full }
            throw FaroError("no encuentro el comando: \(cmd)", code: 2)
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let dirs = [fm.currentDirectoryPath] + path.split(separator: ":").map(String.init)
        for d in dirs {
            let full = (d as NSString).appendingPathComponent(cmd)
            if fm.isExecutableFile(atPath: full) { return full }
        }
        throw FaroError("no encuentro el comando: \(cmd)", code: 2)
    }

    static func hhmm(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
}
