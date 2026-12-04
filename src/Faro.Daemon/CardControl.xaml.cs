using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Faro.Daemon;

public partial class CardControl : UserControl
{
    public static readonly Color Green = Color.FromRgb(0x3F, 0xB9, 0x50);
    public static readonly Color Yellow = Color.FromRgb(0xE3, 0xA4, 0x1C);
    public static readonly Color Red = Color.FromRgb(0xF8, 0x51, 0x49);
    public static readonly Color Purple = Color.FromRgb(0xA3, 0x71, 0xF7);

    public static Color ColorOf(Level l) => l switch { Level.Green => Green, Level.Yellow => Yellow, _ => Red };
    public static string LabelOf(Level l) => l switch { Level.Green => "Completado", Level.Yellow => "Atención", _ => "Crítico" };

    public CardData Data { get; }
    readonly NoticeManager mgr;
    double total, remaining;

    public Action<string>? OnSecretSubmit;
    public Action? OnSecretCancel;
    public Action? OnPrimary;
    public Action? OnSecondary;

    public CardControl(CardData data, NoticeManager manager)
    {
        InitializeComponent();
        Data = data;
        mgr = manager;
        Setup();
        Loaded += (_, _) => AnimateIn();
    }

    void Setup()
    {
        var secret = Data.Kind != CardKind.Notice;
        var color = secret ? Purple : ColorOf(Data.Level);
        var brush = new SolidColorBrush(color);
        Stripe.Background = brush;
        Dot.Fill = brush;
        Root.BorderBrush = new SolidColorBrush(Color.FromArgb(0x50, color.R, color.G, color.B));

        var label = secret ? "Secreto" : LabelOf(Data.Level);
        Header.Text = string.IsNullOrWhiteSpace(Data.Source) ? label : $"{label} · {Data.Source}";
        TimeText.Text = Data.Time.ToString("HH:mm");
        TitleText.Text = Data.Title;
        if (string.IsNullOrWhiteSpace(Data.Body)) BodyScroll.Visibility = Visibility.Collapsed;
        else BodyText.Text = Data.Body;

        CloseBtn.Click += (_, _) =>
        {
            if (Data.Kind == CardKind.SecretRequest) OnSecretCancel?.Invoke();
            else if (Data.Kind == CardKind.SecretConfirm) OnSecondary?.Invoke();
            else mgr.Close(this);
        };

        switch (Data.Kind)
        {
            case CardKind.Notice:
                // Clic en la hora: cerrar todos los avisos de este nivel o inferior (discreto).
                TimeText.Cursor = Cursors.Hand;
                TimeText.ToolTip = Data.Level == Level.Green
                    ? "Cerrar todos los verdes"
                    : $"Cerrar todos los avisos «{LabelOf(Data.Level)}» o inferiores";
                TimeText.MouseEnter += (_, _) => TimeText.TextDecorations = TextDecorations.Underline;
                TimeText.MouseLeave += (_, _) => TimeText.TextDecorations = null;
                TimeText.MouseLeftButtonUp += (_, e) => { mgr.CloseLevelAndBelow(Data.Level); e.Handled = true; };

                if (Data.Hwnd != 0)
                {
                    PrimaryBtn.Content = "Ir a la ventana  ↗";
                    PrimaryBtn.Visibility = Visibility.Visible;
                    PrimaryBtn.Click += (_, _) => mgr.GoTo(this);
                }
                else Actions.Visibility = Visibility.Collapsed;

                if (Data.Level == Level.Green)
                {
                    total = remaining = NoticeManager.GreenSeconds;
                    TimerTrack.Visibility = Visibility.Visible;
                    TimerBar.Background = brush;
                }
                break;

            case CardKind.SecretRequest:
                SecretBox.Visibility = Visibility.Visible;
                Primary("Guardar", brush);
                Secondary("Cancelar");
                PrimaryBtn.Click += (_, _) => Submit();
                SecondaryBtn.Click += (_, _) => OnSecretCancel?.Invoke();
                SecretBox.KeyDown += (_, e) =>
                {
                    if (e.Key == Key.Enter) { Submit(); e.Handled = true; }
                    else if (e.Key == Key.Escape) { OnSecretCancel?.Invoke(); e.Handled = true; }
                };
                break;

            case CardKind.SecretConfirm:
                Primary("Borrar ya", brush);
                Secondary("Conservar");
                PrimaryBtn.Click += (_, _) => OnPrimary?.Invoke();
                SecondaryBtn.Click += (_, _) => OnSecondary?.Invoke();
                break;
        }
    }

    void Primary(string text, Brush bg)
    {
        PrimaryBtn.Content = text;
        PrimaryBtn.Background = bg;
        PrimaryBtn.Foreground = Brushes.White;
        PrimaryBtn.FontWeight = FontWeights.SemiBold;
        PrimaryBtn.Visibility = Visibility.Visible;
    }

    void Secondary(string text)
    {
        SecondaryBtn.Content = text;
        SecondaryBtn.Visibility = Visibility.Visible;
    }

    void Submit()
    {
        var v = SecretBox.Password;
        if (string.IsNullOrEmpty(v)) { SecretBox.Focus(); return; }
        SecretBox.Clear();
        OnSecretSubmit?.Invoke(v);
    }

    /// <summary>Avanza la cuenta atrás de los verdes (en pausa con el ratón encima). true = caducado.</summary>
    public bool Tick(double seconds)
    {
        if (total <= 0) return false;
        if (!IsMouseOver) remaining -= seconds;
        TimerScale.ScaleX = Math.Max(0, remaining / total);
        return remaining <= 0;
    }

    void AnimateIn()
    {
        var dur = TimeSpan.FromMilliseconds(220);
        var tt = new TranslateTransform(40, 0);
        RenderTransform = tt;
        tt.BeginAnimation(TranslateTransform.XProperty,
            new DoubleAnimation(40, 0, dur) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } });
        BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, dur));
    }

    public void AnimateOut(Action done)
    {
        var dur = TimeSpan.FromMilliseconds(170);
        var fade = new DoubleAnimation(Opacity, 0, dur);
        fade.Completed += (_, _) => done();
        if (RenderTransform is TranslateTransform tt)
            tt.BeginAnimation(TranslateTransform.XProperty,
                new DoubleAnimation(0, 40, dur) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseIn } });
        BeginAnimation(OpacityProperty, fade);
    }
}
