using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Faro.Core;

public sealed class SecretMeta
{
    public string Name { get; set; } = "";
    public DateTime Created { get; set; }
    public DateTime Expires { get; set; }
    public string? Reason { get; set; }
}

/// <summary>
/// Secretos cifrados con DPAPI (solo el usuario actual de Windows puede descifrarlos),
/// con caducidad. Nunca se escriben en claro.
/// </summary>
public static class SecretStore
{
    static readonly byte[] Entropy = Encoding.UTF8.GetBytes("faro.secret.v1");
    static readonly Regex NameRx = new("^[A-Za-z0-9_.-]{1,64}$", RegexOptions.Compiled);

    public static void Validate(string? name)
    {
        if (name is null || !NameRx.IsMatch(name))
            throw new ArgumentException("nombre de secreto inválido (usa letras, números, _ . -; máx. 64)");
    }

    static string BinPath(string n) => Path.Combine(FaroPaths.Secrets, n + ".bin");
    static string MetaPath(string n) => Path.Combine(FaroPaths.Secrets, n + ".json");

    public static SecretMeta Save(string name, string value, int ttlMinutes, string? reason)
    {
        Validate(name);
        var data = ProtectedData.Protect(Encoding.UTF8.GetBytes(value), Entropy, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(BinPath(name), data);
        var meta = new SecretMeta
        {
            Name = name,
            Created = DateTime.Now,
            Expires = DateTime.Now.AddMinutes(ttlMinutes > 0 ? ttlMinutes : 60),
            Reason = reason
        };
        File.WriteAllText(MetaPath(name), JsonSerializer.Serialize(meta, FaroJson.Opts));
        return meta;
    }

    public static SecretMeta? GetMeta(string name)
    {
        Validate(name);
        if (!File.Exists(MetaPath(name)) || !File.Exists(BinPath(name))) return null;
        try { return JsonSerializer.Deserialize<SecretMeta>(File.ReadAllText(MetaPath(name)), FaroJson.Opts); }
        catch { return null; }
    }

    public static string? Load(string name)
    {
        var meta = GetMeta(name);
        if (meta is null) return null;
        if (meta.Expires < DateTime.Now) { Delete(name); return null; }
        var plain = ProtectedData.Unprotect(File.ReadAllBytes(BinPath(name)), Entropy, DataProtectionScope.CurrentUser);
        return Encoding.UTF8.GetString(plain);
    }

    public static bool Delete(string name)
    {
        Validate(name);
        var any = false;
        foreach (var p in new[] { BinPath(name), MetaPath(name) })
        {
            if (!File.Exists(p)) continue;
            Wipe(p);
            File.Delete(p);
            any = true;
        }
        return any;
    }

    static void Wipe(string path)
    {
        try
        {
            var len = new FileInfo(path).Length;
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Write);
            fs.Write(new byte[len]);
            fs.Flush(true);
        }
        catch { }
    }

    public static List<SecretMeta> List()
    {
        var list = new List<SecretMeta>();
        foreach (var f in Directory.GetFiles(FaroPaths.Secrets, "*.json"))
        {
            try
            {
                var m = JsonSerializer.Deserialize<SecretMeta>(File.ReadAllText(f), FaroJson.Opts);
                if (m is not null) list.Add(m);
            }
            catch { }
        }
        return list.OrderBy(m => m.Name).ToList();
    }

    /// <summary>Borra los caducados y los restos huérfanos. Devuelve los nombres borrados.</summary>
    public static List<string> SweepExpired()
    {
        var gone = new List<string>();
        foreach (var m in List())
            if (m.Expires < DateTime.Now && Delete(m.Name)) gone.Add(m.Name);
        foreach (var bin in Directory.GetFiles(FaroPaths.Secrets, "*.bin"))
        {
            var meta = Path.ChangeExtension(bin, ".json");
            if (!File.Exists(meta)) { Wipe(bin); File.Delete(bin); }
        }
        return gone;
    }
}
