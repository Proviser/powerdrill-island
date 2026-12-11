$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Powerdrill Island" WindowStyle="None" AllowsTransparency="True" Background="{x:Null}"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        Width="460" Height="640" UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI">
  <Grid>
    <Border x:Name="Island" Background="#FF0B0B0D" BorderBrush="#26FFFFFF" BorderThickness="1,0,1,1"
            HorizontalAlignment="Center" VerticalAlignment="Top" Width="140" Height="32"
            ClipToBounds="True" CornerRadius="0,0,16,16">
      <Grid>
        <Grid x:Name="Pill" Height="32" VerticalAlignment="Top" Margin="14,0,14,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Ellipse x:Name="Dot" Width="9" Height="9" Fill="#FF34D399" VerticalAlignment="Center" Margin="0,0,9,0"/>
          <TextBlock x:Name="PillMain" Grid.Column="1" FontSize="12.5" FontWeight="SemiBold" Foreground="#FFF2F2F5"
                     VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="PillSub" Grid.Column="2" FontSize="11" Foreground="#FF8E8E99"
                     VerticalAlignment="Center" Margin="9,0,0,0"/>
        </Grid>
        <StackPanel x:Name="Panel" Margin="16,14,16,16" Width="366" VerticalAlignment="Top"
                    HorizontalAlignment="Center" Opacity="0" Visibility="Collapsed"/>
      </Grid>
    </Border>
  </Grid>
</Window>
"@

$script:win = [Windows.Markup.XamlReader]::Parse($xaml)
$script:island = $script:win.FindName('Island')
$script:pill = $script:win.FindName('Pill')
$script:dot = $script:win.FindName('Dot')
$script:pillMain = $script:win.FindName('PillMain')
$script:pillSub = $script:win.FindName('PillSub')
$script:panel = $script:win.FindName('Panel')

$script:st = $null
$script:hovered = $false
$script:pinned = $false
$script:mode = ''
$script:peekUntil = 0
$script:peekText = ''
$script:peekColor = $script:C.green
$script:overSince = 0
$script:outSince = 0
$script:cur = @{ w = 140.0; h = 32.0; r = 16.0 }
$script:vel = @{ w = 0.0; h = 0.0; r = 0.0 }
$script:tgt = @{ w = 140.0; h = 32.0; r = 16.0 }
$script:pillOp = 1.0
$script:panelOp = 0.0
$script:pillH = 32
$script:swSpring = [Diagnostics.Stopwatch]::StartNew()
$script:pulsing = $false

function Start-Pulse([bool]$on) {
    if ($on -eq $script:pulsing) { return }
    $script:pulsing = $on
    if ($on) {
        $an = New-Object Windows.Media.Animation.DoubleAnimation(1.0, 0.25, [TimeSpan]::FromMilliseconds(700))
        $an.AutoReverse = $true
        $an.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
        $script:dot.BeginAnimation([Windows.UIElement]::OpacityProperty, $an)
    } else {
        $script:dot.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
        $script:dot.Opacity = 1
    }
}

function Add-Section([string]$title) {
    $sep = New-Object Windows.Controls.Border
    $sep.Height = 1
    $sep.Background = Get-Brush $script:C.line
    $sep.Margin = New-Object Windows.Thickness(0, 12, 0, 8)
    [void]$script:panel.Children.Add($sep)
    $t = New-Text $title 10.5 $script:C.muted 'SemiBold'
    $t.Margin = New-Object Windows.Thickness(0, 0, 0, 5)
    [void]$script:panel.Children.Add($t)
}

function New-Stat([string]$value, [string]$caption, [string]$color) {
    $sp = New-Object Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text $value 15 $color 'SemiBold'))
    [void]$sp.Children.Add((New-Text $caption 10 $script:C.muted))
    return $sp
}

function Build-Panel {
    $p = $script:panel
    $p.Children.Clear()
    $s = $script:st
    $cfg = $script:cfg
    if (-not $s -or -not $s.ok) {
        [void]$p.Children.Add((New-Text 'Нет данных от сборщика' 13 $script:C.amber 'SemiBold'))
        $msg = if ($s -and $s.error) { [string]$s.error } else { 'Жду status.json…' }
        [void]$p.Children.Add((New-Text $msg 11 $script:C.muted))
        return
    }
    $d = $s.daily
    $nowMs = Get-NowMs
    $col = Get-PctColor $d.pct $cfg.lowCreditsPct

    $hdrL = New-Text 'КРЕДИТЫ СЕГОДНЯ' 10.5 $script:C.muted 'SemiBold'
    $hdrR = New-Text ('сброс через ' + (Format-HM ($d.msToReset - ($nowMs - $s.now)))) 10.5 $script:C.muted
    [void]$p.Children.Add((New-Pair $hdrL $hdrR))

    $big = New-Object Windows.Controls.StackPanel
    $big.Orientation = 'Horizontal'
    $num = New-Text ([string][int][math]::Round($d.remaining)) 30 $col 'Bold'
    $num.Margin = New-Object Windows.Thickness(0, 2, 6, 0)
    $of = New-Text ('осталось из ' + [int]$d.limit) 12 $script:C.muted
    $of.VerticalAlignment = 'Bottom'
    $of.Margin = New-Object Windows.Thickness(0, 0, 0, 7)
    [void]$big.Children.Add($num)
    [void]$big.Children.Add($of)
    [void]$p.Children.Add($big)

    $evenRemain = ($d.limit - $d.evenUse) / [math]::Max(1.0, [double]$d.limit)
    $bar = New-Bar $d.pct $col $evenRemain
    $bar.Margin = New-Object Windows.Thickness(0, 4, 0, 0)
    [void]$p.Children.Add($bar)

    $ahead = [int][math]::Round($d.ahead)
    if ($ahead -gt 0) { $pace = "расход выше ровного темпа на $ahead"; $pc = $script:C.amber }
    else { $pace = 'расход ниже ровного темпа на ' + [math]::Abs($ahead); $pc = $script:C.green }
    $paceT = New-Text $pace 10.5 $pc
    $paceT.Margin = New-Object Windows.Thickness(0, 6, 0, 0)
    [void]$p.Children.Add($paceT)

    # stats row
    $row = New-Object Windows.Controls.Primitives.UniformGrid
    $row.Columns = 3
    $row.Margin = New-Object Windows.Thickness(0, 12, 0, 0)
    $bph = [int][math]::Round($s.burn.creditsPerHour)
    [void]$row.Children.Add((New-Stat ("$bph кр/ч") ("расход за $($s.burn.windowMin) мин") $script:C.text))
    if ($null -eq $d.hoursToEmpty) {
        [void]$row.Children.Add((New-Stat '—' 'хватит на' $script:C.muted))
    } elseif ($d.willLastUntilReset) {
        [void]$row.Children.Add((New-Stat 'до сброса' 'хватит на ✓' $script:C.green))
    } else {
        $mins = $d.hoursToEmpty * 60
        $txt = if ($mins -lt 90) { '~' + [int]$mins + ' мин' } else { '~' + ('{0:0.0}' -f $d.hoursToEmpty) + ' ч' }
        [void]$row.Children.Add((New-Stat $txt 'хватит на' $script:C.red))
    }
    [void]$row.Children.Add((New-Stat (Format-Num $s.tokensToday) 'токенов сегодня' $script:C.text))
    [void]$p.Children.Add($row)

    # context
    if ($s.context) {
        $cc = Get-CtxColor $s.context.pct
        $l = New-Text ('Контекст  ' + (Format-Num $s.context.used) + ' / ' + (Format-Num $s.context.limit)) 11 $script:C.muted
        $r = New-Text (('{0:0}%' -f ($s.context.pct * 100))) 11 $cc 'SemiBold'
        $pr = New-Pair $l $r
        $pr.Margin = New-Object Windows.Thickness(0, 12, 0, 4)
        [void]$p.Children.Add($pr)
        [void]$p.Children.Add((New-Bar $s.context.pct $cc))
    }

    # 7 day history
    Add-Section 'ЗА 7 ДНЕЙ'
    $max = 1.0
    foreach ($h in $s.history) { if ($h.credits -gt $max) { $max = [double]$h.credits } }
    $g = New-Object Windows.Controls.Grid
    for ($i = 0; $i -lt 7; $i++) { [void]$g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition)) }
    $r0 = New-Object Windows.Controls.RowDefinition
    $r0.Height = New-Object Windows.GridLength(38)
    $r1 = New-Object Windows.Controls.RowDefinition
    $r1.Height = [Windows.GridLength]::Auto
    [void]$g.RowDefinitions.Add($r0)
    [void]$g.RowDefinitions.Add($r1)
    $days = @($s.history)
    for ($i = 0; $i -lt $days.Count -and $i -lt 7; $i++) {
        $h = $days[$i]
        $isToday = ($i -eq $days.Count - 1)
        $b = New-Object Windows.Controls.Border
        $b.Height = [math]::Max(2.0, 36.0 * $h.credits / $max)
        $b.VerticalAlignment = 'Bottom'
        $b.Margin = New-Object Windows.Thickness(5, 0, 5, 0)
        $b.CornerRadius = New-Object Windows.CornerRadius(3)
        $b.Background = Get-Brush ($(if ($isToday) { $script:C.blue } else { '#40FFFFFF' }))
        $b.ToolTip = "$($h.day): $([int]$h.credits) кр"
        [Windows.Controls.Grid]::SetColumn($b, $i)
        [void]$g.Children.Add($b)
        $dt = [datetime]::ParseExact($h.day, 'yyyy-MM-dd', $null)
        $wd = @('Вс', 'Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб')[[int]$dt.DayOfWeek]
        $lb = New-Text $wd 9.5 ($(if ($isToday) { $script:C.text } else { $script:C.muted }))
        $lb.HorizontalAlignment = 'Center'
        $lb.Margin = New-Object Windows.Thickness(0, 3, 0, 0)
        [Windows.Controls.Grid]::SetColumn($lb, $i)
        [Windows.Controls.Grid]::SetRow($lb, 1)
        [void]$g.Children.Add($lb)
    }
    [void]$p.Children.Add($g)

    # tasks
    $title = if ($s.busy -gt 0) { 'ЗАДАЧИ · выполняется ' + $s.busy } else { 'ЗАДАЧИ' }
    Add-Section $title
    $tasks = @($s.tasks)
    if ($tasks.Count -eq 0) {
        [void]$p.Children.Add((New-Text 'Сейчас ничего не выполняется' 11.5 $script:C.muted))
    }
    foreach ($t in $tasks) {
        $icon = switch ($t.status) { 'running' { '●' } 'done' { '✓' } 'cancelled' { '✕' } default { '○' } }
        $ic = switch ($t.status) { 'running' { $script:C.blue } 'done' { $script:C.green } 'cancelled' { $script:C.red } default { $script:C.dim } }
        $line = New-Object Windows.Controls.Grid
        $line.Margin = New-Object Windows.Thickness(0, 2, 0, 2)
        foreach ($w in @([Windows.GridLength]::Auto, (New-Object Windows.GridLength(1, 'Star')), [Windows.GridLength]::Auto)) {
            $cd = New-Object Windows.Controls.ColumnDefinition
            $cd.Width = $w
            [void]$line.ColumnDefinitions.Add($cd)
        }
        $ii = New-Text $icon 10 $ic
        $ii.Margin = New-Object Windows.Thickness(0, 3, 8, 0)
        $ii.VerticalAlignment = 'Top'
        [void]$line.Children.Add($ii)
        $mid = New-Object Windows.Controls.StackPanel
        $tc = if ($t.status -eq 'done') { $script:C.muted } else { $script:C.text }
        [void]$mid.Children.Add((New-Text $t.text 12 $tc))
        if ($t.detail) { [void]$mid.Children.Add((New-Text $t.detail 10 $script:C.muted)) }
        [Windows.Controls.Grid]::SetColumn($mid, 1)
        [void]$line.Children.Add($mid)
        if ($t.elapsed -gt 0) {
            $started = $s.now - $t.elapsed
            $el = New-Text (Format-Dur ($nowMs - $started)) 11 $script:C.muted
            $el.Margin = New-Object Windows.Thickness(8, 1, 0, 0)
            $el.VerticalAlignment = 'Top'
            [Windows.Controls.Grid]::SetColumn($el, 2)
            [void]$line.Children.Add($el)
        }
        [void]$p.Children.Add($line)
    }
    if ($s.more -gt 0) { [void]$p.Children.Add((New-Text ('и ещё ' + $s.more + '…') 10.5 $script:C.muted)) }

    # recent
    $rec = @($s.recent | Where-Object { -not $_.busy } | Select-Object -First 3)
    if ($rec.Count -gt 0) {
        Add-Section 'НЕДАВНИЕ'
        foreach ($r in $rec) {
            $ago = Format-HM ($nowMs - $r.updated)
            $pr = New-Pair (New-Text $r.title 11.5 $script:C.text) (New-Text ([string][int]$r.credits + ' кр · ' + $ago + ' назад') 10.5 $script:C.muted)
            $pr.Margin = New-Object Windows.Thickness(0, 2, 0, 2)
            [void]$p.Children.Add($pr)
        }
    }

    # footer
    $foot = @()
    if ($s.schedules.count -gt 0) { $foot += ('расписаний: ' + $s.schedules.count) }
    if ($s.monthly) { $foot += ('месяц: ' + [int]$s.monthly.used + ' / ' + [int]$s.monthly.limit) }
    $foot += $script:cfg.hotkey
    $ft = New-Text ($foot -join '  ·  ') 10 $script:C.dim
    $ft.Margin = New-Object Windows.Thickness(0, 12, 0, 0)
    $ft.HorizontalAlignment = 'Center'
    [void]$p.Children.Add($ft)
}

function Update-Pill {
    $s = $script:st
    $nowMs = Get-NowMs
    $mode = $script:mode
    $ok = $s -and $s.ok
    if ($mode -eq 'peek') {
        $script:dot.Fill = Get-Brush $script:peekColor
        $script:pillMain.Text = $script:peekText
        $script:pillSub.Text = ''
        Start-Pulse $false
        return
    }
    if (-not $ok) {
        $script:dot.Fill = Get-Brush $script:C.dim
        $script:pillMain.Text = 'нет данных'
        $script:pillSub.Text = ''
        Start-Pulse $false
        return
    }
    $col = Get-PctColor $s.daily.pct $script:cfg.lowCreditsPct
    $credits = [string][int][math]::Round($s.daily.remaining)
    if ($s.busy -gt 0 -and $mode -ne 'open') {
        $task = @($s.tasks | Where-Object { $_.kind -eq 'session' })[0]
        $script:dot.Fill = Get-Brush $script:C.blue
        $script:pillMain.Text = if ($task) { $task.text } else { 'работает…' }
        $el = if ($task) { Format-Dur ($nowMs - ($s.now - $task.elapsed)) } else { '' }
        $script:pillSub.Text = "$el  ·  $credits"
        Start-Pulse $true
    } else {
        $script:dot.Fill = Get-Brush $col
        $script:pillMain.Text = "$credits кр"
        $script:pillSub.Text = if ($s.busy -gt 0) { 'работает' } else { '' }
        Start-Pulse ($s.busy -gt 0)
    }
}

function Set-Targets {
    $m = $script:mode
    switch ($m) {
        'open' {
            $script:panel.Visibility = 'Visible'; $script:panel.Measure((New-Object Windows.Size(366, [double]::PositiveInfinity)))
            $h = [math]::Min(610.0, $script:panel.DesiredSize.Height + 30.0)
            $script:tgt.w = 400.0; $script:tgt.h = [double]$h; $script:tgt.r = 28.0
        }
        'peek' { $script:tgt.w = 340.0; $script:tgt.h = 42.0; $script:tgt.r = 21.0; $script:pillH = 42 }
        'live' { $script:tgt.w = 300.0; $script:tgt.h = 36.0; $script:tgt.r = 18.0; $script:pillH = 36 }
        default { $script:tgt.w = 140.0; $script:tgt.h = 32.0; $script:tgt.r = 16.0; $script:pillH = 32 }
    }
    if ($m -ne 'open') { $script:pill.Height = $script:pillH }
    if (-not $script:springTimer.IsEnabled) {
        $script:swSpring.Restart()
        $script:springTimer.Start()
    }
}

function Step-Spring {
    $dt = [math]::Min(0.033, [math]::Max(0.004, $script:swSpring.Elapsed.TotalSeconds))
    $script:swSpring.Restart()
    $moving = $false
    foreach ($k in 'w', 'h', 'r') {
        $x = $script:cur[$k]; $v = $script:vel[$k]; $t = $script:tgt[$k]
        $a = ($t - $x) * 280.0 - $v * 23.0
        $v += $a * $dt
        $x += $v * $dt
        if ([math]::Abs($t - $x) -lt 0.25 -and [math]::Abs($v) -lt 1.0) { $x = $t; $v = 0.0 } else { $moving = $true }
        $script:cur[$k] = $x; $script:vel[$k] = $v
    }
    $w = [math]::Max(40.0, $script:cur.w); $h = [math]::Max(20.0, $script:cur.h)
    $r = [math]::Min([math]::Max(0.0, $script:cur.r), $h / 2.0)
    $script:island.Width = $w
    $script:island.Height = $h
    $script:island.CornerRadius = New-Object Windows.CornerRadius(0, 0, $r, $r)

    $open = ($script:mode -eq 'open')
    $pt = if ($open) { 0.0 } else { 1.0 }
    $qt = if ($open) { 1.0 } else { 0.0 }
    $script:pillOp += ($pt - $script:pillOp) * 0.3
    $script:panelOp += ($qt - $script:panelOp) * 0.22
    if ([math]::Abs($pt - $script:pillOp) -lt 0.02) { $script:pillOp = $pt } else { $moving = $true }
    if ([math]::Abs($qt - $script:panelOp) -lt 0.02) { $script:panelOp = $qt } else { $moving = $true }
    $script:pill.Opacity = $script:pillOp
    $script:pill.Visibility = if ($script:pillOp -lt 0.02) { 'Hidden' } else { 'Visible' }
    $script:panel.Opacity = $script:panelOp
    $script:panel.Visibility = if ($script:panelOp -lt 0.02) { 'Collapsed' } else { 'Visible' }
    if (-not $moving) { $script:springTimer.Stop() }
}

$script:springTimer = New-Object Windows.Threading.DispatcherTimer
$script:springTimer.Interval = [TimeSpan]::FromMilliseconds(16)
$script:springTimer.Add_Tick({ Step-Spring })
