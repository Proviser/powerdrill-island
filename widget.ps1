$ErrorActionPreference = 'Continue'
$script:mutex = New-Object Threading.Mutex($false, 'Local\PowerdrillIslandWidget')
if (-not $script:mutex.WaitOne(0)) { exit }

. (Join-Path $PSScriptRoot 'lib\native.ps1')
. (Join-Path $PSScriptRoot 'lib\shell.ps1')
. (Join-Path $PSScriptRoot 'lib\ui.ps1')

Read-Config
Start-Collector
Initialize-Tray

$app = New-Object Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
$app.Add_DispatcherUnhandledException({
    param($s, $e)
    Write-Log ("unhandled: " + $e.Exception.ToString())
    $e.Handled = $true
})

function Update-Layout {
    $w = [Windows.SystemParameters]::PrimaryScreenWidth
    $left = ($w - $script:win.Width) / 2
    if ([math]::Abs($script:win.Left - $left) -gt 0.5) { $script:win.Left = $left }
    $top = [double]$script:cfg.topOffset
    if ([math]::Abs($script:win.Top - $top) -gt 0.5) { $script:win.Top = $top }
}

function Get-DesiredMode {
    $now = Get-NowMs
    if ($script:hovered -or $script:pinned) { return 'open' }
    if ($script:peekUntil -gt $now) { return 'peek' }
    if ($script:st -and $script:st.ok -and $script:st.busy -gt 0) { return 'live' }
    return 'rest'
}

function Apply-Mode {
    $m = Get-DesiredMode
    $changed = ($m -ne $script:mode)
    $script:mode = $m
    if ($changed -or $m -eq 'open') {
        if ($m -eq 'open') { Build-Panel }
        Set-Targets
    }
    Update-Pill
}

function Process-Status {
    $s = $script:st
    if (-not $s) { return }
    if ($s.ok -and ((Get-NowMs) - $s.now) -gt 20000) { $s.ok = $false; $s | Add-Member -NotePropertyName error -NotePropertyValue 'данные устарели' -Force }
    if (-not $s.ok) { return }
    $pct = [double]$s.daily.pct
    $low = [double]$script:cfg.lowCreditsPct / 100
    if ($script:firstStatus) {
        $script:firstStatus = $false
        $script:lowShown = ($pct -lt $low)
    }
    foreach ($f in @($s.finished)) {
        if ($f.at -gt $script:seenFinished) {
            $script:seenFinished = $f.at
            Show-Peek ('✓ Готово: ' + $f.title) $script:C.green
        }
    }
    if ($pct -lt $low -and -not $script:lowShown) {
        $script:lowShown = $true
        Show-Peek ('⚠ Осталось ' + [int][math]::Round($s.daily.remaining) + ' кредитов') $script:C.red 5000
    }
    if ($pct -gt ($low + 0.05)) { $script:lowShown = $false }
}

# ---- mouse ----
$script:island.Add_MouseLeftButtonUp({ Set-Pinned (-not $script:pinned); Apply-Mode })
$script:island.Add_MouseRightButtonUp({ $script:menu.Show([Windows.Forms.Cursor]::Position) })

# ---- window init: no-activate, hotkey hook ----
$script:win.Add_SourceInitialized({
    $helper = New-Object Windows.Interop.WindowInteropHelper($script:win)
    $script:hwnd = $helper.Handle
    $ex = [IslandNative]::GetWindowLong($script:hwnd, -20)
    [void][IslandNative]::SetWindowLong($script:hwnd, -20, ($ex -bor 0x08000000 -bor 0x00000080))
    $src = [Windows.Interop.HwndSource]::FromHwnd($script:hwnd)
    $src.AddHook({
        param($hwnd, $msg, $wParam, $lParam, [ref]$handled)
        if ($msg -eq 0x0312 -and $wParam.ToInt32() -eq $script:hotkeyId) {
            if ($script:userHidden) { Toggle-Hidden }
            Set-Pinned (-not $script:pinned)
            Apply-Mode
            $handled.Value = $true
        }
        return [IntPtr]::Zero
    })
    Register-Hotkey
})

# ---- mode / hover timer (80 ms) ----
$modeTimer = New-Object Windows.Threading.DispatcherTimer
$modeTimer.Interval = [TimeSpan]::FromMilliseconds(80)
$modeTimer.Add_Tick({
    try {
        $now = Get-NowMs
        $over = $script:island.IsMouseOver
        if ($over) {
            $script:outSince = 0
            if ($script:overSince -eq 0) { $script:overSince = $now }
            if (-not $script:hovered -and ($now - $script:overSince) -ge $script:cfg.hoverDelayMs) { $script:hovered = $true }
        } else {
            $script:overSince = 0
            if ($script:outSince -eq 0) { $script:outSince = $now }
            if ($script:hovered -and ($now - $script:outSince) -ge $script:cfg.collapseDelayMs) { $script:hovered = $false }
        }
        $want = Get-DesiredMode
        if ($want -ne $script:mode) { Apply-Mode }
    } catch { Write-Log ("modeTimer: $_ " + $_.ScriptStackTrace) }
})

# ---- data timer (1 s) ----
$dataTimer = New-Object Windows.Threading.DispatcherTimer
$dataTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:tick = 0
$dataTimer.Add_Tick({
    try {
        $script:tick++
        if ($script:tick % 3 -eq 0) { Read-Config }
        if ($script:tick % 5 -eq 0) { Start-Collector }
        $null = Read-Status
        Process-Status
        Update-Layout
        $fs = Test-Fullscreen
        if ($fs -ne $script:fsHidden) { $script:fsHidden = $fs; Update-Visibility }
        Apply-Mode
        Update-Tray
    } catch { Write-Log ("dataTimer: $_ " + $_.ScriptStackTrace) }
})

$script:win.Add_Closed({
    $modeTimer.Stop(); $dataTimer.Stop(); $script:springTimer.Stop()
    if ($script:hwnd -ne [IntPtr]::Zero) { [void][IslandNative]::UnregisterHotKey($script:hwnd, $script:hotkeyId) }
    Stop-Collector
    $script:tray.Visible = $false
    $script:tray.Dispose()
    try { $script:mutex.ReleaseMutex() } catch {}
    $app.Shutdown()
})

Update-Layout
$null = Read-Status
Process-Status
$script:mode = ''
Apply-Mode
$modeTimer.Start()
$dataTimer.Start()
$script:win.Show()
[void]$app.Run()
