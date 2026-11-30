# Rules are data. A rule compares facts and may name a built-in fix; it can never run code.
$script:Ops = 'eq', 'ne', 'gt', 'ge', 'lt', 'le', 'in', 'match'
$script:AllowedFixes = 'gpu-high-performance', 'install-vcredist', 'open-windows-update', 'open-device-manager', 'open-storage', 'open-memory-test'

function Test-Rule($Rule) {
    $err = @()
    if ([string]$Rule.id -cnotmatch '^[a-z0-9-]{3,50}$') { $err += 'id must be lower-case letters, digits and dashes' }
    foreach ($k in 'title', 'why', 'advice') { if (-not $Rule.$k) { $err += "missing $k" } }
    if (@('cause', 'warning', 'info') -notcontains $Rule.kind) { $err += 'kind must be cause, warning or info' }
    if (-not @($Rule.when | Where-Object { $_ }).Count) { $err += 'needs at least one "when" condition' }
    $base = 0
    if (-not [int]::TryParse([string]$Rule.base, [ref]$base) -or $base -lt 1 -or $base -gt 95) { $err += 'base must be 1-95' }
    foreach ($c in @(@($Rule.when) + @($Rule.boost) | Where-Object { $_ })) {
        if ([string]$c.fact -notmatch '^[a-z]+\.[A-Za-z0-9]+$') { $err += "bad fact name '$($c.fact)'" }
        if ($script:Ops -notcontains $c.op) { $err += "bad op '$($c.op)'" }
        if ($c.op -eq 'match') { try { [void](New-Object regex ([string]$c.value)) } catch { $err += "bad pattern '$($c.value)'" } }
        if (@('gt', 'ge', 'lt', 'le') -contains $c.op -and $null -eq ($c.value -as [double])) { $err += "'$($c.op)' needs a number" }
    }
    foreach ($b in @($Rule.boost | Where-Object { $_ })) {
        $pts = 0
        if (-not [int]::TryParse([string]$b.points, [ref]$pts) -or [math]::Abs($pts) -gt 50) { $err += 'boost points must be -50 to 50' }
    }
    foreach ($x in @($Rule.fixes | Where-Object { $_ })) { if ($script:AllowedFixes -notcontains $x) { $err += "unknown fix '$x'" } }
    $err
}

function Import-Rules([string]$Folder) {
    $rules = @(); $problems = @(); $seen = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $Folder -Filter '*.json' | Sort-Object Name)) {
        try { $list = @((Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { $_ }) }
        catch { $problems += "$($file.Name): not valid JSON"; continue }
        foreach ($r in $list) {
            $e = @(Test-Rule $r)
            if ($seen[[string]$r.id]) { $e += 'duplicate id' }
            if ($e.Count) { $problems += "$($file.Name) [$($r.id)]: " + ($e -join '; ') } else { $seen[[string]$r.id] = $true; $rules += $r }
        }
    }
    [pscustomobject]@{ Rules = $rules; Problems = $problems }
}

# Unknown facts ($null) never match anything.
function Test-Condition($Cond, $Facts) {
    $v = $Facts[[string]$Cond.fact]
    if ($null -eq $v) { return $false }
    switch ([string]$Cond.op) {
        'eq' { return ($v -eq $Cond.value) }
        'ne' { return ($v -ne $Cond.value) }
        'gt' { return ([double]$v -gt [double]$Cond.value) }
        'ge' { return ([double]$v -ge [double]$Cond.value) }
        'lt' { return ([double]$v -lt [double]$Cond.value) }
        'le' { return ([double]$v -le [double]$Cond.value) }
        'in' { return (@($Cond.value) -contains $v) }
        'match' {
            # The time limit stops a badly written pattern from freezing the tool.
            $rx = New-Object regex ([string]$Cond.value), ([Text.RegularExpressions.RegexOptions]::IgnoreCase), ([TimeSpan]::FromMilliseconds(250))
            try { return $rx.IsMatch([string]$v) } catch { return $false }
        }
    }
    $false
}

# Score = how strongly the evidence points here. It is a ranking, not a probability.
function Get-Findings($Evidence, $Rules) {
    $facts = $Evidence.Facts
    $out = foreach ($r in $Rules) {
        $ok = $true
        foreach ($c in @($r.when)) { if (-not (Test-Condition $c $facts)) { $ok = $false; break } }
        if (-not $ok) { continue }
        $score = [int]$r.base
        $used = @(@($r.when) | ForEach-Object { $_.fact })
        foreach ($b in @($r.boost | Where-Object { $_ })) { if (Test-Condition $b $facts) { $score += [int]$b.points; $used += $b.fact } }
        $score = [math]::Min(95, [math]::Max(5, $score))
        $label = 'Possible'
        if ($score -ge 75) { $label = 'Strong evidence' } elseif ($score -lt 40) { $label = 'Weak hint' }
        $why = [string]$r.why
        foreach ($m in [regex]::Matches($why, '\{([a-z]+\.[A-Za-z0-9]+)\}')) { $why = $why.Replace($m.Value, (Get-SafeText ([string]$facts[$m.Groups[1].Value]) 120)) }
        [pscustomobject]@{
            Id = $r.id; Kind = $r.kind; Title = $r.title; Why = $why; Advice = $r.advice; Score = $score; Confidence = $label
            Evidence = @($used | Select-Object -Unique | ForEach-Object { "$_ = $(Get-SafeText ([string]$facts[$_]) 120)" })
            Fixes = @($r.fixes | Where-Object { $_ })
        }
    }
    $rank = @{ cause = 0; warning = 1; info = 2 }
    @($out | Sort-Object @{ e = { $rank[$_.Kind] } }, @{ e = { $_.Score }; Descending = $true })
}
