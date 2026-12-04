using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Faro.Core;

namespace Faro.Cli;

/// <summary>
/// Adaptadores para los hooks de Claude Code. Leen el JSON del evento por stdin.
/// Nunca deben romper al agente: ante cualquier error, salen con 0 sin decir nada.
/// </summary>
static class Hooks
{
    public static int Run(string sub)
    {
        JsonObject j;
        try
        {
            using var stdin = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
            j = JsonNode.Parse(stdin.ReadToEnd()) as JsonObject ?? new JsonObject();
        }
        catch { j = new JsonObject(); }

        try
        {
            return sub switch
            {
                "claude-prompt" => Prompt(j),
                "claude-stop" => Stop(j),
                "claude-notification" => Notification(j),
                "guard" => Guard(j),
                _ => 0
            };
        }
        catch (Exception e)
        {
            FaroPaths.WriteLog($"hook {sub}: {e.Message}");
            return 0;
        }
    }

    static string? Str(JsonObject j, string key) =>
        j.TryGetPropertyValue(key, out var n) && n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    static string StartFile(JsonObject j)
    {
        var id = Regex.Replace(Str(j, "session_id") ?? "default", "[^A-Za-z0-9_-]", "");
        return Path.Combine(FaroPaths.State, $"claude-{id}.start");
    }

    static DateTime? TurnStart(JsonObject j)
    {
        try { return new DateTime(long.Parse(File.ReadAllText(StartFile(j))), DateTimeKind.Utc); }
        catch { return null; }
    }

    static int Prompt(JsonObject j)
    {
        File.WriteAllText(StartFile(j), DateTime.UtcNow.Ticks.ToString());
        return 0;
    }

    /// <summary>Al acabar un turno largo sin que el agente haya avisado, aviso verde con su último mensaje.</summary>
    static int Stop(JsonObject j)
    {
        if (j["stop_hook_active"] is JsonValue sa && sa.TryGetValue<bool>(out var active) && active) return 0;
        var start = TurnStart(j);
        if (start is null) return 0;
        var elapsed = DateTime.UtcNow - start.Value;
        var min = int.TryParse(Environment.GetEnvironmentVariable("FARO_STOP_MIN_SECONDS"), out var m) ? m : 90;
        if (elapsed.TotalSeconds < min) return 0;

        var cwd = Str(j, "cwd");
        var (hwnd, source) = Program.Origin(null, cwd);
        if (Program.LastNotified(hwnd) is { } last && last > start.Value) return 0;

        var body = Str(j, "last_assistant_message") ?? LastAssistantText(Str(j, "transcript_path"));
        Program.SendNotice("green", $"Tarea terminada · {Fmt(elapsed)}", Clean(body, 450), source, hwnd);
        return 0;
    }

    static int Notification(JsonObject j)
    {
        // Lo normal es que el agente decida cuándo y cómo avisar. Este hook solo cubre los casos en que
        // el agente está bloqueado por el propio harness y no puede avisar él mismo.
        var type = Str(j, "notification_type") ?? "";
        var title = type switch
        {
            "permission_prompt" => "Necesita tu permiso",
            "elicitation_dialog" => "Necesita que respondas",
            _ => null
        };
        if (title is null) return 0;
        var msg = Str(j, "message") ?? "El agente está esperando.";
        var (hwnd, source) = Program.Origin(null, Str(j, "cwd"));
        Program.SendNotice("yellow", title, Clean(msg, 300), source, hwnd);
        return 0;
    }

    static readonly Regex[] Forbidden =
    [
        new(@"faro[\\/]+secrets", RegexOptions.IgnoreCase),
        new(@"ProtectedData|Unprotect\s*\(|DataProtectionScope", RegexOptions.IgnoreCase),
        new(@"faro(\.exe)?[""']?\s+secret\s+(get|show|read)\b", RegexOptions.IgnoreCase),
    ];

    /// <summary>PreToolUse: bloquea cualquier intento de leer los secretos guardados.</summary>
    static int Guard(JsonObject j)
    {
        var input = j["tool_input"]?.ToJsonString() ?? ""; // las barras salen escapadas: [\\/]+ las cubre
        if (!Forbidden.Any(r => r.IsMatch(input))) return 0;
        var deny = new JsonObject
        {
            ["hookSpecificOutput"] = new JsonObject
            {
                ["hookEventName"] = "PreToolUse",
                ["permissionDecision"] = "deny",
                ["permissionDecisionReason"] =
                    "faro: los secretos no se leen. Úsalos con `faro secret exec NOMBRE --env VAR -- comando` (o --stdin / --arg)."
            }
        };
        Console.WriteLine(deny.ToJsonString());
        return 0;
    }

    static string? LastAssistantText(string? transcript)
    {
        if (string.IsNullOrEmpty(transcript) || !File.Exists(transcript)) return null;
        var lines = ReadTail(transcript, 256 * 1024);
        for (var i = lines.Count - 1; i >= 0; i--)
        {
            try
            {
                var n = JsonNode.Parse(lines[i]);
                if (n?["type"]?.GetValue<string>() != "assistant") continue;
                if (n["message"]?["content"] is not JsonArray content) continue;
                var text = string.Join("\n", content
                    .Where(c => c?["type"]?.GetValue<string>() == "text")
                    .Select(c => c?["text"]?.GetValue<string>() ?? ""));
                if (!string.IsNullOrWhiteSpace(text)) return text;
            }
            catch { }
        }
        return null;
    }

    static List<string> ReadTail(string path, int maxBytes)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        if (fs.Length > maxBytes) fs.Seek(-maxBytes, SeekOrigin.End);
        using var r = new StreamReader(fs, Encoding.UTF8);
        var all = r.ReadToEnd().Split('\n').ToList();
        if (fs.Length > maxBytes && all.Count > 0) all.RemoveAt(0); // primera línea probablemente cortada
        return all.Where(l => l.Length > 0).ToList();
    }

    static string? Clean(string? s, int max)
    {
        if (string.IsNullOrWhiteSpace(s)) return null;
        s = Regex.Replace(s, @"```.*?```", "[código]", RegexOptions.Singleline);
        s = Regex.Replace(s, @"[*_`#>]+", "");
        s = Regex.Replace(s, @"\n{3,}", "\n\n").Trim();
        return s.Length <= max ? s : s[..max].TrimEnd() + "…";
    }

    static string Fmt(TimeSpan t) => t.TotalHours >= 1 ? $"{(int)t.TotalHours} h {t.Minutes} min"
        : t.TotalMinutes >= 1 ? $"{(int)t.TotalMinutes} min {t.Seconds} s" : $"{t.Seconds} s";
}
