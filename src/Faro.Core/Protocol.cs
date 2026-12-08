using System.IO.Pipes;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Faro.Core;

public static class FaroPaths
{
    public static string Root => Ensure(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "faro"));
    public static string Secrets => Ensure(Path.Combine(Root, "secrets"));
    public static string State => Ensure(Path.Combine(Root, "state"));
    public static string History => Path.Combine(Root, "history.jsonl");
    public static string Log => Path.Combine(Root, "faro.log");
    public static string PipeName => "faro-" + Environment.UserName.Replace(' ', '_');

    static string Ensure(string p) { Directory.CreateDirectory(p); return p; }

    public static void WriteLog(string msg)
    {
        try { File.AppendAllText(Log, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {msg}{Environment.NewLine}"); } catch { }
    }
}

public sealed class FaroRequest
{
    public string Type { get; set; } = "";
    public string? Level { get; set; }
    public string? Title { get; set; }
    public string? Body { get; set; }
    public string? Source { get; set; }
    public long Hwnd { get; set; }
    public string? Name { get; set; }
    public string? Reason { get; set; }
    public int TtlMinutes { get; set; }
    public int TimeoutSeconds { get; set; }
    public int ExitCode { get; set; }
}

public sealed class FaroResponse
{
    public bool Ok { get; set; }
    public string? Id { get; set; }
    public string? Error { get; set; }
    public string? Message { get; set; }

    public static FaroResponse Success(string? message = null, string? id = null) => new() { Ok = true, Message = message, Id = id };
    public static FaroResponse Fail(string error) => new() { Ok = false, Error = error };
}

public static class FaroJson
{
    public static readonly JsonSerializerOptions Opts = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };
}

public static class PipeClient
{
    static readonly UTF8Encoding Utf8 = new(false);

    public static FaroResponse Send(FaroRequest req, int connectTimeoutMs = 1500, int responseTimeoutMs = 10000)
    {
        // Sin PipeOptions.CurrentUserOnly: compara con el propietario por defecto del token, que en un proceso
        // elevado es BUILTIN\Administrators. Comprobamos nosotros que el pipe pertenece a nuestro SID de usuario.
        using var pipe = new NamedPipeClientStream(".", FaroPaths.PipeName, PipeDirection.InOut, PipeOptions.None);
        pipe.Connect(connectTimeoutMs);
        var owner = pipe.GetAccessControl().GetOwner(typeof(SecurityIdentifier));
        if (owner is null || !owner.Equals(WindowsIdentity.GetCurrent().User))
            throw new UnauthorizedAccessException($"el pipe {FaroPaths.PipeName} no pertenece al usuario actual");
        using var w = new StreamWriter(pipe, Utf8, 4096, leaveOpen: true) { AutoFlush = true };
        using var r = new StreamReader(pipe, Utf8, false, 4096, leaveOpen: true);
        w.WriteLine(JsonSerializer.Serialize(req, FaroJson.Opts));
        var t = r.ReadLineAsync();
        if (!t.Wait(responseTimeoutMs)) throw new TimeoutException("faro no respondió a tiempo");
        var line = t.Result ?? throw new IOException("faro cerró la conexión");
        return JsonSerializer.Deserialize<FaroResponse>(line, FaroJson.Opts) ?? FaroResponse.Fail("respuesta vacía");
    }

    public static bool IsUp()
    {
        try { return Send(new FaroRequest { Type = "ping" }, 300, 2000).Ok; }
        catch { return false; }
    }
}
