using System;
using System.Collections.Generic;
using System.Linq;
using System.Media;
using System.Threading.Tasks;
using System.Windows.Threading;
using Faro.Core;

namespace Faro.Daemon;

public sealed class NoticeManager
{
    public static readonly double GreenSeconds =
        double.TryParse(Environment.GetEnvironmentVariable("FARO_GREEN_SECONDS"), out var s) && s > 0 ? s : 30;

    readonly StackWindow window = new();
    readonly List<CardControl> cards = new();
    HistoryWindow? history;
    int missed; // verdes cerrados solos desde la última vez que se abrió el historial

    public event Action? Changed;
    public event Action? StopRequested;

    public NoticeManager()
    {
        window.HistoryHotkey += ShowHistory;
        window.PillClicked += ShowHistory;

        var tick = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        tick.Tick += (_, _) =>
        {
            foreach (var c in cards.Where(c => c.Data.Kind == CardKind.Notice && c.Data.Level == Level.Green).ToList())
                if (c.Tick(0.1))
                {
                    Close(c);
                    window.SetMissed(++missed);
                }
        };
        tick.Start();

        var sweep = new DispatcherTimer { Interval = TimeSpan.FromSeconds(30) };
        sweep.Tick += (_, _) => Sweep();
        sweep.Start();
        Sweep();
    }

    public Level? Highest => cards.Count == 0 ? null
        : cards.Any(c => c.Data.Kind != CardKind.Notice) ? Level.Yellow
        : cards.Max(c => c.Data.Level);

    public int Count => cards.Count;

    public Task<FaroResponse> Handle(FaroRequest r)
    {
        switch (r.Type)
        {
            case "ping":
                return Done(FaroResponse.Success("pong"));
            case "notify":
                var id = AddNotice(CardData.ParseLevel(r.Level), r.Title ?? "(sin título)", r.Body, r.Source, r.Hwnd);
                return Done(FaroResponse.Success(id: id));
            case "secret-request":
                return RequestSecret(r);
            case "secret-used":
                SecretUsed(r);
                return Done(FaroResponse.Success());
            case "secret-deleted":
                CloseSecretCards(r.Name);
                return Done(FaroResponse.Success());
            case "history":
                ShowHistory();
                return Done(FaroResponse.Success());
            case "close-all":
                CloseLevelAndBelow(Level.Red);
                return Done(FaroResponse.Success());
            case "stop":
                window.Dispatcher.BeginInvoke(() => StopRequested?.Invoke(), DispatcherPriority.Background);
                return Done(FaroResponse.Success());
            default:
                return Done(FaroResponse.Fail("tipo desconocido: " + r.Type));
        }
    }

    static Task<FaroResponse> Done(FaroResponse r) => Task.FromResult(r);

    // ---------- avisos ----------

    public string AddNotice(Level level, string title, string? body, string? source, long hwnd)
    {
        var d = new CardData { Level = level, Title = title, Body = body, Source = source, Hwnd = hwnd };
        HistoryStore.Append(d);
        Add(new CardControl(d, this));
        if (level == Level.Red) SystemSounds.Exclamation.Play();
        return d.Id;
    }

    void Add(CardControl c)
    {
        cards.Add(c);
        window.Insert(c);
        Refresh();
    }

    public void Close(CardControl c)
    {
        if (!cards.Remove(c)) return;
        c.IsHitTestVisible = false;
        c.AnimateOut(() => window.Remove(c));
        Refresh();
    }

    public void CloseLevelAndBelow(Level level)
    {
        foreach (var c in cards.Where(c => c.Data.Kind == CardKind.Notice && c.Data.Level <= level).ToList())
            Close(c);
    }

    public void GoTo(CardControl c)
    {
        if (WindowActivator.Activate(c.Data.Hwnd)) Close(c);
        else
        {
            c.Data.Body = (c.Data.Body is null ? "" : c.Data.Body + "\n\n") + "(la ventana ya no existe)";
            c.BodyText.Text = c.Data.Body;
            c.BodyScroll.Visibility = System.Windows.Visibility.Visible;
        }
    }

    void Refresh()
    {
        window.SetActivatable(cards.Any(c => c.Data.Kind == CardKind.SecretRequest));
        Changed?.Invoke();
    }

    // ---------- secretos ----------

    Task<FaroResponse> RequestSecret(FaroRequest r)
    {
        SecretStore.Validate(r.Name);
        var name = r.Name!;
        var ttl = r.TtlMinutes > 0 ? r.TtlMinutes : 60;
        var tcs = new TaskCompletionSource<FaroResponse>();

        var reason = string.IsNullOrWhiteSpace(r.Reason) ? "" : r.Reason.Trim() + "\n";
        var d = new CardData
        {
            Kind = CardKind.SecretRequest,
            Level = Level.Yellow,
            Title = $"Introduce {name}",
            Body = $"{reason}Se guarda cifrado solo para tu usuario y se borra como tarde en {ttl} min. No pasa por el chat.",
            Source = r.Source,
            Hwnd = r.Hwnd,
            SecretName = name
        };
        HistoryStore.Append(d);

        var card = new CardControl(d, this);
        var timeout = new DispatcherTimer { Interval = TimeSpan.FromSeconds(r.TimeoutSeconds > 0 ? r.TimeoutSeconds : 540) };

        void Finish(FaroResponse resp)
        {
            timeout.Stop();
            if (tcs.TrySetResult(resp)) Close(card);
        }

        card.OnSecretSubmit = value =>
        {
            try
            {
                var meta = SecretStore.Save(name, value, ttl, r.Reason);
                Finish(FaroResponse.Success(meta.Expires.ToString("HH:mm")));
            }
            catch (Exception e)
            {
                FaroPaths.WriteLog("secret save: " + e.Message);
                Finish(FaroResponse.Fail("no se pudo guardar: " + e.Message));
            }
        };
        card.OnSecretCancel = () => Finish(FaroResponse.Fail("el usuario lo canceló"));
        timeout.Tick += (_, _) => Finish(FaroResponse.Fail("tiempo agotado sin respuesta del usuario"));
        timeout.Start();

        Add(card);
        SystemSounds.Asterisk.Play();
        return tcs.Task;
    }

    void SecretUsed(FaroRequest r)
    {
        if (string.IsNullOrEmpty(r.Name)) return;
        var meta = SecretStore.GetMeta(r.Name);
        if (meta is null) return;
        CloseSecretCards(r.Name, CardKind.SecretConfirm);

        var how = r.ExitCode == 0 ? "El comando terminó bien." : $"El comando terminó con código {r.ExitCode}.";
        var d = new CardData
        {
            Kind = CardKind.SecretConfirm,
            Level = Level.Yellow,
            Title = $"Se ha usado {r.Name}",
            Body = $"{how}\n¿Lo borro ya del disco? Si no, se borra solo a las {meta.Expires:HH:mm}.",
            Source = r.Source,
            Hwnd = r.Hwnd,
            SecretName = r.Name
        };
        var card = new CardControl(d, this);
        card.OnPrimary = () => { SecretStore.Delete(r.Name); Close(card); };
        card.OnSecondary = () => Close(card);
        Add(card);
    }

    void CloseSecretCards(string? name, CardKind? kind = null)
    {
        foreach (var c in cards.Where(c => c.Data.SecretName == name && c.Data.Kind != CardKind.SecretRequest
                                           && (kind is null || c.Data.Kind == kind)).ToList())
            Close(c);
    }

    void Sweep()
    {
        try
        {
            foreach (var gone in SecretStore.SweepExpired())
            {
                FaroPaths.WriteLog($"secreto {gone} caducado y borrado");
                CloseSecretCards(gone);
            }
        }
        catch (Exception e) { FaroPaths.WriteLog("sweep: " + e.Message); }
    }

    // ---------- historial ----------

    public void ShowHistory()
    {
        missed = 0;
        window.SetMissed(0);
        if (history is { IsLoaded: true })
        {
            history.Reload();
            history.Activate();
            return;
        }
        history = new HistoryWindow();
        history.Closed += (_, _) => history = null;
        history.Show();
        history.Activate();
    }
}
