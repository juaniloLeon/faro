import AppKit
import CoreGraphics
import Darwin

public struct Origin {
    /// Codificado como (pid << 32) | numeroDeVentana. Así cabe en el mismo campo `hwnd` del protocolo de Windows.
    public let hwnd: Int64
    public let host: String
    public let agent: String
}

/// Equivale a WindowLocator (Windows): sube por los padres del proceso hasta dar con una app que tenga ventanas
/// (Terminal, iTerm, VS Code, IntelliJ...) y la usa como origen del aviso.
public enum WindowLocator {
    static let hostNames: [String: String] = [
        "com.apple.Terminal": "Terminal",
        "com.googlecode.iterm2": "iTerm",
        "com.mitchellh.ghostty": "Ghostty",
        "dev.warp.Warp-Stable": "Warp",
        "net.kovidgoyal.kitty": "kitty",
        "com.github.wez.wezterm": "WezTerm",
        "com.microsoft.VSCode": "VS Code",
        "com.microsoft.VSCodeInsiders": "VS Code",
        "com.jetbrains.intellij": "IntelliJ",
        "com.jetbrains.intellij.ce": "IntelliJ",
    ]

    public static func locate(cwd: String?) -> Origin {
        var agent = detectAgentFromEnv()
        let folder = cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        let windows = onScreenWindows()
        var pid = getpid()
        var seen = Set<pid_t>()

        for _ in 0..<40 {
            guard pid > 1, seen.insert(pid).inserted, let info = procInfo(pid) else { break }
            agent = agent ?? agentFromName(info.name)
            let mine = windows.filter { $0.pid == pid }
            if !mine.isEmpty {
                let pick = (folder.isEmpty ? nil : mine.first { $0.title.localizedCaseInsensitiveContains(folder) }) ?? mine[0]
                return Origin(hwnd: (Int64(pid) << 32) | (pick.number & 0xFFFF_FFFF),
                              host: hostName(pid: pid, fallback: info.name),
                              agent: agent ?? "Agente")
            }
            pid = info.ppid
        }
        return Origin(hwnd: 0, host: "", agent: agent ?? "Agente")
    }

    static func detectAgentFromEnv() -> String? {
        let env = ProcessInfo.processInfo.environment
        if let explicit = env["FARO_AGENT"], !explicit.trimmingCharacters(in: .whitespaces).isEmpty { return explicit }
        if env["CLAUDECODE"] == "1" { return "Claude" }
        if env["CODEX_SANDBOX"] != nil { return "Codex" }
        if env["GEMINI_CLI"] != nil { return "Gemini" }
        return nil
    }

    static func agentFromName(_ name: String) -> String? {
        let n = name.lowercased()
        if n.contains("claude") { return "Claude" }
        if n.contains("codex") { return "Codex" }
        if n.contains("gemini") { return "Gemini" }
        if n.contains("copilot") { return "Copilot" }
        if n.contains("cursor") { return "Cursor" }
        return nil
    }

    static func hostName(pid: pid_t, fallback: String) -> String {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return fallback }
        if let bundle = app.bundleIdentifier, let known = hostNames[bundle] { return known }
        return app.localizedName ?? fallback
    }

    /// Padre y nombre de un proceso (sysctl KERN_PROC_PID, sin depender de libproc).
    static func procInfo(_ pid: pid_t) -> (ppid: pid_t, name: String)? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafePointer(to: info.kp_proc.p_comm) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 17) { String(cString: $0) }
        }
        return (info.kp_eproc.e_ppid, name)
    }

    /// Ventanas visibles de capa normal. Sin permiso de "Grabación de pantalla" los títulos llegan vacíos,
    /// y entonces se usa la primera ventana de la app.
    static func onScreenWindows() -> [(pid: pid_t, number: Int64, title: String)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let num = (w[kCGWindowNumber as String] as? NSNumber)?.int64Value else { return nil }
            let title = (w[kCGWindowName as String] as? String) ?? ""
            return (pid, num, title)
        }
    }
}

public enum WindowActivator {
    static func app(_ hwnd: Int64) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid_t(hwnd >> 32))
    }

    public static func exists(_ hwnd: Int64) -> Bool {
        guard hwnd != 0, let app = app(hwnd) else { return false }
        return !app.isTerminated
    }

    /// Trae la app al frente. Si macOS no deja cambiar el foco desde el daemon, pide a la app que se active con osascript.
    public static func activate(_ hwnd: Int64) -> Bool {
        guard exists(hwnd), let app = app(hwnd) else { return false }
        app.activate(options: [.activateAllWindows])
        Thread.sleep(forTimeInterval: 0.15)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
        guard let bundle = app.bundleIdentifier else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application id \"\(bundle)\" to activate"]
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }
}
