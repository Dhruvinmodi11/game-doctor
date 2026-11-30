# Core: failed-check tracking, privacy redaction, safe text.
$script:NotChecked = New-Object System.Collections.ArrayList

# Runs one collector. A failure is recorded as "not checked" - never as "no problem found".
function Invoke-Collector([string]$Name, [scriptblock]$Body) {
    try { return (& $Body) }
    catch {
        [void]$script:NotChecked.Add([pscustomobject]@{ Check = $Name; Reason = $_.Exception.Message })
        return $null
    }
}

# Strips control characters (terminal escapes) from text we did not write.
function Get-SafeText([string]$Text, [int]$Max = 400) {
    $t = [regex]::Replace([string]$Text, '[\x00-\x08\x0B-\x1F\x7F-\x9F]', '')
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) + '...' }
    $t
}

# Removes user and computer names so a report can be shared.
function Get-RedactedText([string]$Text) {
    $t = [regex]::Replace([string]$Text, '(?i)([a-z]:\\+Users\\+)[^\\"/:*?<>|\r\n]+', '${1}USER')
    foreach ($n in @($env:USERNAME, $env:COMPUTERNAME)) {
        if ($n -and $n.Length -ge 3) {
            $t = [regex]::Replace($t, '(?i)(?<![A-Za-z0-9])' + [regex]::Escape($n) + '(?![A-Za-z0-9])', 'REDACTED')
        }
    }
    $t
}

# Is $Path inside $Folder? Compares whole folder names ("Game" does not match "Game 2").
function Test-InFolder([string]$Path, [string]$Folder) {
    if (-not $Path -or -not $Folder) { return $false }
    $Path.StartsWith(($Folder.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)
}

# "No events" returns an empty list; any other failure throws, so it is reported as not checked.
function Get-Events([hashtable]$Filter, [int]$Max = 500) {
    try { @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $Max -ErrorAction Stop) }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { return @() }
        throw
    }
}
