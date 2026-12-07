import Foundation
import FaroKit

/// Adaptadores para los hooks de Claude Code. Leen el JSON del evento por stdin.
/// Nunca deben romper al agente: ante cualquier error, salen con 0 sin decir nada.
enum Hooks {
    static func run(_ sub: String) -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        do {
            switch sub {
            case "claude-prompt": try prompt(json)
            case "claude-stop": try stop(json)
            case "claude-notification": try notification(json)
            case "guard": try guardTool(json)
            default: break
            }
        } catch {
            FaroPaths.writeLog("hook \(sub): \(error.localizedDescription)")
        }
        return 0
    }

    static func str(_ j: [String: Any], _ key: String) -> String? { j[key] as? String }

    static func startFile(_ j: [String: Any]) -> URL {
        let raw = str(j, "session_id") ?? "default"
        let id = String(raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" })
        return FaroPaths.state.appendingPathComponent("claude-\(id).start")
    }

    static func turnStart(_ j: [String: Any]) -> Date? {
        guard let s = try? String(contentsOf: startFile(j), encoding: .utf8), let t = Double(s) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    static func prompt(_ j: [String: Any]) throws {
        try String(Date().timeIntervalSince1970).write(to: startFile(j), atomically: true, encoding: .utf8)
    }

    /// Al acabar un turno largo sin que el agente haya avisado, aviso verde con su último mensaje.
    static func stop(_ j: [String: Any]) throws {
        if (j["stop_hook_active"] as? Bool) == true { return }
        guard let start = turnStart(j) else { return }
        let elapsed = Date().timeIntervalSince(start)
        let minSeconds = Double(ProcessInfo.processInfo.environment["FARO_STOP_MIN_SECONDS"] ?? "") ?? 90
        if elapsed < minSeconds { return }

        let (hwnd, source) = Notices.origin(nil, cwd: str(j, "cwd"))
        if let last = Notices.lastNotified(hwnd), last > start { return }

        let body = str(j, "last_assistant_message") ?? lastAssistantText(str(j, "transcript_path"))
        _ = try Notices.sendNotice(level: "green", title: "Tarea terminada · \(fmt(elapsed))",
                                   body: clean(body, 450), source: source, hwnd: hwnd)
    }

    static func notification(_ j: [String: Any]) throws {
        // Solo cubre los casos en que el harness bloquea al agente y no puede avisar él mismo.
        let title: String
        switch str(j, "notification_type") ?? "" {
        case "permission_prompt": title = "Necesita tu permiso"
        case "elicitation_dialog": title = "Necesita que respondas"
        default: return
        }
        let msg = str(j, "message") ?? "El agente está esperando."
        let (hwnd, source) = Notices.origin(nil, cwd: str(j, "cwd"))
        _ = try Notices.sendNotice(level: "yellow", title: title, body: clean(msg, 300), source: source, hwnd: hwnd)
    }

    /// Patrones que delatan intentos de leer secretos. Cubre el directorio de metadatos y el Llavero.
    static let forbidden: [NSRegularExpression] = [
        #"faro[\\/]+secrets"#,
        #"SecItem(CopyMatching|Copy)|kSecReturnData|find-(generic|internet)-password[^\n]*faro"#,
        #"faro\.secret\.v1"#,
        #"faro(\.exe)?[\"']?\s+secret\s+(get|show|read)\b"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// PreToolUse: bloquea cualquier intento de leer los secretos guardados.
    static func guardTool(_ j: [String: Any]) throws {
        // JSONSerialization escapa las barras (\/) igual que la versión de Windows; los patrones lo contemplan.
        let toolInput = (j["tool_input"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        let range = NSRange(toolInput.startIndex..., in: toolInput)
        guard forbidden.contains(where: { $0.firstMatch(in: toolInput, range: range) != nil }) else { return }
        let deny: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason":
                    "faro: los secretos no se leen. Úsalos con `faro secret exec NOMBRE --env VAR -- comando` (o --stdin / --arg).",
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: deny)
        print(String(decoding: data, as: UTF8.self))
    }

    static func lastAssistantText(_ transcript: String?) -> String? {
        guard let transcript, let text = try? String(contentsOfFile: transcript, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n").suffix(400)
        for line in lines.reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            let joined = content.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }
                .joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespaces).isEmpty { return joined }
        }
        return nil
    }

    static func clean(_ s: String?, _ max: Int) -> String? {
        guard var t = s, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        t = t.replacingOccurrences(of: "```[\\s\\S]*?```", with: "[código]", options: .regularExpression)
        t = t.replacingOccurrences(of: "[*_`#>]+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= max ? t : String(t.prefix(max)).trimmingCharacters(in: .whitespaces) + "…"
    }

    static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t)
        if s >= 3600 { return "\(s / 3600) h \((s % 3600) / 60) min" }
        if s >= 60 { return "\(s / 60) min \(s % 60) s" }
        return "\(s) s"
    }
}
