<#
  Game Doctor - finds out why a PC game crashes or runs badly, shows the evidence, and offers safe fixes.
  Menu:            GameDoctor.cmd
  Read-only check: GameDoctor.ps1 -Game "D:\Games\My Game" [-Json] [-Explain]
  Monitor:         GameDoctor.ps1 -Watch 30
  Compare:         GameDoctor.ps1 -Before a1.json,a2.json,a3.json -After b1.json,b2.json,b3.json
#>
[CmdletBinding()]
param([string]$Game, [int]$Days = 7, [switch]$Json, [switch]$Explain, [string]$Model, [ValidateRange(0, 240)][int]$Watch = 0, [string[]]$Before, [string[]]$After, [switch]$Undo)

Set-StrictMode -Off
foreach ($f in 'Core', 'Fixes', 'Evidence', 'Rules', 'Insight') { . (Join-Path $PSScriptRoot "src\$f.ps1") }
$Journal = Join-Path $env:LOCALAPPDATA 'GameDoctor\journal'
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }

function Invoke-Diagnosis([string]$Path) {
    $ev = Get-Evidence $Path $Days
    $set = Import-Rules (Join-Path $PSScriptRoot 'rules')
    $changes = @()
    if ($ev.Crashes.Count) { $changes = @(Get-ChangesBeforeCrash $ev.Crashes (Get-SystemChanges (Get-Date).AddDays(-($Days + 3)))) }
    $ev.NotChecked = @($script:NotChecked)
    [pscustomobject]@{ Evidence = $ev; Findings = @(Get-Findings $ev $set.Rules); RuleProblems = @($set.Problems); ChangesBefore = $changes }
}

function Show-Diagnosis($d) {
    Say ''
    if (-not $d.Findings.Count) { Say 'No known problem was found in the checks that ran. That does not prove there is none.' Green }
    $i = 0
    foreach ($x in $d.Findings) {
        $i++
        $col = 'Yellow'; if ($x.Kind -eq 'cause') { $col = 'Red' } elseif ($x.Kind -eq 'info') { $col = 'Cyan' }
        Say ("{0}. [{1}] {2}" -f $i, $x.Confidence, $x.Title) $col
        Say "   Why:      $($x.Why)"
        Say "   Do this:  $($x.Advice)" White
        Say "   Evidence: $($x.Evidence -join '; ')" DarkGray
    }
    if ($d.ChangesBefore.Count) {
        Say "`nWhat changed in the 3 days before the first recorded crash (a lead, not proof):" Cyan
        foreach ($c in ($d.ChangesBefore | Select-Object -First 8)) { Say ("   {0,5} h before  {1,-9} {2}" -f $c.HoursBefore, $c.Type, $c.What) }
    }
    if ($d.Evidence.NotChecked.Count) { Say "`nCould not check: $(@($d.Evidence.NotChecked | ForEach-Object { $_.Check }) -join ', ')" Yellow }
    foreach ($p in $d.RuleProblems) { Say "Rule ignored: $p" Yellow }
}

function Select-Fix($d) {
    $ids = @($d.Findings | ForEach-Object { $_.Fixes } | Select-Object -Unique)
    if (-not $ids.Count) { return }
    Say "`nFixes:" Cyan
    for ($i = 0; $i -lt $ids.Count; $i++) { Say ("  {0}. {1}" -f ($i + 1), (Get-FixInfo $ids[$i] $d.Evidence).Title) }
    $n = Read-Host 'Fix number (Enter = none)'
    if ($n -notmatch '^\d{1,2}$' -or [int]$n -lt 1 -or [int]$n -gt $ids.Count) { return }
    $id = $ids[[int]$n - 1]
    $info = Get-FixInfo $id $d.Evidence
    $info.Preview | ForEach-Object { Say "   $_" White }
    if ((Read-Host 'Do this? (Y/N)') -notmatch '^[Yy]') { return }
    try { Say (Invoke-Fix $id $d.Evidence $Journal) Green; if ($info.Undo) { Say 'You can reverse this with Undo in the menu.' } }
    catch { Say "Not completed: $($_.Exception.Message)" Red }
}

function Show-Compare($Before, $After) {
    $c = Compare-Captures @($Before | ForEach-Object { Import-Capture $_ }) @($After | ForEach-Object { Import-Capture $_ })
    $c.Rows | Format-Table -AutoSize | Out-Host
    $c.Warnings | ForEach-Object { Say $_ Yellow }
}

if ($Undo) { Undo-LastFix $Journal; return }
if ($Watch) { Watch-Session $Watch | Format-List; return }
if ($Before -or $After) { if (-not ($Before -and $After)) { throw 'Give both -Before and -After captures.' }; Show-Compare $Before $After; return }
if ($Game) {
    if (-not (Test-Path -LiteralPath $Game -PathType Container)) { throw "Folder not found: $Game" }
    $d = Invoke-Diagnosis (Get-Item -LiteralPath $Game).FullName
    if ($Json) { Get-RedactedText ($d | ConvertTo-Json -Depth 8) } else { Show-Diagnosis $d }
    if ($Explain -and -not $Json) { Say "`nAI summary (may be wrong; the findings above are the source):" Cyan; try { Say (Get-AiExplanation $d.Findings $Model) } catch { Say "AI summary unavailable: $($_.Exception.Message)" Yellow } }
    return
}

$blank = 0
while ($blank -lt 5) {
    Say "`n=============== GAME DOCTOR ===============" Cyan
    Say ' 1. My game crashes or runs badly'
    Say ' 2. Watch a play session (heat, throttling, memory)'
    Say ' 3. Save a shareable report (names removed)'
    Say ' 4. Undo the last change'
    Say ' 0. Exit'
    $c = Read-Host 'Choose'
    if ($c -eq '0') { break }
    if ($c) { $blank = 0 } else { $blank++ }   # stops when input has ended
    try {
        if ($c -eq '1' -or $c -eq '3') {
            $games = @(Get-InstalledGames)
            for ($i = 0; $i -lt $games.Count; $i++) { Say ("{0,3}. {1} ({2})" -f ($i + 1), $games[$i].Name, $games[$i].Source) }
            $p = (Read-Host 'Game number, or paste a game folder').Trim('"', ' ')
            if ($p -match '^\d{1,4}$' -and [int]$p -ge 1 -and [int]$p -le $games.Count) { $p = $games[[int]$p - 1].Path }
            if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Container)) { Say 'Folder not found.' Yellow; continue }
            Say 'Checking (nothing is changed)...' DarkGray
            $d = Invoke-Diagnosis (Get-Item -LiteralPath $p).FullName
            if ($c -eq '3') {
                $out = Join-Path ([Environment]::GetFolderPath('Desktop')) ('GameDoctor-report-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
                Get-RedactedText ($d | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $out -Encoding UTF8
                Say "Saved: $out  (read it before sharing)" Green
            } else { Show-Diagnosis $d; Select-Fix $d }
        }
        elseif ($c -eq '2') {
            $m = Read-Host 'Minutes to watch (1-240)'
            if ($m -match '^\d{1,3}$' -and [int]$m -ge 1 -and [int]$m -le 240) { Say 'Start your game now. Keep this window open.'; Watch-Session ([int]$m) | Format-List | Out-Host }
        }
        elseif ($c -eq '4') { Say (Undo-LastFix $Journal) Green }
    } catch { Say "Problem: $($_.Exception.Message)" Red }
}
