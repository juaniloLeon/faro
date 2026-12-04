using System.Diagnostics;
using System.Text;
using Faro.Core;

namespace Faro.Cli;

sealed class FaroError(string message, int code = 1) : Exception(message)
{
    public int Code { get; } = code;
}

/// <summary>Argumentos: posicionales, --opciones y todo lo que va tras "--".</summary>
sealed class Args
{
    static readonly HashSet<string> BoolFlags = new(StringComparer.OrdinalIgnoreCase)
    { "stdin", "arg", "delete-after", "keep", "force", "help" };

    public List<string> Pos { get; } = new();
    public Dictionary<string, string?> Opt { get; } = new(StringComparer.OrdinalIgnoreCase);
    public List<string> Rest { get; } = new();

    public static Args Parse(IEnumerable<string> input)
    {
        var a = new Args();
        var list = input.ToList();
        for (var i = 0; i < list.Count; i++)
        {
            var s = list[i];
            if (s == "--") { a.Rest.AddRange(list.Skip(i + 1)); break; }
            if (s.StartsWith("--"))
            {
                var key = s[2..];
                string? val = null;
                var eq = key.IndexOf('=');
                if (eq >= 0) { val = key[(eq + 1)..]; key = key[..eq]; }
                else if (!BoolFlags.Contains(key) && i + 1 < list.Count) val = list[++i];
                a.Opt[key] = val;
            }
            else a.Pos.Add(s);
        }
        return a;
    }

    public string? Get(string k) => Opt.TryGetValue(k, out var v) ? v : null;
    public bool Has(string k) => Opt.ContainsKey(k);
    public int Int(string k, int def) => int.TryParse(Get(k), out var v) ? v : def;
}

static class Program
{
    static int Main(string[] argv)
    {
        var utf8 = new UTF8Encoding(false);
        if (Console.IsOutputRedirected) Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), utf8) { AutoFlush = true });
        if (Console.IsErrorRedirected) Console.SetError(new StreamWriter(Console.OpenStandardError(), utf8) { AutoFlush = true });

        try { return Run(argv); }
        catch (FaroError e) { Console.Error.WriteLine("faro: " + e.Message); return e.Code; }
        catch (Exception e) { Console.Error.WriteLine("faro: " + e.Message); return 1; }
    }

    static int Run(string[] argv)
    {
        if (argv.Length == 0) { Usage(); return 0; }
        var cmd = argv[0].ToLowerInvariant();
        var a = Args.Parse(argv.Skip(1));
        switch (cmd)
        {
            case "notify": case "n": return Notify(a);
            case "secret": case "s": return Secrets.Run(a);
            case "hook": return Hooks.Run(a.Pos.FirstOrDefault() ?? "");
            case "history": Call(new FaroRequest { Type = "history" }); return 0;
            case "close-all": Call(new FaroRequest { Type = "close-all" }); return 0;
            case "start": case "daemon": EnsureDaemon(); Console.WriteLine("faro en marcha"); return 0;
            case "stop":
                if (!PipeClient.IsUp()) { Console.WriteLine("faro no estaba en marcha"); return 0; }
                PipeClient.Send(new FaroRequest { Type = "stop" });
                Console.WriteLine("faro detenido");
                return 0;
            case "status": case "ping":
                Console.WriteLine(PipeClient.IsUp() ? "faro en marcha" : "faro parado");
                return PipeClient.IsUp() ? 0 : 3;
            case "where":
                var o = WindowLocator.Locate(Environment.CurrentDirectory);
                Console.WriteLine($"hwnd={o.Hwnd} host={o.Host} agente={o.Agent}");
                return 0;
            case "help": case "-h": case "--help": Usage(); return 0;
            default: throw new FaroError($"comando desconocido: {cmd} (prueba: faro help)", 2);
        }
    }

    // ---------- avisos ----------

    public static string NormLevel(string? level) => (level ?? "green").ToLowerInvariant() switch
    {
        "green" or "verde" or "ok" or "done" or "success" => "green",
        "yellow" or "amarillo" or "warn" or "warning" or "attention" => "yellow",
        "red" or "rojo" or "error" or "critical" or "fail" => "red",
        var x => throw new FaroError($"nivel desconocido: {x} (green | yellow | red)", 2)
    };

    static int Notify(Args a)
    {
        var level = NormLevel(a.Get("level") ?? a.Pos.ElementAtOrDefault(0));
        var title = a.Get("title") ?? throw new FaroError("falta --title", 2);
        var body = a.Get("body");
        if (body == "-") body = Console.In.ReadToEnd().Trim();
        var (hwnd, source) = Origin(a, Environment.CurrentDirectory);
        var r = SendNotice(level, title, body, source, hwnd);
        Console.WriteLine(r.Ok ? $"ok {r.Id}" : "error: " + r.Error);
        return r.Ok ? 0 : 1;
    }

    public static FaroResponse SendNotice(string level, string title, string? body, string source, long hwnd)
    {
        var r = Call(new FaroRequest { Type = "notify", Level = level, Title = title, Body = body, Source = source, Hwnd = hwnd });
        MarkNotified(hwnd);
        return r;
    }

    /// <summary>Ventana de origen y etiqueta "Agente · carpeta · host".</summary>
    public static (long hwnd, string source) Origin(Args? a, string? cwd)
    {
        var o = WindowLocator.Locate(cwd);
        long hwnd = o.Hwnd;
        if (long.TryParse(a?.Get("hwnd") ?? Environment.GetEnvironmentVariable("FARO_HWND"), out var forced)) hwnd = forced;
        var agent = a?.Get("agent") ?? o.Agent;
        var folder = string.IsNullOrEmpty(cwd) ? "" : Path.GetFileName(cwd.TrimEnd('\\', '/'));
        var parts = new[] { agent, folder, o.Host }.Where(s => !string.IsNullOrWhiteSpace(s));
        return (hwnd, string.Join(" · ", parts));
    }

    // Marca de "ya avisé" por ventana, para que los hooks no dupliquen avisos.
    static string NotifiedPath(long hwnd) => Path.Combine(FaroPaths.State, $"notified-{hwnd}.txt");
    public static void MarkNotified(long hwnd)
    {
        try { File.WriteAllText(NotifiedPath(hwnd), DateTime.UtcNow.Ticks.ToString()); } catch { }
    }
    public static DateTime? LastNotified(long hwnd)
    {
        try { return new DateTime(long.Parse(File.ReadAllText(NotifiedPath(hwnd))), DateTimeKind.Utc); }
        catch { return null; }
    }

    // ---------- daemon ----------

    public static void EnsureDaemon()
    {
        if (PipeClient.IsUp()) return;
        var exe = Path.Combine(AppContext.BaseDirectory, "FaroDaemon.exe");
        if (!File.Exists(exe)) throw new FaroError("no encuentro FaroDaemon.exe junto a faro.exe", 3);
        try
        {
            // Lanzado a través de explorer para que no muera con el árbol de procesos del agente.
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{exe}\"") { UseShellExecute = false });
        }
        catch
        {
            Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true });
        }
        var sw = Stopwatch.StartNew();
        while (sw.ElapsedMilliseconds < 10000)
        {
            Thread.Sleep(250);
            if (PipeClient.IsUp()) return;
        }
        throw new FaroError("el daemon de faro no arranca (mira %LOCALAPPDATA%\\faro\\faro.log)", 3);
    }

    public static FaroResponse Call(FaroRequest r, int responseTimeoutMs = 10000)
    {
        EnsureDaemon();
        return PipeClient.Send(r, 2000, responseTimeoutMs);
    }

    static void Usage() => Console.WriteLine("""
        faro — avisos y secretos para agentes

        AVISOS
          faro notify --level green|yellow|red --title "..." [--body "..." | --body -]
                      [--agent NOMBRE] [--hwnd N]
            green  = completado ok (se cierra solo a los 30 s, queda en el historial)
            yellow = requiere atención (se queda delante)
            red    = algo grave (se queda delante, con sonido)

        SECRETOS (nunca pasan por el chat)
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
        """);
}
