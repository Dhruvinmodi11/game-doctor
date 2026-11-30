# Opens the real window off-screen, uses it, and can save pictures made from sample data.
param([string]$Pictures)
$root = Split-Path $PSScriptRoot
foreach ($f in 'Core', 'Fixes', 'Gpu', 'Evidence', 'Rules', 'Insight', 'Window') { . (Join-Path $root "src\$f.ps1") }
$script:Pass = 0; $script:Fail = 0
function Check([string]$Name, [bool]$Ok) { if ($Ok) { $script:Pass++ } else { $script:Fail++; Write-Host "FAIL $Name" -ForegroundColor Red } }
function Wait-Ui([int]$Ms, [scriptblock]$Until = { $false }) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $Ms -and -not (& $Until)) {
        $frame = New-Object Windows.Threading.DispatcherFrame
        [void]$w.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Windows.Threading.DispatcherOperationCallback] { param($x) $x.Continue = $false; $null }, $frame)
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        Start-Sleep -Milliseconds 30
    }
}
function Click($b) { $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
function Save-Picture([string]$Name) {
    if (-not $Pictures) { return }
    Wait-Ui 400
    $v = $w.Content
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$v.ActualWidth), ([int]$v.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $rect = New-Object Windows.Rect 0, 0, $v.ActualWidth, $v.ActualHeight
    $dc.DrawRectangle($w.Background, $null, $rect)
    $dc.DrawRectangle((New-Object Windows.Media.VisualBrush $v), $null, $rect)
    $dc.Close()
    $bmp.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $s = [IO.File]::Create((Join-Path $Pictures $Name)); $enc.Save($s); $s.Close()
}
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('gd-win-' + [guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory $tmp)
try {
    $w = Initialize-Window $root (Join-Path $tmp 'journal')
    $w.WindowStartupLocation = 'Manual'; $w.Left = -5000; $w.Top = 0; $w.ShowInTaskbar = $false; $w.ShowActivated = $false
    $w.Show()
    foreach ($n in 'Sample Racer', 'Sample Quest', 'Sample Arena') { [void]$ui.Games.Items.Add([pscustomobject]@{ Name = $n; Path = $tmp; Source = 'Sample' }) }
    Check 'check is off until a game is picked' (-not $ui.Check.IsEnabled)
    $ui.Games.SelectedIndex = 1
    Check 'picking a game turns check on' ($ui.Check.IsEnabled -and $ui.Heading.Text -eq 'Sample Quest')

    # a real background check of an empty folder
    Click $ui.Check
    Check 'window stays usable while checking' ($null -ne $script:job -and -not $ui.Check.IsEnabled)
    Wait-Ui 90000 { $null -eq $script:job }
    Check 'check finishes with cards' ($ui.Cards.Children.Count -gt 0 -and $ui.Status.Text -like 'Check finished*')
    if ($ui.Status.Text -notlike 'Check finished*') { Write-Host $ui.Status.Text }
    Check 'empty folder is reported' (@($script:diag.Findings | ForEach-Object { $_.Id }) -contains 'no-game-program')

    # sample findings, used for the pictures
    $facts = @{ 'crash.code' = 'c0000005'; 'crash.module' = 'nvwgf2umx.dll'; 'crash.count' = 4; 'crash.sameModuleCount' = 4; 'gpu.resetCount' = 2; 'gpu.unpinned' = $true; 'gpu.names' = 'Fast card, Built-in graphics'; 'ai.modelProcesses' = 1; 'ai.names' = 'llama-server'; 'gpu.vramPercent' = 93 }
    $ev = [pscustomobject]@{ Facts = $facts; Exes = @('D:\Games\Sample Quest\quest.exe'); NotChecked = @() }
    $d = [pscustomobject]@{ Evidence = $ev; Findings = @(Get-Findings $ev (Import-Rules (Join-Path $root 'rules')).Rules); RuleProblems = @(); ChangesBefore = @([pscustomobject]@{ HoursBefore = 3.2; Type = 'Driver'; What = 'Display driver installed' }) }
    Show-DiagnosisCards $d
    Set-Status 'Check finished. Fixes ask before they change anything. (Sample data)'
    Check 'sample findings shown' ($ui.Cards.Children.Count -eq $d.Findings.Count + 1 -and $ui.Report.IsEnabled)
    Save-Picture 'diagnosis.png'

    # monitor: start, then stop too early
    function Smp { [pscustomobject]@{ Adapter = 'Sample card'; TempC = 86; Util = 98; VramUsedMB = 7800; VramTotalMB = 8000; Thermal = $true; PowerBrake = $false; FreeRamGB = 4.2 } }
    Click $ui.Watch
    Check 'monitor button becomes stop' ($ui.Watch.Content -eq 'Stop and show result')
    Wait-Ui 1500
    Click $ui.Watch
    Wait-Ui 60000 { $null -eq $script:job }
    Check 'stopping early is explained' ($ui.Status.Text -like 'Not completed*' -and $ui.Watch.Content -eq 'Watch my session')
    Show-SessionCards (Get-SessionSummary @(1..120 | ForEach-Object { Smp }))
    Set-Status 'Session finished. (Sample data)'
    Check 'session result shown' ($ui.Cards.Children.Count -eq 1)
    Save-Picture 'session.png'
    $w.Close()
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host "window: $script:Pass passed, $script:Fail failed"
if ($script:Fail) { exit 1 }
