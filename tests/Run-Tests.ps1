# Needs no modules. Touches only a throw-away registry key and a temp folder.
$root = Split-Path $PSScriptRoot
foreach ($f in 'Core', 'Fixes', 'Gpu', 'Evidence', 'Rules', 'Insight') { . (Join-Path $root "src\$f.ps1") }
$script:Pass = 0; $script:Fail = 0
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $msg = ''
    try { $ok = [bool](& $Body) } catch { $msg = $_.Exception.Message }
    if ($ok) { $script:Pass++ } else { $script:Fail++; Write-Host "FAIL $Name $msg" -ForegroundColor Red }
}
function Throws([scriptblock]$Body) { try { [void](& $Body); $false } catch { $true } }
function Ev([hashtable]$Facts) { [pscustomobject]@{ Facts = $Facts; Exes = @() } }
$set = Import-Rules (Join-Path $root 'rules')
function Ids([hashtable]$Facts) { @(Get-Findings (Ev $Facts) $set.Rules | ForEach-Object { $_.Id }) }

# parsing
foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1) { Check "parses $($f.Name)" { $t = $null; $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$t, [ref]$e); $e.Count -eq 0 } }
# core
Check 'folder match is whole-name' { (Test-InFolder 'D:\G\A\x.exe' 'D:\G\A') -and -not (Test-InFolder 'D:\G\A 2\x.exe' 'D:\G\A') }
Check 'escapes removed' { (Get-SafeText ("a" + [char]27 + "[31mb")) -eq 'a[31mb' }
Check 'user path redacted' { (Get-RedactedText 'C:\Users\someone\x') -eq 'C:\Users\USER\x' }
Check 'json-escaped user path redacted' { (Get-RedactedText 'C:\\Users\\someone\\x') -eq 'C:\\Users\\USER\\x' }
Check 'failed check is recorded' { $script:NotChecked.Clear(); $r = Invoke-Collector 'x' { throw 'no' }; $null -eq $r -and $script:NotChecked.Count -eq 1 }
Check 'bad log name is not "no events"' { Throws { Get-Events @{ LogName = 'NoSuchLog-GD' } } }
# rules
Check 'shipped rules valid' { $set.Problems.Count -eq 0 -and $set.Rules.Count -gt 15 }
Check 'no facts, no findings' { (Ids @{}).Count -eq 0 }
Check 'unknown never matches' { -not (Test-Condition ([pscustomobject]@{ fact = 'a.b'; op = 'lt'; value = 5 }) @{ 'a.b' = $null }) }
Check 'missing DLL found' { (Ids @{ 'crash.code' = 'c0000135' }) -contains 'missing-vc-runtime' }
Check 'GPU driver crash boosted' { $x = @(Get-Findings (Ev @{ 'crash.module' = 'nvwgf2umx.dll'; 'gpu.resetCount' = 2 }) $set.Rules)[0]; $x.Id -eq 'gpu-driver-crash' -and $x.Score -eq 85 }
Check 'illegal instruction found' { (Ids @{ 'crash.code' = 'c000001d'; 'cpu.avx2' = $true }) -contains 'illegal-instruction' }
Check 'AI conflict found' { (Ids @{ 'ai.modelProcesses' = 1; 'gpu.vramPercent' = 70 }) -contains 'ai-memory-conflict' }
Check 'causes rank first' { (Ids @{ 'memory.freeGB' = 1; 'crash.code' = 'c0000135' })[0] -eq 'missing-vc-runtime' }
Check 'unknown fix rejected' { @(Test-Rule ([pscustomobject]@{ id = 'bad-one'; kind = 'cause'; base = 50; title = 't'; why = 'w'; advice = 'a'; when = @([pscustomobject]@{ fact = 'a.b'; op = 'eq'; value = 1 }); fixes = @('run-anything') })).Count -eq 1 }
Check 'slow pattern is stopped' { $sw = [Diagnostics.Stopwatch]::StartNew(); $r = Test-Condition ([pscustomobject]@{ fact = 'a.b'; op = 'match'; value = '^(a+)+$' }) @{ 'a.b' = ('a' * 40 + '!') }; -not $r -and $sw.Elapsed.TotalSeconds -lt 3 }
Check 'all rule facts are collected' {
    $src = Get-Content (Join-Path $root 'src\Evidence.ps1') -Raw
    @($set.Rules | ForEach-Object { @($_.when) + @($_.boost) } | Where-Object { $_ } | Where-Object { -not $src.Contains("f['$($_.fact)']") }).Count -eq 0
}
# fixes and undo
Check 'GPU preference keeps other values' { (Merge-GpuPreference 'SwapEffectUpgradeEnable=1;GpuPreference=1;') -eq 'SwapEffectUpgradeEnable=1;GpuPreference=2;' }
Check 'only current-user keys' { Throws { Set-RegValue 'HKLM:\Software\X' 'a' 'b' } }
$id = [guid]::NewGuid().ToString('N'); $key = "HKCU:\Software\GameDoctorTest-$id"; $tmp = Join-Path ([IO.Path]::GetTempPath()) "gd-test-$id"
try {
    $exe1 = 'D:\Games\[Repack] A\a.exe'; $exe2 = 'D:\Games\B\b.exe'
    Set-RegValue $key $exe1 'GpuPreference=1;'
    $ev = [pscustomobject]@{ Exes = @($exe1, $exe2) }
    Check 'fix applies' { [void](Invoke-Fix 'gpu-high-performance' $ev $tmp $key); (Get-RegValue $key $exe1).Value -eq 'GpuPreference=2;' -and (Get-RegValue $key $exe2).Exists }
    Check 'undo refuses newer change' { Set-RegValue $key $exe1 'GpuPreference=0;'; (Throws { Undo-LastFix $tmp $key }) -and (Get-RegValue $key $exe2).Exists }
    Check 'undo restores and removes' { Set-RegValue $key $exe1 'GpuPreference=2;'; [void](Undo-LastFix $tmp $key); (Get-RegValue $key $exe1).Value -eq 'GpuPreference=1;' -and -not (Get-RegValue $key $exe2).Exists }
    Check 'second undo does nothing' { (Undo-LastFix $tmp $key) -eq 'Nothing to undo.' }
    Check 'tampered journal refused' {
        [pscustomobject]@{ Fix = 'x'; Undone = $false; Changes = @([pscustomobject]@{ Key = 'HKCU:\Software\Other'; Name = 'a'; Old = 'b'; New = 'c' }) } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $tmp '99999999-x.json') -Encoding UTF8
        Throws { Undo-LastFix $tmp $key }
    }
    # captures
    $cap = Join-Path $tmp 'c.txt'
    '{"Info":{"ProcessName":"g.exe"},"Runs":[{"CaptureData":{"MsBetweenPresents":[' + ((@(10) * 198 + 50, 50) -join ',') + ']}}]}' | Set-Content $cap -Encoding UTF8
    Check 'capture is read' { $s = Import-Capture $cap; $s.Process -eq 'g.exe' -and [math]::Abs($s.Low1Fps - 20) -lt 0.01 -and [math]::Abs($s.AvgFps - 96.15) -lt 0.01 }
} finally {
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("Software\GameDoctorTest-$id", $false)
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
# comparison
function Cap($avg, $low, $p = 'g.exe') { [pscustomobject]@{ Seconds = 60; AvgFps = $avg; Low1Fps = $low; Process = $p } }
Check 'clear gain' { (Compare-Captures @((Cap 100 60), (Cap 101 61), (Cap 99 59)) @((Cap 110 70), (Cap 111 71), (Cap 109 69))).Rows[0].Verdict -eq 'Better' }
Check 'overlap is not a gain' { (Compare-Captures @((Cap 90 60), (Cap 100 60), (Cap 112 60)) @((Cap 100 60), (Cap 110 60), (Cap 115 60))).Rows[0].Verdict -eq 'No clear difference' }
Check 'too few runs, no verdict' { (Compare-Captures @(Cap 100 60) @(Cap 200 90)).Rows[0].Verdict -eq 'Not enough data' }
Check 'different games refused' { Throws { Compare-Captures @(Cap 1 1 'a') @(Cap 1 1 'b') } }
# game detection
Check 'protected game matched by name' { Test-GameProcess ([pscustomobject]@{ Name = 'PBZ'; Path = $null }) 'D:\G' @('PBZ.exe') }
Check 'same name elsewhere is not the game' { -not (Test-GameProcess ([pscustomobject]@{ Name = 'PBZ'; Path = 'C:\X\PBZ.exe' }) 'D:\G' @('PBZ.exe')) }
Check 'small tools are not the game' {
    $d = Join-Path ([IO.Path]::GetTempPath()) "gd-exe-$id"; [void](New-Item -ItemType Directory $d)
    try { foreach ($x in @('game.exe', 90), @('tool.exe', 6)) { $s = [IO.File]::Create("$d\$($x[0])"); $s.SetLength($x[1] * 1MB); $s.Close() }; $r = @(Get-GameExes $d); $r.Count -eq 1 -and $r[0].Name -eq 'game.exe' } finally { Remove-Item -LiteralPath $d -Recurse -Force }
}
Check 'fast startup noticed' { (Ids @{ 'boot.lastType' = 1 }) -contains 'fast-startup' -and (Ids @{ 'boot.lastType' = 0 }).Count -eq 0 }
# sensors and session
Check 'sensor line' { $s = ConvertFrom-NvidiaSample '79, 99, 88.5, 4100, 8188, 0x0000000000000020'; $s.TempC -eq 79 -and $s.Thermal -and -not $s.PowerBrake }
Check 'idle bit is not thermal' { -not (ConvertFrom-NvidiaSample '44, 0, 15, 0, 8188, 0x0000000000000001').Thermal }
Check 'missing temperature is unknown, not zero' { $s = ConvertFrom-NvidiaSample '[N/A], 1, 2, 3, 4, 0x0'; $s -and $null -eq $s.TempC -and $s.VramTotalMB -eq 4 }
Check 'broken sensor line' { $null -eq (ConvertFrom-NvidiaSample 'error') }
$ad = @([pscustomobject]@{ Name = 'Big'; Luid = 'luid_0x00000000_0x0000aaaa'; DedicatedMB = 8000 }, [pscustomobject]@{ Name = 'Small'; Luid = 'luid_0x00000000_0x0000bbbb'; DedicatedMB = 512 })
function Eng($pidNo, $luid, $eng, $u) { [pscustomobject]@{ Name = "pid_${pidNo}_luid_0x00000000_0x0000${luid}_phys_0_eng_${eng}_engtype_3D"; UtilizationPercentage = $u } }
$mem = @([pscustomobject]@{ Name = 'luid_0x00000000_0x0000AAAA_phys_0'; DedicatedUsage = 4000MB })
Check 'Windows counters: programs added, busiest engine used' { $s = ConvertFrom-WindowsSample $ad @((Eng 1 'AAAA' 0 40), (Eng 2 'AAAA' 0 30), (Eng 1 'AAAA' 1 20), (Eng 1 'BBBB' 0 5)) $mem; $s.Adapter -eq 'Big' -and $s.Util -eq 70 -and $s.VramUsedMB -eq 4000 -and $null -eq $s.TempC }
Check 'shared-memory chip has no video-memory figure' { $s = ConvertFrom-WindowsSample $ad @(Eng 1 'BBBB' 0 90) $mem; $s.Adapter -eq 'Small' -and $null -eq $s.VramTotalMB }
Check 'no counters, no sample' { $null -eq (ConvertFrom-WindowsSample $ad @() @()) }
Check 'unmeasured heat is stated' { $r = Get-SessionSummary @(1..12 | ForEach-Object { [pscustomobject]@{ Adapter = 'x'; TempC = $null; Util = 99; VramUsedMB = $null; VramTotalMB = $null; Thermal = $null; PowerBrake = $null; FreeRamGB = 8 } }); $null -eq $r.ThermalPercent -and $r.NotMeasured -contains 'heat limiting' -and $r.Advice[0] -match 'could be measured' }
$cases = @{ 'c0000374' = 'heap-corruption'; 'c000007b' = 'wrong-architecture'; 'c0000006' = 'read-from-disk-failed'; 'e0434352' = 'dotnet-exception'; 'c0000142' = 'dll-init-failed' }
foreach ($k in $cases.Keys) { Check "code $k" { (Ids @{ 'crash.code' = $k }) -contains $cases[$k] } }
$mods = @{ 'd3d12core.dll' = 'directx-crash'; 'nvngx_dlss.dll' = 'upscaler-crash'; 'xaudio2_9.dll' = 'audio-crash'; 'dinput8.dll' = 'mod-loader-crash' }
foreach ($k in $mods.Keys) { Check "module $k" { (Ids @{ 'crash.module' = $k }) -contains $mods[$k] } }
Check 'no page file' { (Ids @{ 'memory.pageFileMB' = 0 }) -contains 'no-page-file' -and -not ((Ids @{ 'memory.pageFileMB' = $null }) -contains 'no-page-file') }
function Smp($util, $hot) { [pscustomobject]@{ TempC = 80; Util = $util; VramUsedMB = 4000; VramTotalMB = 8000; Thermal = $hot; PowerBrake = $false; FreeRamGB = 8 } }
Check 'heat advice' { $r = Get-SessionSummary @(1..12 | ForEach-Object { Smp 99 $true }); $r.ThermalPercent -eq 100 -and $r.Advice[0] -match 'heat' }
Check 'one busy sample gives no all-clear' { $r = Get-SessionSummary (@(Smp 99 $false) + @(1..11 | ForEach-Object { Smp 0 $false })); $r.Advice.Count -eq 1 -and $r.Advice[0] -match 'Too little' }
Check 'steady load gives all-clear' { (Get-SessionSummary @(1..12 | ForEach-Object { Smp 99 $false })).Advice[0] -match '^No limit' }
Check 'winget up to date is success' { (Test-WingetCurrent -1978335189) -and -not (Test-WingetCurrent 1) }
Check 'idle session gives no all-clear' { (Get-SessionSummary @((Smp 0 $false), (Smp 0 $false), (Smp 0 $false))).Advice[0] -match 'never busy' }
# what changed
$t = [datetime]'2026-01-10T12:00:00'
Check 'change before first crash' { $r = @(Get-ChangesBeforeCrash @([pscustomobject]@{ Time = $t.AddHours(9) }, [pscustomobject]@{ Time = $t }) @([pscustomobject]@{ Time = $t.AddHours(-5); Type = 'Driver'; What = 'd' }, [pscustomobject]@{ Time = $t.AddHours(1); Type = 'x'; What = 'late' })); $r.Count -eq 1 -and $r[0].HoursBefore -eq 5 }
Check 'AI refuses cloud models' { Throws { Get-AiExplanation @() 'some:cloud' } }

Write-Host "$script:Pass passed, $script:Fail failed"
if ($script:Fail) { exit 1 }
