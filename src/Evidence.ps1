# Evidence: read-only collectors. Each fact is a value, or $null when it could not be checked.

if (-not ('GameDoctorNative' -as [type])) {
    Add-Type @'
using System.Runtime.InteropServices;
public static class GameDoctorNative { [DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint f); }
'@
}

# Event fields are read by position, so this works in every Windows language.
function ConvertFrom-CrashEvent($Event) {
    $p = @($Event.Properties | ForEach-Object { [string]$_.Value })
    if ($p.Count -lt 11) { return $null }
    [pscustomobject]@{ Time = $Event.TimeCreated; App = $p[0]; Module = $p[3]; Code = ($p[6].ToLower() -replace '^0x', ''); AppPath = $p[10] }
}

function Get-GameExes([string]$Folder) {
    $skip = 'setup|unins|crash|report|redist|dxwebsetup|helper|benchmark|editor'
    $all = @(Get-ChildItem -LiteralPath $Folder -Recurse -Depth 6 -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -eq '.exe' -and $_.Length -gt 5MB -and $_.Name -notmatch $skip } |
        Sort-Object Length -Descending)
    # Small tools next to a big game program are not the game.
    @($all | Where-Object { $_.Length -ge $all[0].Length * 0.1 } | Select-Object -First 5)
}

# Protected games hide their path, so those are matched by program name.
function Test-GameProcess($Process, [string]$Folder, [string[]]$ExeNames) {
    if ($Process.Path) { return (Test-InFolder $Process.Path $Folder) }
    $ExeNames -contains "$($Process.Name).exe"
}

function Get-InstalledGames {
    $out = @()
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if ($steam) {
        $roots = @($steam -replace '/', '\')
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '"path"\s+"([^"]+)"')) { $roots += ($m.Groups[1].Value -replace '\\\\', '\') }
        }
        foreach ($r in $roots) {
            foreach ($f in @(Get-ChildItem -LiteralPath "$r\steamapps" -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue)) {
                $raw = Get-Content -LiteralPath $f.FullName -Raw
                $n = [regex]::Match($raw, '"name"\s+"([^"]+)"').Groups[1].Value
                $d = [regex]::Match($raw, '"installdir"\s+"([^"]+)"').Groups[1].Value
                $path = "$r\steamapps\common\$d"
                if ($d -and $n -notmatch 'Redistributables' -and (Test-Path -LiteralPath $path)) { $out += [pscustomobject]@{ Name = $n; Path = $path; Source = 'Steam' } }
            }
        }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests" -Filter '*.item' -ErrorAction SilentlyContinue)) {
        try {
            $j = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
            if ($j.InstallLocation -and (Test-Path -LiteralPath $j.InstallLocation)) { $out += [pscustomobject]@{ Name = $j.DisplayName; Path = ($j.InstallLocation -replace '/', '\'); Source = 'Epic' } }
        } catch { Write-Verbose "Skipped $($f.Name)" }
    }
    @($out | Sort-Object Name, Path -Unique)
}

# One NVIDIA sample, or $null when nvidia-smi is missing or does not answer normally.
function ConvertFrom-NvidiaSample([string]$Line) {
    $p = @($Line -split ',' | ForEach-Object { $_.Trim() })
    if ($p.Count -lt 6) { return $null }
    $n = @()
    foreach ($x in $p[0..4]) { $d = 0.0; if (-not [double]::TryParse($x, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }; $n += $d }
    $mask = 0; try { $mask = [Convert]::ToInt64($p[5], 16) } catch { return $null }
    # 0x08 hw slowdown, 0x20 software thermal, 0x40 hardware thermal, 0x80 power brake
    [pscustomobject]@{ TempC = $n[0]; Util = $n[1]; Watts = $n[2]; VramUsedMB = $n[3]; VramTotalMB = $n[4]; Thermal = [bool]($mask -band 0x60); PowerBrake = [bool]($mask -band 0x80) }
}
function Get-NvidiaSample {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) { return $null }
    $line = @(& nvidia-smi --query-gpu=temperature.gpu,utilization.gpu,power.draw,memory.used,memory.total,clocks_throttle_reasons.active --format=csv,noheader,nounits)[0]
    if ($LASTEXITCODE -ne 0) { return $null }
    ConvertFrom-NvidiaSample $line
}

function Get-Evidence([string]$GamePath, [int]$Days = 7) {
    $script:NotChecked.Clear()
    $since = (Get-Date).AddDays(-$Days)
    $f = @{}
    $crashes = @(); $exes = @()
    if ($GamePath) { $exes = @(Get-GameExes $GamePath); $f['game.exeCount'] = $exes.Count }

    # ---- this game's crashes and hangs
    $all = Invoke-Collector 'Crash history' { , @(Get-Events @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } | ForEach-Object { ConvertFrom-CrashEvent $_ }) }
    if ($null -ne $all -and $GamePath) {
        $crashes = @($all | Where-Object { $_ -and (Test-InFolder $_.AppPath $GamePath) } | Sort-Object Time -Descending)
        $f['crash.count'] = $crashes.Count
        if ($crashes.Count) {
            $f['crash.code'] = $crashes[0].Code
            $f['crash.module'] = $crashes[0].Module.ToLower()
            $f['crash.hoursAgo'] = [math]::Round(((Get-Date) - $crashes[0].Time).TotalHours, 1)
            $f['crash.sameModuleCount'] = @($crashes | Where-Object { $_.Module -eq $crashes[0].Module }).Count
        }
    }
    if ($exes.Count) {
        $names = @($exes | ForEach-Object { $_.Name })
        $f['hang.count'] = Invoke-Collector 'Hang history' { @(Get-Events @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002; StartTime = $since } | Where-Object { $names -contains [string]$_.Properties[0].Value }).Count }
    }

    # ---- system faults
    # Some newer NVIDIA drivers log resets as nvlddmkm 153 instead of Display 4101.
    $f['gpu.resetCount'] = Invoke-Collector 'Graphics driver resets' {
        $n = @(Get-Events @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $since }).Count
        if (Get-WinEvent -ListProvider nvlddmkm -ErrorAction SilentlyContinue) { $n += @(Get-Events @{ LogName = 'System'; ProviderName = 'nvlddmkm'; Id = 153; StartTime = $since }).Count }
        $n
    }
    $f['hw.errorCount'] = Invoke-Collector 'Hardware errors' { @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2, 3; StartTime = $since }).Count }
    $f['power.hardOffCount'] = Invoke-Collector 'Unexpected shutdowns' { @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since }).Count }
    $f['memory.exhaustedCount'] = Invoke-Collector 'Out-of-memory events' { @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004; StartTime = $since }).Count }
    $f['disk.errorCount'] = Invoke-Collector 'Disk errors' { @(Get-Events @{ LogName = 'System'; ProviderName = 'disk'; Id = 7, 11, 51; StartTime = $since }).Count }

    # ---- current state
    $os = Invoke-Collector 'Memory' { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop }
    if ($os) {
        $f['memory.freeGB'] = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $f['memory.commitPercent'] = [math]::Round(100 * (1 - $os.FreeVirtualMemory / $os.TotalVirtualMemorySize))
    }
    $gpus = Invoke-Collector 'Graphics adapters' { , @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { $_.PNPDeviceID -like 'PCI\*' }) }
    if ($null -ne $gpus) {
        $f['gpu.count'] = $gpus.Count
        $f['gpu.problemCount'] = @($gpus | Where-Object { $_.ConfigManagerErrorCode -ne 0 }).Count
        $f['gpu.names'] = (@($gpus | ForEach-Object { $_.Name }) -join ', ')
        if ($exes.Count) {
            $f['gpu.unpinned'] = [bool]($gpus.Count -gt 1 -and @($exes | Where-Object { (Get-RegValue $script:GpuKey $_.FullName).Value -notmatch 'GpuPreference=2' }).Count)
        }
    }
    $nv = Invoke-Collector 'NVIDIA sensors' { Get-NvidiaSample }
    if ($nv) { $f['gpu.tempC'] = $nv.TempC; $f['gpu.vramPercent'] = [math]::Round(100 * $nv.VramUsedMB / $nv.VramTotalMB); $f['gpu.thermalNow'] = $nv.Thermal }
    $ai = @(Get-Process -Name 'llama-server', 'ollama_llama_server', 'ollama runner', 'jan-llama-worker', 'LM Studio' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique)
    $f['ai.modelProcesses'] = $ai.Count
    $f['ai.names'] = $ai -join ', '
    $f['vc.x64Minor'] = Invoke-Collector 'Visual C++ runtime' {
        $v = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' -ErrorAction SilentlyContinue
        if ($v -and $v.Installed -eq 1) { [int]$v.Minor } else { 0 }
    }
    $f['cpu.avx2'] = [GameDoctorNative]::IsProcessorFeaturePresent(40)
    $f['cpu.avx512'] = [GameDoctorNative]::IsProcessorFeaturePresent(41)
    $f['cpu.name'] = Invoke-Collector 'Processor' { [string](Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1).Name }
    $f['boot.testSigning'] = Invoke-Collector 'Boot options' { [bool]((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -ErrorAction Stop).SystemStartOptions -match 'TESTSIGNING') }
    # Boot type 0 = full start, 1 = Fast Startup, 2 = resume from hibernation.
    $f['boot.lastType'] = Invoke-Collector 'Last boot type' { $b = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Boot'; Id = 27 } 1); if ($b.Count) { [int]$b[0].Properties[0].Value } }
    $f['restart.pending'] = Invoke-Collector 'Pending restart' {
        [bool]((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
    }
    $f['power.onBattery'] = Invoke-Collector 'Power source' {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        [string][Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline'
    }
    if ($GamePath) {
        $f['game.freeGB'] = Invoke-Collector 'Disk space' { [math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($GamePath))).AvailableFreeSpace / 1GB, 1) }
        $f['game.hasAntiCheat'] = [bool]@(Get-ChildItem -LiteralPath $GamePath -Recurse -Depth 3 -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(EasyAntiCheat|BattlEye|BEService|start_protected_game)' } | Select-Object -First 1).Count
        $f['game.running'] = [bool]@(Get-Process -ErrorAction SilentlyContinue | Where-Object { Test-GameProcess $_ $GamePath @($exes | ForEach-Object { $_.Name }) }).Count
    }
    $ov = @(Get-Process -Name RTSS, MSIAfterburner, obs64, Overwolf, CapFrameX -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique)
    $f['overlay.count'] = $ov.Count
    $f['overlay.names'] = $ov -join ', '

    [pscustomobject]@{ GamePath = $GamePath; Days = $Days; Facts = $f; Crashes = $crashes; Exes = @($exes | ForEach-Object { $_.FullName }); NotChecked = @($script:NotChecked) }
}
