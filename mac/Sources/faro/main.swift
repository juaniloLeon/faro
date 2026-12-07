import Foundation
import FaroKit

// Argumentos: posicionales, --opciones y todo lo que va tras "--". Igual que en la CLI de Windows.
struct Args {
    static let boolFlags: Set<String> = ["stdin", "arg", "delete-after", "keep", "force", "help"]

    var pos: [String] = []
    var opt: [String: String?] = [:]
    var rest: [String] = []

    init(_ input: [String]) {
        var i = 0
        while i < input.count {
            let s = input[i]
            if s == "--" { rest = Array(input[(i + 1)...]); break }
            if s.hasPrefix("--") {
                var key = String(s.dropFirst(2))
                var val: String?
                if let eq = key.firstIndex(of: "=") {
                    val = String(key[key.index(after: eq)...])
                    key = String(key[..<eq])
                } else if !Args.boolFlags.contains(key), i + 1 < input.count {
                    i += 1
                    val = input[i]
                }
                opt[key] = val
            } else {
                pos.append(s)
            }
            i += 1
        }
    }

    func get(_ k: String) -> String? { opt[k] ?? nil }
    func has(_ k: String) -> Bool { opt[k] != nil }
    func int(_ k: String, _ def: Int) -> Int { get(k).flatMap { Int($0) } ?? def }
}

enum CLI {
    static func run(_ argv: [String]) throws -> Int32 {
        guard let cmd = argv.first?.lowercased() else { usage(); return 0 }
        let a = Args(Array(argv.dropFirst()))
        switch cmd {
        case "notify", "n": return try Notices.notify(a)
        case "secret", "s": return try Secrets.run(a)
        case "hook": return Hooks.run(a.pos.first ?? "")
        case "history": _ = try call(FaroRequest(type: "history")); return 0
        case "close-all": _ = try call(FaroRequest(type: "close-all")); return 0
        case "start", "daemon":
            try ensureDaemon()
            print("faro en marcha")
            return 0
        case "stop":
            guard PipeClient.isUp() else { print("faro no estaba en marcha"); return 0 }
            _ = try PipeClient.send(FaroRequest(type: "stop"))
            print("faro detenido")
            return 0
        case "status", "ping":
            let up = PipeClient.isUp()
            print(up ? "faro en marcha" : "faro parado")
            return up ? 0 : 3
        case "where":
            let o = WindowLocator.locate(cwd: FileManager.default.currentDirectoryPath)
            print("hwnd=\(o.hwnd) host=\(o.host) agente=\(o.agent)")
            return 0
        case "help", "-h", "--help": usage(); return 0
        default:
            throw FaroError("comando desconocido: \(cmd) (prueba: faro help)", code: 2)
        }
    }

    /// Arranca el daemon si no está y espera a que responda.
    static func ensureDaemon() throws {
        if PipeClient.isUp() { return }
        let candidates = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/FaroDaemon.app"),
            URL(fileURLWithPath: "/Applications/FaroDaemon.app"),
        ]
        guard let app = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw FaroError("no encuentro FaroDaemon.app (¿ejecutaste mac/install.sh?)", code: 3)
        }
        // -g: en segundo plano, sin robar el foco; -j: oculto. Así no muere con el árbol de procesos del agente.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g", "-j", app.path]
        try p.run()
        p.waitUntilExit()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            if PipeClient.isUp() { return }
        }
        throw FaroError("el daemon de faro no arranca (mira ~/Library/Application Support/faro/faro.log)", code: 3)
    }

    static func call(_ r: FaroRequest, responseTimeout: Int = 10) throws -> FaroResponse {
        try ensureDaemon()
        return try PipeClient.send(r, responseTimeout: responseTimeout)
    }

    static func usage() {
        print("""
        faro — avisos y secretos para agentes

        AVISOS
          faro notify --level green|yellow|red --title "..." [--body "..." | --body -]
                      [--agent NOMBRE] [--hwnd N]
            green  = completado ok (se cierra solo a los 30 s, queda en el historial)
            yellow = requiere atención (se queda delante)
            red    = algo grave (se queda delante, con sonido)

        SECRETOS (nunca pasan por el chat; se guardan en el Llavero de macOS)
          faro secret request NOMBRE --reason "para qué" [--ttl MIN=60] [--timeout SEG=540] [--force]
          faro secret exec NOMBRE --env VAR      [--delete-after|--keep] -- comando args...
          faro secret exec NOMBRE --stdin        [--delete-after|--keep] -- comando args...
          faro secret exec NOMBRE --arg          [--delete-after|--keep] -- comando ... {secret} ...
          faro secret list
          faro secret delete NOMBRE

        OTROS
          faro history | close-all | start | stop | status | where
          faro hook claude-prompt|claude-stop|claude-notification|guard   (leen JSON por stdin)

        Códigos: 0 ok · 1 error · 2 uso/cancelado/agotado · 3 daemon · 4 secreto inexistente
        """)
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
do {
    exit(try CLI.run(Array(CommandLine.arguments.dropFirst())))
} catch let e as FaroError {
    FileHandle.standardError.write(Data("faro: \(e.message)\n".utf8))
    exit(e.code)
} catch {
    FileHandle.standardError.write(Data("faro: \(error.localizedDescription)\n".utf8))
    exit(1)
}
