using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Faro.Core;

namespace Faro.Daemon;

public enum Level { Green = 0, Yellow = 1, Red = 2 }
public enum CardKind { Notice, SecretRequest, SecretConfirm }

public sealed class CardData
{
    public string Id { get; } = Guid.NewGuid().ToString("N")[..8];
    public CardKind Kind { get; init; } = CardKind.Notice;
    public Level Level { get; init; }
    public string Title { get; init; } = "";
    public string? Body { get; set; }
    public string? Source { get; init; }
    public long Hwnd { get; init; }
    public DateTime Time { get; } = DateTime.Now;
    public string? SecretName { get; init; }

    /// <summary>Orden en la pila: más alto = más arriba.</summary>
    public int Priority => Kind switch
    {
        CardKind.SecretRequest => 5,
        CardKind.SecretConfirm => 4,
        _ => (int)Level
    };

    public static Level ParseLevel(string? s) => (s ?? "").ToLowerInvariant() switch
    {
        "red" => Level.Red,
        "yellow" => Level.Yellow,
        _ => Level.Green
    };
}

public sealed class HistoryEntry
{
    public string Id { get; set; } = "";
    public string Kind { get; set; } = "";
    public string Level { get; set; } = "";
    public string Title { get; set; } = "";
    public string? Body { get; set; }
    public string? Source { get; set; }
    public long Hwnd { get; set; }
    public DateTime Time { get; set; }
}

static class HistoryStore
{
    const int Keep = 2000;

    public static void Append(CardData d)
    {
        try
        {
            var e = new HistoryEntry
            {
                Id = d.Id, Kind = d.Kind.ToString(), Level = d.Level.ToString(), Title = d.Title,
                Body = d.Body, Source = d.Source, Hwnd = d.Hwnd, Time = d.Time
            };
            File.AppendAllText(FaroPaths.History, JsonSerializer.Serialize(e, FaroJson.Opts) + Environment.NewLine);
        }
        catch (Exception ex) { FaroPaths.WriteLog("history: " + ex.Message); }
    }

    public static List<HistoryEntry> Load(int max = 300)
    {
        if (!File.Exists(FaroPaths.History)) return new();
        var lines = File.ReadAllLines(FaroPaths.History);
        if (lines.Length > Keep * 1.5)
        {
            lines = lines[^Keep..];
            File.WriteAllLines(FaroPaths.History, lines);
        }
        var list = new List<HistoryEntry>();
        foreach (var l in lines)
        {
            try { if (JsonSerializer.Deserialize<HistoryEntry>(l, FaroJson.Opts) is { } e) list.Add(e); } catch { }
        }
        // Siempre de más reciente a más antiguo, por fecha real (no por orden de escritura).
        return list.OrderByDescending(e => e.Time).Take(max).ToList();
    }

    public static void Clear()
    {
        try { File.Delete(FaroPaths.History); } catch { }
    }
}
