using System.Runtime.InteropServices;
using System.Text;

namespace Faro.Core;

public sealed record Origin(long Hwnd, string Host, string Agent);

/// <summary>
/// Encuentra la ventana desde la que se lanzó faro (terminal, VS Code, IntelliJ, consola...)
/// subiendo por el árbol de procesos padre.
/// </summary>
public static class WindowLocator
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PROCESSENTRY32W
    {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }

    delegate bool EnumWindowsProc(IntPtr h, IntPtr l);

    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr h, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr h, ref PROCESSENTRY32W e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr h, int idx);

    readonly record struct Proc(uint Ppid, string Exe);
    readonly record struct Win(IntPtr Hwnd, uint Pid, string Title);

    static readonly HashSet<string> StopAt = new(StringComparer.OrdinalIgnoreCase)
    { "explorer.exe", "svchost.exe", "services.exe", "wininit.exe", "winlogon.exe", "sihost.exe", "System", "[System Process]" };

    static readonly HashSet<string> ConsoleHosts = new(StringComparer.OrdinalIgnoreCase)
    { "conhost.exe", "OpenConsole.exe" };

    public static Origin Locate(string? cwd = null)
    {
        var agent = DetectAgentFromEnv();
        try
        {
            var procs = Snapshot();
            var children = procs.GroupBy(p => p.Value.Ppid).ToDictionary(g => g.Key, g => g.Select(x => x.Key).ToList());
            var windows = TopWindows();
            var folder = string.IsNullOrEmpty(cwd) ? "" : Path.GetFileName(cwd.TrimEnd('\\', '/'));

            var pid = (uint)Environment.ProcessId;
            var seen = new HashSet<uint>();
            for (var i = 0; i < 40 && procs.TryGetValue(pid, out var info) && seen.Add(pid); i++)
            {
                if (StopAt.Contains(info.Exe)) break;
                agent ??= AgentFromExe(info.Exe);

                var cands = new HashSet<uint> { pid };
                if (children.TryGetValue(pid, out var ch))
                    foreach (var c in ch)
                        if (ConsoleHosts.Contains(procs[c].Exe)) cands.Add(c);

                var mine = windows.Where(w => cands.Contains(w.Pid)).ToList();
                if (mine.Count > 0)
                {
                    var pick = folder.Length > 0
                        ? mine.FirstOrDefault(w => w.Title.Contains(folder, StringComparison.OrdinalIgnoreCase))
                        : default;
                    if (pick.Hwnd == IntPtr.Zero) pick = mine[0];
                    return new Origin(pick.Hwnd.ToInt64(), HostName(info.Exe), agent ?? "Agente");
                }
                pid = info.Ppid;
            }
        }
        catch (Exception e) { FaroPaths.WriteLog("locate: " + e.Message); }

        try
        {
            var byConsole = FromConsoles();
            if (byConsole is { } found) return new Origin(found.hwnd, found.host, agent ?? "Agente");
        }
        catch (Exception e) { FaroPaths.WriteLog("locate console: " + e.Message); }
        return new Origin(0, "", agent ?? "Agente");
    }

    /// <summary>
    /// Windows Terminal como terminal por defecto: la consola del agente es una pseudoconsola oculta
    /// cuyo "dueño" es la ventana real del terminal. Nos enganchamos a la consola de cada antecesor
    /// y seguimos ese dueño.
    /// </summary>
    static (long hwnd, string host)? FromConsoles()
    {
        var procs = Snapshot();
        var own = GetConsoleWindow();
        if (Resolve(own) is { } mine) return mine;
        // Solo soltamos nuestra consola si no la necesitamos para escribir (salida redirigida o sin consola visible).
        if (own != IntPtr.Zero && !Console.IsOutputRedirected) return null;

        var pid = (uint)Environment.ProcessId;
        var seen = new HashSet<uint>();
        try
        {
            for (var i = 0; i < 40 && procs.TryGetValue(pid, out var info) && seen.Add(pid); i++)
            {
                var parent = info.Ppid;
                if (!procs.TryGetValue(parent, out var pinfo) || StopAt.Contains(pinfo.Exe)) break;
                FreeConsole();
                if (AttachConsole(parent) && Resolve(GetConsoleWindow()) is { } hit) return hit;
                pid = parent;
            }
        }
        finally { FreeConsole(); }
        return null;

        (long, string)? Resolve(IntPtr cw)
        {
            if (cw == IntPtr.Zero) return null;
            // La PseudoConsoleWindow de ConPTY dice ser visible pero no lo es: manda su dueño (el terminal).
            var owner = GetWindow(cw, 4 /* GW_OWNER */);
            var target = owner != IntPtr.Zero && IsWindowVisible(owner) ? owner : IsWindowVisible(cw) ? cw : IntPtr.Zero;
            if (target == IntPtr.Zero) return null;
            GetWindowThreadProcessId(target, out var wpid);
            var exe = procs.TryGetValue(wpid, out var p) ? p.Exe : "conhost.exe";
            return (target.ToInt64(), HostName(exe));
        }
    }

    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);

    static string? DetectAgentFromEnv()
    {
        var explicitAgent = Environment.GetEnvironmentVariable("FARO_AGENT");
        if (!string.IsNullOrWhiteSpace(explicitAgent)) return explicitAgent;
        if (Environment.GetEnvironmentVariable("CLAUDECODE") == "1") return "Claude";
        if (Environment.GetEnvironmentVariable("CODEX_SANDBOX") is not null) return "Codex";
        if (Environment.GetEnvironmentVariable("GEMINI_CLI") is not null) return "Gemini";
        return null;
    }

    static string? AgentFromExe(string exe)
    {
        var e = exe.ToLowerInvariant();
        if (e.Contains("claude")) return "Claude";
        if (e.Contains("codex")) return "Codex";
        if (e.Contains("gemini")) return "Gemini";
        if (e.Contains("copilot")) return "Copilot";
        if (e.Contains("cursor")) return "Cursor";
        return null;
    }

    public static string HostName(string exe) => exe.ToLowerInvariant() switch
    {
        "windowsterminal.exe" => "Terminal",
        "code.exe" or "code - insiders.exe" => "VS Code",
        "idea64.exe" or "idea.exe" => "IntelliJ",
        "pwsh.exe" or "powershell.exe" => "PowerShell",
        "cmd.exe" => "CMD",
        "conhost.exe" or "openconsole.exe" => "Consola",
        _ => Path.GetFileNameWithoutExtension(exe)
    };

    static Dictionary<uint, Proc> Snapshot()
    {
        var map = new Dictionary<uint, Proc>();
        var snap = CreateToolhelp32Snapshot(0x2 /* TH32CS_SNAPPROCESS */, 0);
        if (snap == new IntPtr(-1)) return map;
        try
        {
            var e = new PROCESSENTRY32W { dwSize = (uint)Marshal.SizeOf<PROCESSENTRY32W>() };
            if (!Process32FirstW(snap, ref e)) return map;
            do { map[e.th32ProcessID] = new Proc(e.th32ParentProcessID, e.szExeFile); }
            while (Process32NextW(snap, ref e));
        }
        finally { CloseHandle(snap); }
        return map;
    }

    static List<Win> TopWindows()
    {
        var list = new List<Win>();
        EnumWindows((h, _) =>
        {
            if (!IsWindowVisible(h) || GetWindow(h, 4 /* GW_OWNER */) != IntPtr.Zero) return true;
            if ((GetWindowLongW(h, -20 /* GWL_EXSTYLE */) & 0x80 /* WS_EX_TOOLWINDOW */) != 0) return true;
            var sb = new StringBuilder(512);
            if (GetWindowTextW(h, sb, sb.Capacity) == 0) return true;
            GetWindowThreadProcessId(h, out var pid);
            list.Add(new Win(h, pid, sb.ToString()));
            return true;
        }, IntPtr.Zero);
        return list;
    }
}

public static class WindowActivator
{
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    public static bool Exists(long hwnd) => hwnd != 0 && IsWindow(new IntPtr(hwnd));

    public static bool Activate(long hwnd)
    {
        var h = new IntPtr(hwnd);
        if (h == IntPtr.Zero || !IsWindow(h)) return false;
        if (IsIconic(h)) ShowWindow(h, 9 /* SW_RESTORE */);
        if (SetForegroundWindow(h)) return true;
        // Windows bloquea a veces el cambio de foco: un toque de ALT lo desbloquea.
        keybd_event(0x12, 0, 0, UIntPtr.Zero);
        keybd_event(0x12, 0, 2, UIntPtr.Zero);
        return SetForegroundWindow(h);
    }
}
