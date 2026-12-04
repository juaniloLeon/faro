using System;
using System.Windows;
using System.Windows.Interop;
using Microsoft.Win32;

namespace Faro.Daemon;

/// <summary>
/// Ventana transparente, siempre encima, pegada a la esquina inferior derecha.
/// Las tarjetas se apilan sin solaparse; las zonas vacías dejan pasar el ratón.
/// </summary>
public partial class StackWindow : Window
{
    const int HotkeyHistory = 1;
    IntPtr hwnd;
    public event Action? HistoryHotkey;

    public StackWindow()
    {
        InitializeComponent();
        Place();
        SystemEvents.DisplaySettingsChanged += (_, _) => Dispatcher.Invoke(Place);
        SourceInitialized += (_, _) =>
        {
            hwnd = new WindowInteropHelper(this).Handle;
            Native.SetExStyle(hwnd, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE, true);
            HwndSource.FromHwnd(hwnd)?.AddHook(WndProc);
            // Ctrl+Alt+F: historial
            Native.RegisterHotKey(hwnd, HotkeyHistory, Native.MOD_CONTROL | Native.MOD_ALT | Native.MOD_NOREPEAT, 0x46);
        };
        new WindowInteropHelper(this).EnsureHandle();
    }

    void Place()
    {
        var wa = SystemParameters.WorkArea;
        Width = 412;
        Height = wa.Height;
        Left = wa.Right - Width;
        Top = wa.Top;
    }

    IntPtr WndProc(IntPtr h, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Native.WM_HOTKEY && wParam.ToInt32() == HotkeyHistory)
        {
            HistoryHotkey?.Invoke();
            handled = true;
        }
        return IntPtr.Zero;
    }

    /// <summary>Solo se deja activar (recibir teclado) cuando hay que escribir un secreto.</summary>
    public void SetActivatable(bool on) => Native.SetExStyle(hwnd, Native.WS_EX_NOACTIVATE, !on);

    public void Insert(CardControl card)
    {
        var index = Stack.Children.Count;
        for (var i = 0; i < Stack.Children.Count; i++)
        {
            if (Stack.Children[i] is CardControl c && c.Data.Priority < card.Data.Priority) { index = i; break; }
        }
        Stack.Children.Insert(index, card);
        if (!IsVisible) Show();
        if (card.Data.Priority > 0) { Topmost = false; Topmost = true; }
    }

    public void Remove(CardControl card)
    {
        Stack.Children.Remove(card);
        UpdateVisibility();
    }

    public event Action? PillClicked;
    bool pillHooked;

    /// <summary>Muestra/oculta la pastilla "N verdes cerrados".</summary>
    public void SetMissed(int count)
    {
        if (!pillHooked)
        {
            Pill.MouseLeftButtonUp += (_, _) => PillClicked?.Invoke();
            Pill.MouseEnter += (_, _) => PillText.Foreground = System.Windows.Media.Brushes.White;
            Pill.MouseLeave += (_, _) => PillText.Foreground = (System.Windows.Media.Brush)FindResource("Muted");
            pillHooked = true;
        }
        PillText.Text = count == 1 ? "↺ 1 completado · historial" : $"↺ {count} completados · historial";
        Pill.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        UpdateVisibility();
    }

    void UpdateVisibility()
    {
        var any = Stack.Children.Count > 0 || Pill.Visibility == Visibility.Visible;
        if (any && !IsVisible) Show();
        else if (!any && IsVisible) Hide();
    }
}
