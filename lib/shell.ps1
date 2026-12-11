$script:root = Split-Path -Parent $PSScriptRoot
$script:cfgPath = Join-Path $script:root 'config.json'
$script:statusPath = Join-Path $script:root 'status.json'
$script:logPath = Join-Path $script:root 'error.log'
$script:cfgStamp = [datetime]::MinValue
$script:cfg = @{ dailyCredits = 1000; lowCreditsPct = 15; hotkey = 'Ctrl+Alt+I'; hideInFullscreen = $true; hoverDelayMs = 120; collapseDelayMs = 450; topOffset = 0 }
$script:userHidden = $false
$script:fsHidden = $false
$script:collector = $null
$script:seenFinished = Get-NowMs
$script:lowShown = $false
$script:firstStatus = $true
$script:statusStamp = ''
$script:trayKey = ''
$script:hotkeyId = 0x5044
$script:hotkeyReg = ''
$script:hwnd = [IntPtr]::Zero

function Write-Log([string]$msg) {
    try { Add-Content -Path $script:logPath -Value ("{0:s} {1}" -f (Get-Date), $msg) -Encoding UTF8 } catch {}
}

function Read-Config {
    try {
        $fi = Get-Item $script:cfgPath -ErrorAction Stop
        if ($fi.LastWriteTime -eq $script:cfgStamp) { return }
        $script:cfgStamp = $fi.LastWriteTime
        $j = [IO.File]::ReadAllText($script:cfgPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($p in $j.PSObject.Properties) { $script:cfg[$p.Name] = $p.Value }
        Register-Hotkey
    } catch { Write-Log "config: $_" }
}

function Start-Collector {
    if ($script:collector -and -not $script:collector.HasExited) { return }
    $node = (Get-Command node -ErrorAction SilentlyContinue).Source
    if (-not $node) { Write-Log 'node not found'; return }
    $script:collector = Start-Process -FilePath $node -ArgumentList ('"' + (Join-Path $script:root 'collector.mjs') + '"') -WindowStyle Hidden -PassThru
}

function Stop-Collector {
    try { if ($script:collector -and -not $script:collector.HasExited) { $script:collector.Kill() } } catch {}
}

function Read-Status {
    try {
        $fi = Get-Item $script:statusPath -ErrorAction Stop
        $stamp = "$($fi.LastWriteTimeUtc.Ticks)"
        if ($stamp -eq $script:statusStamp) { return $false }
        $text = [IO.File]::ReadAllText($script:statusPath, [Text.Encoding]::UTF8)
        $script:st = $text | ConvertFrom-Json
        $script:statusStamp = $stamp
        return $true
    } catch { return $false }
}

# ---------- autostart ----------
function Get-StartupLink { Join-Path ([Environment]::GetFolderPath('Startup')) 'PowerdrillIsland.lnk' }
function Test-Autostart { Test-Path (Get-StartupLink) }
function Set-Autostart([bool]$on) {
    $lnk = Get-StartupLink
    if ($on) {
        $sh = New-Object -ComObject WScript.Shell
        $l = $sh.CreateShortcut($lnk)
        $l.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
        $l.Arguments = '"' + (Join-Path $script:root 'start-widget.vbs') + '"'
        $l.WorkingDirectory = $script:root
        $l.WindowStyle = 7
        $l.Save()
    } elseif (Test-Path $lnk) { Remove-Item $lnk -Force }
}

# ---------- hotkey ----------
function Register-Hotkey {
    if (-not $script:hwnd -or $script:hwnd -eq [IntPtr]::Zero) { return }
    $spec = [string]$script:cfg.hotkey
    if ($spec -eq $script:hotkeyReg) { return }
    [void][IslandNative]::UnregisterHotKey($script:hwnd, $script:hotkeyId)
    $script:hotkeyReg = $spec
    if (-not $spec) { return }
    $mod = 0; $vk = 0
    foreach ($part in ($spec -split '\+')) {
        switch -Regex ($part.Trim().ToLower()) {
            '^ctrl$' { $mod = $mod -bor 2 }
            '^alt$' { $mod = $mod -bor 1 }
            '^shift$' { $mod = $mod -bor 4 }
            '^win$' { $mod = $mod -bor 8 }
            '^f(\d{1,2})$' { $vk = 0x70 + [int]$Matches[1] - 1 }
            '^[a-z0-9]$' { $vk = [int][char]$part.Trim().ToUpper()[0] }
        }
    }
    if ($vk -ne 0) {
        if (-not [IslandNative]::RegisterHotKey($script:hwnd, $script:hotkeyId, [uint32]($mod -bor 0x4000), [uint32]$vk)) { Write-Log "hotkey $spec not registered" }
    }
}

# ---------- visibility ----------
function Update-Visibility {
    $hide = $script:userHidden -or $script:fsHidden
    $want = if ($hide) { 'Hidden' } else { 'Visible' }
    if ([string]$script:win.Visibility -ne $want) { $script:win.Visibility = $want }
}

function Test-Fullscreen {
    if (-not $script:cfg.hideInFullscreen) { return $false }
    $fg = [IslandNative]::GetForegroundWindow()
    if ($fg -eq [IntPtr]::Zero -or $fg -eq $script:hwnd) { return $false }
    $sb = New-Object Text.StringBuilder 64
    [void][IslandNative]::GetClassName($fg, $sb, 64)
    if ($sb.ToString() -in @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd')) { return $false }
    $rc = New-Object IslandNative+RECT
    if (-not [IslandNative]::GetWindowRect($fg, [ref]$rc)) { return $false }
    $scr = [Windows.Forms.Screen]::FromHandle($fg).Bounds
    return ($rc.Left -le $scr.Left -and $rc.Top -le $scr.Top -and $rc.Right -ge $scr.Right -and $rc.Bottom -ge $scr.Bottom)
}

function Toggle-Hidden {
    $script:userHidden = -not $script:userHidden
    Update-Visibility
    if ($script:menuHide) { $script:menuHide.Text = if ($script:userHidden) { 'Показать остров' } else { 'Свернуть в трей' } }
}

function Set-Pinned([bool]$on) {
    $script:pinned = $on
    if ($script:menuPin) { $script:menuPin.Checked = $on }
    if ($on -and $script:userHidden) { Toggle-Hidden }
}

# ---------- tray ----------
function New-TrayIcon([double]$frac, [bool]$busy, [string]$color) {
    $bmp = New-Object Drawing.Bitmap 32, 32
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([Drawing.Color]::Transparent)
    $bg = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 14, 14, 18))
    $g.FillEllipse($bg, 0, 0, 31, 31)
    $track = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(70, 255, 255, 255)), 5
    $g.DrawEllipse($track, 5, 5, 21, 21)
    $c = [Drawing.ColorTranslator]::FromHtml($color.Replace('#FF', '#'))
    $pen = New-Object Drawing.Pen $c, 5
    $sweep = [float][math]::Max(6.0, 360.0 * $frac)
    $g.DrawArc($pen, 5, 5, 21, 21, -90, $sweep)
    if ($busy) {
        $bb = New-Object Drawing.SolidBrush ([Drawing.ColorTranslator]::FromHtml('#60A5FA'))
        $g.FillEllipse($bb, 12, 12, 8, 8)
    }
    $g.Dispose()
    $h = $bmp.GetHicon()
    $icon = [Drawing.Icon]::FromHandle($h)
    return @{ icon = $icon; handle = $h; bmp = $bmp }
}

function Update-Tray {
    $s = $script:st
    if (-not $script:tray) { return }
    if (-not $s -or -not $s.ok) {
        $script:tray.Text = 'Powerdrill Island: нет данных'
        return
    }
    $frac = [double]$s.daily.pct
    $busy = $s.busy -gt 0
    $col = Get-PctColor $frac $script:cfg.lowCreditsPct
    $key = '{0}|{1}|{2}' -f [int]($frac * 40), $busy, $col
    $txt = ('Кредитов: {0} из {1}' -f [int][math]::Round($s.daily.remaining), [int]$s.daily.limit)
    if ($busy) { $txt += ' · задач: ' + $s.busy }
    $script:tray.Text = $txt.Substring(0, [math]::Min(63, $txt.Length))
    if ($key -eq $script:trayKey) { return }
    $script:trayKey = $key
    $new = New-TrayIcon $frac $busy $col
    $old = $script:trayIconObj
    $script:tray.Icon = $new.icon
    $script:trayIconObj = $new
    if ($old) { [void][IslandNative]::DestroyIcon($old.handle); $old.bmp.Dispose() }
}

function Initialize-Tray {
    $script:tray = New-Object Windows.Forms.NotifyIcon
    $script:tray.Visible = $true
    $menu = New-Object Windows.Forms.ContextMenuStrip
    $script:menuHide = $menu.Items.Add('Свернуть в трей')
    $script:menuPin = $menu.Items.Add('Закрепить раскрытым')
    $script:menuPin.CheckOnClick = $false
    $mAuto = $menu.Items.Add('Запускать с Windows')
    $mAuto.Checked = (Test-Autostart)
    $mCfg = $menu.Items.Add('Открыть config.json')
    [void]$menu.Items.Add('-')
    $mExit = $menu.Items.Add('Выход')
    $script:menuHide.Add_Click({ Toggle-Hidden })
    $script:menuPin.Add_Click({ Set-Pinned (-not $script:pinned) })
    $mAuto.Add_Click({
        $on = -not (Test-Autostart)
        Set-Autostart $on
        $mAuto.Checked = $on
    }.GetNewClosure())
    $mCfg.Add_Click({ Start-Process notepad.exe -ArgumentList ('"' + $script:cfgPath + '"') })
    $mExit.Add_Click({ $script:win.Close() })
    $script:menu = $menu
    $script:tray.ContextMenuStrip = $menu
    $script:tray.Add_MouseClick({
        param($sender, $e)
        if ($e.Button -eq [Windows.Forms.MouseButtons]::Left) { Toggle-Hidden }
    })
    Update-Tray
}

function Show-Peek([string]$text, [string]$color, [int]$ms = 3500) {
    $script:peekText = $text
    $script:peekColor = $color
    $script:peekUntil = (Get-NowMs) + $ms
}
