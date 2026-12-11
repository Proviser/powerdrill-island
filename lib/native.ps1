Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

if (-not ('IslandNative' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class IslandNative {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, uint mod, uint vk);
  [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
}
"@
}

$script:brushCache = @{}
function Get-Brush([string]$hex) {
    if (-not $script:brushCache.ContainsKey($hex)) {
        $b = [Windows.Media.BrushConverter]::new().ConvertFromString($hex)
        $b.Freeze()
        $script:brushCache[$hex] = $b
    }
    return $script:brushCache[$hex]
}

$script:C = @{
    bg = '#FF0B0B0D'; text = '#FFF2F2F5'; muted = '#FF8E8E99'; dim = '#FF5A5A66'
    green = '#FF34D399'; amber = '#FFFBBF24'; red = '#FFF87171'; blue = '#FF60A5FA'
    track = '#26FFFFFF'; line = '#1AFFFFFF'
}

function Get-PctColor([double]$remainingFrac, [double]$low) {
    if ($remainingFrac * 100 -lt $low) { return $script:C.red }
    if ($remainingFrac -lt 0.4) { return $script:C.amber }
    return $script:C.green
}
function Get-CtxColor([double]$frac) {
    if ($frac -ge 0.8) { return $script:C.red }
    if ($frac -ge 0.5) { return $script:C.amber }
    return $script:C.green
}

function Format-Dur([double]$ms) {
    $s = [int][math]::Max(0.0, [math]::Floor($ms / 1000))
    $h = [int][math]::Floor($s / 3600)
    $m = [int][math]::Floor(($s % 3600) / 60)
    $sec = $s % 60
    if ($h -gt 0) { return ('{0}:{1:00}:{2:00}' -f $h, $m, $sec) }
    return ('{0}:{1:00}' -f $m, $sec)
}
function Format-HM([double]$ms) {
    $mins = [int][math]::Max(0.0, [math]::Floor($ms / 60000))
    $h = [int][math]::Floor($mins / 60)
    $m = $mins % 60
    if ($h -gt 0) { return ('{0}ч {1}м' -f $h, $m) }
    return ('{0}м' -f $m)
}
function Format-Num([double]$n) {
    if ($n -ge 1000000) { return ('{0:0.0}M' -f ($n / 1000000)) }
    if ($n -ge 1000) { return ('{0:0}k' -f ($n / 1000)) }
    return [string][int]$n
}
function Get-NowMs { return [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }

function New-Text([string]$text, [double]$size = 12, [string]$color = $script:C.text, [string]$weight = 'Normal') {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $text
    $t.FontSize = $size
    $t.Foreground = Get-Brush $color
    $t.FontWeight = [Windows.FontWeights]::$weight
    $t.TextTrimming = 'CharacterEllipsis'
    return $t
}

function New-Pair($left, $right) {
    $g = New-Object Windows.Controls.Grid
    $c1 = New-Object Windows.Controls.ColumnDefinition
    $c2 = New-Object Windows.Controls.ColumnDefinition
    $c2.Width = [Windows.GridLength]::Auto
    [void]$g.ColumnDefinitions.Add($c1)
    [void]$g.ColumnDefinitions.Add($c2)
    if ($left) { [Windows.Controls.Grid]::SetColumn($left, 0); [void]$g.Children.Add($left) }
    if ($right) {
        [Windows.Controls.Grid]::SetColumn($right, 1)
        $right.HorizontalAlignment = 'Right'
        [void]$g.Children.Add($right)
    }
    return $g
}

function New-Bar([double]$frac, [string]$color, [double]$marker = -1, [double]$width = 368) {
    $frac = [math]::Min(1.0, [math]::Max(0.0, $frac))
    $g = New-Object Windows.Controls.Grid
    $g.Height = 6
    $g.Width = $width
    $track = New-Object Windows.Controls.Border
    $track.Background = Get-Brush $script:C.track
    $track.CornerRadius = New-Object Windows.CornerRadius(3)
    [void]$g.Children.Add($track)
    $fg = New-Object Windows.Controls.Grid
    $a = New-Object Windows.Controls.ColumnDefinition
    $a.Width = New-Object Windows.GridLength($frac, 'Star')
    $b = New-Object Windows.Controls.ColumnDefinition
    $restFrac = 1 - $frac
    $b.Width = New-Object Windows.GridLength($restFrac, 'Star')
    [void]$fg.ColumnDefinitions.Add($a)
    [void]$fg.ColumnDefinitions.Add($b)
    $fill = New-Object Windows.Controls.Border
    $fill.Background = Get-Brush $color
    $fill.CornerRadius = New-Object Windows.CornerRadius(3)
    [Windows.Controls.Grid]::SetColumn($fill, 0)
    [void]$fg.Children.Add($fill)
    [void]$g.Children.Add($fg)
    if ($marker -ge 0) {
        $m = New-Object Windows.Controls.Border
        $m.Width = 2
        $m.Height = 12
        $m.Background = Get-Brush '#CCFFFFFF'
        $m.HorizontalAlignment = 'Left'
        $m.VerticalAlignment = 'Center'
        $m.Margin = New-Object Windows.Thickness(([math]::Min(1.0, $marker) * $width - 1), 0, 0, 0)
        [void]$g.Children.Add($m)
    }
    return $g
}
