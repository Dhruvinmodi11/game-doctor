# Gpu: one sample of the graphics card. NVIDIA uses nvidia-smi; any other card uses Windows counters.
# A value that a source cannot measure is $null, never zero.

if (-not ('GameDoctorDxgi' -as [type])) {
    Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public class GameDoctorAdapter { public string Name; public string Luid; public long DedicatedMB; public uint Vendor; }
public static class GameDoctorDxgi {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Desc1 {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
    public uint VendorId, DeviceId, SubSysId, Revision;
    public UIntPtr DedicatedVideo, DedicatedSystem, SharedSystem;
    public uint LuidLow; public int LuidHigh; public uint Flags; }
  [ComImport, Guid("770aae78-f26f-4dba-a829-253c83d1b387"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IFactory1 {
    void A(); void B(); void C(); void D(); void E(); void F(); void G(); void H(); void I();
    [PreserveSig] int EnumAdapters1(uint i, out IAdapter1 a); }
  [ComImport, Guid("29038f61-3839-4626-91fd-086879011a05"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IAdapter1 {
    void A(); void B(); void C(); void D(); void E(); void F(); void G();
    [PreserveSig] int GetDesc1(out Desc1 d); }
  [DllImport("dxgi.dll")] static extern int CreateDXGIFactory1(ref Guid id, out IFactory1 f);
  public static List<GameDoctorAdapter> List() {
    var r = new List<GameDoctorAdapter>(); Guid g = new Guid("770aae78-f26f-4dba-a829-253c83d1b387"); IFactory1 f;
    Marshal.ThrowExceptionForHR(CreateDXGIFactory1(ref g, out f));
    IAdapter1 a; for (uint i = 0; f.EnumAdapters1(i, out a) == 0; i++) {
      Desc1 d; if (a.GetDesc1(out d) == 0 && (d.Flags & 2) == 0)
        r.Add(new GameDoctorAdapter { Name = d.Description, Vendor = d.VendorId, DedicatedMB = (long)(d.DedicatedVideo.ToUInt64() / 1048576),
          Luid = String.Format("luid_0x{0:x8}_0x{1:x8}", d.LuidHigh, d.LuidLow) });
      Marshal.ReleaseComObject(a); }
    Marshal.ReleaseComObject(f); return r; } }
'@
}

function ConvertFrom-NvidiaSample([string]$Line) {
    $p = @($Line -split ',' | ForEach-Object { $_.Trim() })
    if ($p.Count -lt 6) { return $null }
    $n = New-Object object[] 5
    for ($i = 0; $i -lt 5; $i++) {
        $d = 0.0
        if ([double]::TryParse($p[$i], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { $n[$i] = $d }
    }
    if ($null -eq $n[1] -or $null -eq $n[3] -or -not $n[4]) { return $null }
    $thermal = $null; $brake = $null
    # 0x20 software thermal, 0x40 hardware thermal, 0x80 external power brake
    try { $mask = [Convert]::ToInt64($p[5], 16); $thermal = [bool]($mask -band 0x60); $brake = [bool]($mask -band 0x80) } catch { Write-Verbose 'No throttle data' }
    [pscustomobject]@{ Adapter = 'NVIDIA'; Source = 'nvidia-smi'; TempC = $n[0]; Util = $n[1]; Watts = $n[2]; VramUsedMB = $n[3]; VramTotalMB = $n[4]; Thermal = $thermal; PowerBrake = $brake }
}

# Adds up every program per engine, then takes the busiest engine.
function Get-AdapterLoad([object[]]$Engines) {
    $eng = @{}
    foreach ($e in $Engines) {
        if ([string]$e.Name -match '(luid_0x[0-9a-f]+_0x[0-9a-f]+)_phys_\d+_eng_\d+') { $k = $Matches[0].ToLower(); $eng[$k] = [double]$eng[$k] + [double]$e.UtilizationPercentage }
    }
    $load = @{}
    foreach ($k in $eng.Keys) { $l = ($k -split '_phys_')[0]; $load[$l] = [math]::Max([double]$load[$l], [math]::Min(100, $eng[$k])) }
    $load
}
function ConvertFrom-WindowsSample([object[]]$Adapters, [object[]]$Engines, [object[]]$Memory) {
    $load = Get-AdapterLoad $Engines
    $best = @($Adapters | Where-Object { $load.ContainsKey($_.Luid) } | Sort-Object @{ e = { $load[$_.Luid] } }, DedicatedMB -Descending)[0]
    if (-not $best) { return $null }
    # Small built-in chips share system RAM, so a video-memory percentage would mislead.
    $used = $null; $total = $null
    if ($best.DedicatedMB -ge 1500) {
        $m = @($Memory | Where-Object { ([string]$_.Name).ToLower().StartsWith($best.Luid + '_') })
        if ($m.Count) { $total = $best.DedicatedMB; $used = [double]($m | Measure-Object DedicatedUsage -Sum).Sum / 1MB }
    }
    [pscustomobject]@{ Adapter = $best.Name; Source = 'Windows'; TempC = $null; Util = $load[$best.Luid]; Watts = $null; VramUsedMB = $used; VramTotalMB = $total; Thermal = $null; PowerBrake = $null }
}

function Get-NvidiaSample {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) { return $null }
    $line = @(& nvidia-smi --query-gpu=temperature.gpu,utilization.gpu,power.draw,memory.used,memory.total,clocks_throttle_reasons.active --format=csv,noheader,nounits)[0]
    if ($LASTEXITCODE -ne 0) { return $null }
    ConvertFrom-NvidiaSample $line
}
function Get-WindowsGpuSample {
    $e = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop)
    $m = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction Stop)
    ConvertFrom-WindowsSample @([GameDoctorDxgi]::List()) $e $m
}
function Get-GpuSample([string]$Source = 'Auto') {
    if ($Source -ne 'Windows') { $s = Get-NvidiaSample; if ($s) { return $s } }
    Get-WindowsGpuSample
}

function Get-Extreme([object[]]$Items, [string]$Name, [switch]$Min) {
    $v = @($Items | ForEach-Object { $_.$Name } | Where-Object { $null -ne $_ })
    if (-not $v.Count) { return $null }
    $m = $v | Measure-Object -Maximum -Minimum
    if ($Min) { $m.Minimum } else { $m.Maximum }
}
function Get-TruePercent([object[]]$Items, [string]$Name) {
    $k = @($Items | Where-Object { $null -ne $_.$Name })
    if (-not $k.Count) { return $null }
    [math]::Round(100 * @($k | Where-Object { $_.$Name }).Count / $k.Count)
}
function Get-SessionSummary([object[]]$Samples) {
    $s = @($Samples | Where-Object { $_ })
    if ($s.Count -lt 3) { throw 'Too few samples to judge the session.' }
    $busy = @($s | Where-Object { $_.Util -ge 50 })
    $enough = $busy.Count -ge 10 -and $busy.Count -ge $s.Count * 0.2
    $thermal = Get-TruePercent $busy 'Thermal'
    $brake = Get-TruePercent $busy 'PowerBrake'
    $ram = Get-Extreme $s 'FreeRamGB' -Min
    $vram = Get-Extreme @($s | Where-Object { $_.VramTotalMB } | ForEach-Object { [pscustomobject]@{ P = 100 * $_.VramUsedMB / $_.VramTotalMB } }) 'P'
    if ($null -ne $vram) { $vram = [math]::Round($vram) }
    $a = @()
    if (-not $busy.Count) { $a += 'The graphics card was never busy, so this session cannot show gaming limits.' }
    elseif (-not $enough) { $a += 'Too little gaming load was recorded to judge heat or power limits.' }
    if ($enough -and $thermal -ge 10) { $a += 'The graphics card slowed down because of heat. Improve cooling or lower the frame cap.' }
    if ($enough -and $brake -ge 10) { $a += 'The graphics card hit an external power limit. Check the charger and power mode.' }
    if ($vram -ge 95) { $a += 'Video memory was nearly full. Lower textures one step, or close AI models.' }
    if ($null -ne $ram -and $ram -lt 1.5) { $a += 'RAM was nearly full. Close browsers or other heavy apps.' }
    if (-not $a.Count) { $a += 'No limit was seen in the values that could be measured.' }
    $miss = @()
    if ($null -eq (Get-Extreme $s 'TempC')) { $miss += 'temperature' }
    if ($busy.Count -and $null -eq $thermal) { $miss += 'heat limiting' }
    if ($busy.Count -and $null -eq $brake) { $miss += 'power limiting' }
    if ($null -eq $vram) { $miss += 'video memory' }
    [pscustomobject]@{
        Adapter = (@($s | Group-Object Adapter | Sort-Object Count -Descending)[0].Name); Samples = $s.Count; LoadedSamples = $busy.Count
        MaxTempC = (Get-Extreme $s 'TempC'); MaxVramPercent = $vram; ThermalPercent = $thermal; PowerBrakePercent = $brake
        MinFreeRamGB = $ram; Advice = $a; NotMeasured = $miss
    }
}

# Uses no hooks or overlay and never touches the game process. $State lets a window stop it and read the last sample.
function Watch-Session([int]$Minutes = 30, [int]$Every = 5, [string]$Source = 'Auto', [hashtable]$State = @{}) {
    $list = New-Object System.Collections.ArrayList
    $fails = 0
    $end = (Get-Date).AddMinutes($Minutes)
    while ((Get-Date) -lt $end -and -not $State.Stop) {
        $x = $null
        try { $x = Get-GpuSample $Source } catch { $State.Error = $_.Exception.Message }
        if ($x) {
            $fails = 0
            $x | Add-Member NoteProperty FreeRamGB ([math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB, 1)) -Force
            [void]$list.Add($x)
            $State.Last = $x
            $State.Count = $list.Count
            if (-not $State.Quiet) { Write-Progress -Activity 'Watching your session' -Status ('{0:n0}% GPU, {1} samples' -f $x.Util, $list.Count) }
        }
        else { $fails++; if ($fails -ge 5) { throw "No graphics card data is available. $($State.Error)" } }
        for ($i = 0; $i -lt $Every * 4 -and -not $State.Stop; $i++) { Start-Sleep -Milliseconds 250 }
    }
    if (-not $State.Quiet) { Write-Progress -Activity 'Watching your session' -Completed }
    Get-SessionSummary $list.ToArray()
}
