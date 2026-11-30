# Fixes: every fix has a preview. Settings changes are journaled BEFORE they happen, then verified.
$script:GpuKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'

function Get-FixInfo([string]$Id, $Evidence) {
    $t = $null; $undo = $false; $p = @('Opens a Windows page or tool. Changes nothing by itself.')
    switch ($Id) {
        'gpu-high-performance' { $t = 'Use the fast graphics card for this game'; $undo = $true; $p = @($Evidence.Exes | ForEach-Object { "Set 'High performance' GPU for $_" }) }
        'install-vcredist' { $t = 'Install the Microsoft Visual C++ runtime'; $p = @('Runs: winget install Microsoft.VCRedist.2015+.x64', 'Not undoable here; remove it in Settings > Apps.') }
        'open-windows-update' { $t = 'Open Windows Update' }
        'open-device-manager' { $t = 'Open Device Manager' }
        'open-storage' { $t = 'Open Storage settings' }
        'open-memory-test' { $t = 'Open Windows Memory Diagnostic'; $p = @('Opens the tool. It asks before restarting; save your work first.') }
        default { throw "Unknown fix: $Id" }
    }
    [pscustomobject]@{ Title = $t; Undo = $undo; Preview = $p }
}

# 0x8A15002B: installed, and no newer version is available.
function Test-WingetCurrent([int]$Code) { $Code -eq -1978335189 }

function Merge-GpuPreference([string]$Old) {
    $keep = @($Old -split ';' | Where-Object { $_ -and $_ -notmatch '^\s*GpuPreference=' })
    ((@($keep) + 'GpuPreference=2') -join ';') + ';'
}

# .NET registry calls keep names like "[Game]" literal.
function Get-SubKeyName([string]$Key) {
    if ($Key -notlike 'HKCU:\*') { throw "Only current-user settings can be changed: $Key" }
    $Key.Substring(6)
}
function Get-RegValue([string]$Key, [string]$Name) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-SubKeyName $Key))
    if (-not $k) { return [pscustomobject]@{ Exists = $false; Value = $null } }
    try { $v = $k.GetValue($Name, $null) } finally { $k.Close() }
    if ($null -eq $v) { return [pscustomobject]@{ Exists = $false; Value = $null } }
    [pscustomobject]@{ Exists = $true; Value = [string]$v }
}
function Set-RegValue([string]$Key, [string]$Name, $Value) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-SubKeyName $Key))
    try { if ($null -eq $Value) { $k.DeleteValue($Name, $false) } else { $k.SetValue($Name, [string]$Value, [Microsoft.Win32.RegistryValueKind]::String) } } finally { $k.Close() }
}

function Invoke-Fix([string]$Id, $Evidence, [string]$Journal, [string]$Key = $script:GpuKey) {
    $info = Get-FixInfo $Id $Evidence
    switch ($Id) {
        'gpu-high-performance' {
            $changes = @(foreach ($exe in $Evidence.Exes) {
                    $old = Get-RegValue $Key $exe
                    [pscustomobject]@{ Key = $Key; Name = $exe; Old = $old.Value; New = (Merge-GpuPreference $old.Value) }
                })
            if (-not $changes.Count) { throw 'No game program found to change.' }
            [void](New-Item -ItemType Directory -Force -Path $Journal)
            $file = Join-Path $Journal ('{0}-{1}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmssfff'), $Id)
            [pscustomobject]@{ Version = 1; Fix = $Id; Time = (Get-Date).ToString('s'); Undone = $false; Changes = $changes } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding UTF8 -ErrorAction Stop
            foreach ($c in $changes) { Set-RegValue $c.Key $c.Name $c.New }
            foreach ($c in $changes) { if ((Get-RegValue $c.Key $c.Name).Value -cne $c.New) { throw "Could not verify $($c.Name). Use Undo." } }
            return 'Done and verified. Restart the game.'
        }
        'install-vcredist' {
            if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget is not available on this PC.' }
            & winget install --id 'Microsoft.VCRedist.2015+.x64' -e --source winget --accept-source-agreements --accept-package-agreements | Out-Host
            if (Test-WingetCurrent $LASTEXITCODE) { return 'Already installed and up to date.' }
            if ($LASTEXITCODE -ne 0) { throw "winget ended with code $LASTEXITCODE; the install is not confirmed." }
            return 'Installed.'
        }
        'open-windows-update' { Start-Process 'ms-settings:windowsupdate' }
        'open-device-manager' { Start-Process 'devmgmt.msc' }
        'open-storage' { Start-Process 'ms-settings:storagesense' }
        'open-memory-test' { Start-Process 'mdsched.exe' }
    }
    "$($info.Title): opened."
}

# Undoes the newest change. Refuses if the setting was changed again since, so nothing newer is lost.
function Undo-LastFix([string]$Journal, [string]$Key = $script:GpuKey) {
    foreach ($file in @(Get-ChildItem -LiteralPath $Journal -Filter '*.json' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $e = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($e.Undone) { continue }
        foreach ($c in @($e.Changes)) {
            if ($c.Key -ne $Key) { throw 'Journal names an unexpected registry key. Nothing was changed.' }
            $now = (Get-RegValue $c.Key $c.Name).Value
            if ($now -cne $c.New -and $now -cne $c.Old) { throw "Setting changed since the fix: $($c.Name). Nothing was undone." }
        }
        foreach ($c in @($e.Changes)) { Set-RegValue $c.Key $c.Name $c.Old }
        foreach ($c in @($e.Changes)) { if ((Get-RegValue $c.Key $c.Name).Value -cne $c.Old) { throw "Undo could not be verified for $($c.Name)." } }
        $e.Undone = $true
        $e | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file.FullName -Encoding UTF8 -ErrorAction Stop
        return "Undid '$($e.Fix)' from $($e.Time)."
    }
    'Nothing to undo.'
}
