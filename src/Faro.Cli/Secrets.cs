using System.Diagnostics;
using System.Text;
using Faro.Core;

namespace Faro.Cli;

static class Secrets
{
    public const string Placeholder = "{secret}";

    public static int Run(Args a)
    {
        var sub = a.Pos.ElementAtOrDefault(0)?.ToLowerInvariant();
        var name = a.Pos.ElementAtOrDefault(1);
        switch (sub)
        {
            case "request": case "ask": return Request(Need(name), a);
            case "exec": case "run": return Exec(Need(name), a);
            case "list": case "ls": return List();
            case "delete": case "rm":
                var n = Need(name);
                var gone = SecretStore.Delete(n);
                try { if (PipeClient.IsUp()) PipeClient.Send(new FaroRequest { Type = "secret-deleted", Name = n }); } catch { }
                Console.WriteLine(gone ? $"secreto {n} borrado" : $"el secreto {n} no existía");
                return 0;
            case "get": case "show": case "read":
                throw new FaroError("faro no muestra secretos. Úsalo con: faro secret exec NOMBRE --env VAR -- comando", 2);
            default:
                throw new FaroError("uso: faro secret request|exec|list|delete NOMBRE ...", 2);
        }
    }

    static string Need(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) throw new FaroError("falta el NOMBRE del secreto", 2);
        try { SecretStore.Validate(name); } catch (ArgumentException e) { throw new FaroError(e.Message, 2); }
        return name;
    }

    static int Request(string name, Args a)
    {
        var existing = SecretStore.GetMeta(name);
        if (existing is not null && existing.Expires > DateTime.Now && !a.Has("force"))
        {
            Console.WriteLine($"OK: el secreto {name} ya está disponible (caduca {existing.Expires:HH:mm}). " +
                              $"Úsalo con: faro secret exec {name} --env VAR -- <comando>");
            return 0;
        }

        var reason = a.Get("reason") ?? "";
        var ttl = a.Int("ttl", 60);
        var timeout = a.Int("timeout", 540);
        var (hwnd, source) = Program.Origin(a, Environment.CurrentDirectory);
        Console.Error.WriteLine($"faro: esperando a que el usuario introduzca {name} (máx. {timeout} s)...");
        var r = Program.Call(new FaroRequest
        {
            Type = "secret-request", Name = name, Reason = reason, TtlMinutes = ttl,
            TimeoutSeconds = timeout, Source = source, Hwnd = hwnd
        }, (timeout + 15) * 1000);
        Program.MarkNotified(hwnd);

        if (!r.Ok)
        {
            Console.WriteLine($"NO DISPONIBLE: {r.Error}. No insistas sin preguntar al usuario.");
            return 2;
        }
        Console.WriteLine($"OK: el usuario guardó {name} (caduca {r.Message}). " +
                          $"Úsalo con: faro secret exec {name} --env VAR -- <comando>  (o --stdin / --arg)");
        return 0;
    }

    static int List()
    {
        var list = SecretStore.List();
        if (list.Count == 0) { Console.WriteLine("(no hay secretos guardados)"); return 0; }
        foreach (var m in list)
        {
            var state = m.Expires < DateTime.Now ? "CADUCADO" : $"caduca {m.Expires:HH:mm}";
            Console.WriteLine($"{m.Name}\t{state}\t{m.Reason}");
        }
        return 0;
    }

    static int Exec(string name, Args a)
    {
        if (a.Rest.Count == 0) throw new FaroError("falta el comando tras --", 2);
        var env = a.Get("env");
        var useStdin = a.Has("stdin");
        var useArg = a.Has("arg");
        if (env is null && !useStdin && !useArg) throw new FaroError("indica cómo pasarlo: --env VAR, --stdin o --arg", 2);
        if (useArg && !a.Rest.Any(x => x.Contains(Placeholder)))
            throw new FaroError($"con --arg, pon {Placeholder} en el argumento donde va el secreto", 2);

        string value;
        try
        {
            value = SecretStore.Load(name) ?? throw new FaroError(
                $"el secreto {name} no existe o caducó. Pídelo con: faro secret request {name} --reason \"...\"", 4);
        }
        catch (System.Security.Cryptography.CryptographicException)
        {
            throw new FaroError($"no se pudo descifrar {name}; pídelo de nuevo con --force", 4);
        }

        var cmd = a.Rest.Select(x => useArg ? x.Replace(Placeholder, value) : x).ToList();
        var psi = BuildStartInfo(cmd);
        if (env is not null) psi.Environment[env] = value;
        psi.UseShellExecute = false;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.RedirectStandardInput = useStdin;
        var utf8 = new UTF8Encoding(false);
        psi.StandardOutputEncoding = utf8;
        psi.StandardErrorEncoding = utf8;
        if (useStdin) psi.StandardInputEncoding = utf8;

        int exit;
        using (var p = Process.Start(psi) ?? throw new FaroError("no se pudo lanzar el comando"))
        {
            var t1 = Pump(p.StandardOutput, Console.Out, value);
            var t2 = Pump(p.StandardError, Console.Error, value);
            if (useStdin)
            {
                try { p.StandardInput.Write(value); p.StandardInput.Close(); } catch (IOException) { }
            }
            p.WaitForExit();
            Task.WaitAll(t1, t2);
            exit = p.ExitCode;
        }
        value = "";

        if (a.Has("delete-after") && exit == 0)
        {
            SecretStore.Delete(name);
            Console.Error.WriteLine($"faro: secreto {name} usado y borrado del disco.");
        }
        else if (!a.Has("keep"))
        {
            try
            {
                var (hwnd, source) = Program.Origin(a, Environment.CurrentDirectory);
                PipeClient.Send(new FaroRequest { Type = "secret-used", Name = name, ExitCode = exit, Source = source, Hwnd = hwnd });
                Console.Error.WriteLine($"faro: secreto {name} usado; el usuario decidirá si se borra (si no, caduca solo).");
            }
            catch { }
        }
        return exit;
    }

    /// <summary>Copia la salida del hijo tapando cualquier aparición del secreto.</summary>
    static Task Pump(StreamReader from, TextWriter to, string secret) => Task.Run(async () =>
    {
        string? line;
        while ((line = await from.ReadLineAsync()) is not null)
        {
            if (secret.Length >= 4) line = line.Replace(secret, "***", StringComparison.Ordinal);
            await to.WriteLineAsync(line);
        }
        await to.FlushAsync();
    });

    static ProcessStartInfo BuildStartInfo(List<string> cmd)
    {
        var exe = Resolve(cmd[0]) ?? throw new FaroError($"no encuentro el comando: {cmd[0]}", 2);
        var args = cmd.Skip(1).ToList();
        var ext = Path.GetExtension(exe).ToLowerInvariant();
        if (ext is ".cmd" or ".bat")
        {
            var line = string.Join(" ", new[] { exe }.Concat(args).Select(QuoteCmd));
            return new ProcessStartInfo("cmd.exe") { Arguments = $"/d /s /c \"{line}\"" };
        }
        ProcessStartInfo psi;
        if (ext == ".ps1")
        {
            psi = new ProcessStartInfo("pwsh.exe");
            foreach (var x in new[] { "-NoProfile", "-File", exe }) psi.ArgumentList.Add(x);
        }
        else psi = new ProcessStartInfo(exe);
        foreach (var x in args) psi.ArgumentList.Add(x);
        return psi;
    }

    static string QuoteCmd(string s) =>
        s.Length > 0 && s.IndexOfAny([' ', '\t', '"', '&', '|', '<', '>', '^', '(', ')']) < 0 ? s : "\"" + s.Replace("\"", "\"\"") + "\"";

    static string? Resolve(string cmd)
    {
        var exts = (Environment.GetEnvironmentVariable("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD")
            .Split(';', StringSplitOptions.RemoveEmptyEntries).Append(".ps1").ToList();
        IEnumerable<string> Candidates(string basePath)
        {
            if (Path.HasExtension(basePath)) yield return basePath;
            foreach (var e in exts) yield return basePath + e;
        }

        if (cmd.Contains('\\') || cmd.Contains('/') || Path.IsPathRooted(cmd))
            return Candidates(Path.GetFullPath(cmd)).FirstOrDefault(File.Exists);

        var dirs = new[] { Environment.CurrentDirectory }
            .Concat((Environment.GetEnvironmentVariable("PATH") ?? "").Split(';', StringSplitOptions.RemoveEmptyEntries));
        foreach (var d in dirs)
        {
            string full;
            try { full = Path.Combine(d.Trim('"'), cmd); } catch { continue; }
            var hit = Candidates(full).FirstOrDefault(File.Exists);
            if (hit is not null) return hit;
        }
        return null;
    }
}
