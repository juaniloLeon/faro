using System;
using SD = System.Drawing;
using WF = System.Windows.Forms;

namespace Faro.Daemon;

/// <summary>Icono de bandeja: su color refleja el aviso más grave abierto.</summary>
sealed class Tray : IDisposable
{
    readonly WF.NotifyIcon icon;
    readonly NoticeManager mgr;
    SD.Icon? current;

    public Tray(NoticeManager manager, Action quit)
    {
        mgr = manager;
        var menu = new WF.ContextMenuStrip();
        menu.Items.Add("Historial   (Ctrl+Alt+F)", null, (_, _) => mgr.ShowHistory());
        menu.Items.Add("Cerrar todos los avisos", null, (_, _) => mgr.CloseLevelAndBelow(Level.Red));
        var test = new WF.ToolStripMenuItem("Aviso de prueba");
        test.DropDownItems.Add("Verde", null, (_, _) => mgr.AddNotice(Level.Green, "Prueba verde", "Todo ha ido bien. Me cierro solo en 30 s.", "Faro", 0));
        test.DropDownItems.Add("Amarillo", null, (_, _) => mgr.AddNotice(Level.Yellow, "Prueba amarilla", "Necesito que mires algo.", "Faro", 0));
        test.DropDownItems.Add("Rojo", null, (_, _) => mgr.AddNotice(Level.Red, "Prueba roja", "Algo ha fallado de verdad.", "Faro", 0));
        menu.Items.Add(test);
        menu.Items.Add(new WF.ToolStripSeparator());
        menu.Items.Add("Salir de Faro", null, (_, _) => quit());

        icon = new WF.NotifyIcon { ContextMenuStrip = menu, Visible = true };
        icon.MouseClick += (_, e) => { if (e.Button == WF.MouseButtons.Left) mgr.ShowHistory(); };
        mgr.Changed += Update;
        Update();
    }

    void Update()
    {
        var level = mgr.Highest;
        var old = current;
        current = Draw(level);
        icon.Icon = current;
        old?.Dispose();
        icon.Text = mgr.Count == 0 ? "Faro · sin avisos" : $"Faro · {mgr.Count} aviso(s) abiertos";
    }

    static SD.Icon Draw(Level? level)
    {
        var c = level switch
        {
            Level.Red => SD.Color.FromArgb(0xF8, 0x51, 0x49),
            Level.Yellow => SD.Color.FromArgb(0xE3, 0xA4, 0x1C),
            Level.Green => SD.Color.FromArgb(0x3F, 0xB9, 0x50),
            _ => SD.Color.FromArgb(0xE3, 0xA4, 0x1C) // en reposo: como el icono de la app, sin haces
        };
        // Mismo dibujo que faro.ico (tools/make-icon.ps1); la luz toma el color del aviso más grave.
        static SD.PointF P(float x, float y) => new(x, y);
        using var bmp = new SD.Bitmap(32, 32);
        using (var g = SD.Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SD.Drawing2D.SmoothingMode.AntiAlias;
            using (var bg = new SD.Drawing2D.GraphicsPath())
            {
                const int r = 7;
                bg.AddArc(0, 0, r * 2, r * 2, 180, 90);
                bg.AddArc(31 - r * 2, 0, r * 2, r * 2, 270, 90);
                bg.AddArc(31 - r * 2, 31 - r * 2, r * 2, r * 2, 0, 90);
                bg.AddArc(0, 31 - r * 2, r * 2, r * 2, 90, 90);
                bg.CloseFigure();
                using var bgBrush = new SD.SolidBrush(SD.Color.FromArgb(0x1B, 0x1D, 0x21));
                g.FillPath(bgBrush, bg);
            }
            if (level is not null)
            {
                using var beam = new SD.SolidBrush(SD.Color.FromArgb(130, c));
                g.FillPolygon(beam, new[] { P(16, 10), P(2, 4.5f), P(2, 15.5f) });
                g.FillPolygon(beam, new[] { P(16, 10), P(30, 4.5f), P(30, 15.5f) });
            }
            using var white = new SD.SolidBrush(SD.Color.FromArgb(0xEE, 0xEF, 0xF2));
            using var red = new SD.SolidBrush(SD.Color.FromArgb(0xF8, 0x51, 0x49));
            g.FillPolygon(white, new[] { P(11.5f, 28), P(20.5f, 28), P(18.8f, 14), P(13.2f, 14) });
            g.FillPolygon(red, new[] { P(12.4f, 21), P(19.6f, 21), P(19.25f, 18), P(12.75f, 18) });
            g.FillPolygon(red, new[] { P(11.5f, 28), P(20.5f, 28), P(20.15f, 25), P(11.85f, 25) });
            g.FillRectangle(white, 12.5f, 12.5f, 7, 1.6f);
            using var lamp = new SD.SolidBrush(c);
            g.FillEllipse(lamp, 13, 7, 6, 6);
        }
        var h = bmp.GetHicon();
        var ico = (SD.Icon)SD.Icon.FromHandle(h).Clone();
        Native.DestroyIcon(h);
        return ico;
    }

    public void Dispose()
    {
        icon.Visible = false;
        icon.Dispose();
        current?.Dispose();
    }
}
