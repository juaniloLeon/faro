using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using Faro.Core;

namespace Faro.Daemon;

public partial class HistoryWindow : Window
{
    bool showAll; // por defecto: solo los completados (verdes)

    public HistoryWindow()
    {
        InitializeComponent();
        SourceInitialized += (_, _) => Native.DarkTitleBar(new WindowInteropHelper(this).Handle);
        ClearBtn.Click += (_, _) =>
        {
            if (MessageBox.Show(this, "¿Vaciar todo el historial?", "Faro", MessageBoxButton.YesNo) == MessageBoxResult.Yes)
            {
                HistoryStore.Clear();
                Reload();
            }
        };
        FilterBtn.Click += (_, _) => { showAll = !showAll; Reload(); };
        Reload();
    }

    public void Reload()
    {
        FilterBtn.Content = showAll ? "Solo completados" : "Ver todo";
        HeaderText.Text = showAll ? "Todos los avisos" : "Completados";
        List.Children.Clear();
        var entries = HistoryStore.Load()
            .Where(e => showAll || (e.Kind == nameof(CardKind.Notice) && e.Level == nameof(Level.Green)))
            .ToList();
        Summary.Text = entries.Count == 0 ? "Nada por aquí todavía" : $"{entries.Count} · más recientes arriba";
        DateTime? lastDay = null;
        foreach (var e in entries)
        {
            if (lastDay != e.Time.Date)
            {
                lastDay = e.Time.Date;
                List.Children.Add(new TextBlock
                {
                    Text = e.Time.Date == DateTime.Today ? "Hoy" : e.Time.Date == DateTime.Today.AddDays(-1) ? "Ayer" : e.Time.ToString("dddd d MMM"),
                    Foreground = (Brush)FindResource("Muted"),
                    FontSize = 11.5, FontWeight = FontWeights.SemiBold, Margin = new Thickness(2, 12, 0, 4)
                });
            }
            List.Children.Add(Entry(e));
        }
    }

    UIElement Entry(HistoryEntry e)
    {
        var secret = e.Kind != nameof(CardKind.Notice);
        var level = Enum.TryParse<Level>(e.Level, out var l) ? l : Level.Green;
        var color = secret ? CardControl.Purple : CardControl.ColorOf(level);
        var brush = new SolidColorBrush(color);

        var header = new DockPanel();
        header.Children.Add(new Ellipse { Width = 7, Height = 7, Fill = brush, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center });
        var time = new TextBlock { Text = e.Time.ToString("HH:mm"), Foreground = (Brush)FindResource("Muted"), FontSize = 11 };
        DockPanel.SetDock(time, Dock.Right);
        header.Children.Add(time);
        var label = secret ? "Secreto" : CardControl.LabelOf(level);
        header.Children.Add(new TextBlock
        {
            Text = string.IsNullOrWhiteSpace(e.Source) ? label : $"{label} · {e.Source}",
            Foreground = (Brush)FindResource("Muted"), FontSize = 11, TextTrimming = TextTrimming.CharacterEllipsis
        });

        var body = new StackPanel();
        body.Children.Add(header);
        body.Children.Add(new TextBlock
        {
            Text = e.Title, Foreground = (Brush)FindResource("TextMain"), FontSize = 13.5,
            FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 0)
        });
        if (!string.IsNullOrWhiteSpace(e.Body))
            body.Children.Add(new TextBlock
            {
                Text = e.Body, Foreground = (Brush)FindResource("TextBody"), FontSize = 12.5,
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 0)
            });
        if (WindowActivator.Exists(e.Hwnd))
        {
            var go = new Button
            {
                Content = "Ir a la ventana  ↗", Style = (Style)FindResource("FlatButton"),
                HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0)
            };
            go.Click += (_, _) => WindowActivator.Activate(e.Hwnd);
            body.Children.Add(go);
        }

        return new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(0x1C, 0x1E, 0x23)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x40, color.R, color.G, color.B)),
            BorderThickness = new Thickness(3, 0, 0, 0),
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(12, 9, 12, 10),
            Margin = new Thickness(0, 0, 0, 6),
            Child = body
        };
    }
}
