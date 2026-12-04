#requires -Version 7
# Genera src/Faro.Daemon/faro.ico (16..256 px, PNG dentro de ICO) dibujando el faro en vectorial.
param([string]$Out = (Join-Path $PSScriptRoot '..\src\Faro.Daemon\faro.ico'))
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'

function Draw-Faro([int]$n) {
    $bmp = [System.Drawing.Bitmap]::new($n, $n)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.ScaleTransform($n / 32.0, $n / 32.0)
    $P = { param($x, $y) [System.Drawing.PointF]::new($x, $y) }

    # fondo: cuadrado redondeado oscuro
    $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
    $r = 7
    $path.AddArc(0, 0, $r * 2, $r * 2, 180, 90); $path.AddArc(32 - $r * 2, 0, $r * 2, $r * 2, 270, 90)
    $path.AddArc(32 - $r * 2, 32 - $r * 2, $r * 2, $r * 2, 0, 90); $path.AddArc(0, 32 - $r * 2, $r * 2, $r * 2, 90, 90)
    $path.CloseFigure()
    $g.FillPath([System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 0x1B, 0x1D, 0x21)), $path)

    $amber = [System.Drawing.Color]::FromArgb(255, 0xE3, 0xA4, 0x1C)
    # haces de luz
    $beam = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(110, $amber))
    $g.FillPolygon($beam, [System.Drawing.PointF[]]@((& $P 16 10), (& $P 2 4.5), (& $P 2 15.5)))
    $g.FillPolygon($beam, [System.Drawing.PointF[]]@((& $P 16 10), (& $P 30 4.5), (& $P 30 15.5)))
    # torre
    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 0xEE, 0xEF, 0xF2))
    $g.FillPolygon($white, [System.Drawing.PointF[]]@((& $P 11.5 28), (& $P 20.5 28), (& $P 18.8 14), (& $P 13.2 14)))
    # franjas rojas
    $red = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(255, 0xF8, 0x51, 0x49))
    $g.FillPolygon($red, [System.Drawing.PointF[]]@((& $P 12.4 21), (& $P 19.6 21), (& $P 19.25 18), (& $P 12.75 18)))
    $g.FillPolygon($red, [System.Drawing.PointF[]]@((& $P 11.5 28), (& $P 20.5 28), (& $P 20.15 25), (& $P 11.85 25)))
    # linterna y tejado
    $g.FillRectangle($white, 12.5, 12.5, 7, 1.6)
    $g.FillEllipse([System.Drawing.SolidBrush]::new($amber), 13, 7, 6, 6)
    $g.Dispose()
    return $bmp
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$pngs = foreach ($s in $sizes) {
    $ms = [System.IO.MemoryStream]::new()
    (Draw-Faro $s).Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    , $ms.ToArray()
}

$fs = [System.IO.File]::Create((Resolve-Path -LiteralPath (Split-Path $Out)).Path + '\' + (Split-Path $Out -Leaf))
$w = [System.IO.BinaryWriter]::new($fs)
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]
    $w.Write([byte]($s -ge 256 ? 0 : $s)); $w.Write([byte]($s -ge 256 ? 0 : $s))
    $w.Write([byte]0); $w.Write([byte]0); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$pngs[$i].Length); $w.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $w.Write($p) }
$w.Close()
(Draw-Faro 256).Save((Join-Path $PSScriptRoot 'faro-preview.png'))
Write-Host "icono -> $Out"
