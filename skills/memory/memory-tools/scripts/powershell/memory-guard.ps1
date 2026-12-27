#Requires -Version 7.0
<#
.SYNOPSIS
    Layer 5 pre-tool-use deterministic policy evaluator (PowerShell twin of
    memory-guard.sh). Pure PowerShell; zero Python; zero skills -> adlc-cli
    coupling.

.DESCRIPTION
    Evaluates a mutating tool call against the compiled policy bundle
    (docs/adlc/memory/policies/memory-guard.yml, Contract 3) BEFORE execution.

    Matcher core (dot-sourcable; -SourceOnly suppresses CLI dispatch):
      Mg-GlobMatch <value> <glob>      -> $true/$false; braces {a,b} expand
      Mg-Match -CallJson <json> -BundlePath <yml> -> one-line JSON verdict:
        {"decision":"deny|allow|warn","reason":"...","record":"..."}
      Precedence across matching clauses: allow > warn > deny.

    CLI (Task 3):
      memory-guard.ps1 -Check [-Bundle <yml>] [-Audit <jsonl>]
        stdin: {"tool":"write|edit|bash","path":"...","command":"..."}
        stdout: exactly one verdict line. Exit: 0 allow, 1 deny, 2 infra error.
      Failure modes: corrupt/missing bundle or crash => deny when ADLC_RUN_ID
      is set (unattended, fail-closed); warn with loud stderr + audit line
      when attended (fail-open).
#>

param(
    [switch]$Check,
    [string]$Bundle,
    [string]$Audit,
    [switch]$SourceOnly
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Brace-glob matcher (parity with bash mg_globmatch)
# ---------------------------------------------------------------------------

function Expand-MgBraces {
    param([string]$Glob)
    $depth = 0; $open = -1
    for ($i = 0; $i -lt $Glob.Length; $i++) {
        $ch = $Glob[$i]
        if ($ch -eq '{') {
            if ($depth -eq 0) { $open = $i }
            $depth++
        } elseif ($ch -eq '}') {
            if ($depth -gt 0) {
                $depth--
                if ($depth -eq 0) {
                    $pre = $Glob.Substring(0, $open)
                    $body = $Glob.Substring($open + 1, $i - $open - 1)
                    $post = $Glob.Substring($i + 1)
                    foreach ($alt in ($body -split ',')) {
                        Expand-MgBraces -Glob ($pre + $alt + $post)
                    }
                    return
                }
            }
        }
    }
    Write-Output $Glob
}

function Convert-MgGlobToRegex {
    param([string]$Glob)
    $out = [System.Text.StringBuilder]::new()
    $i = 0
    while ($i -lt $Glob.Length) {
        $ch = $Glob[$i]
        if ($ch -eq '*') {
            if (($i + 1 -lt $Glob.Length) -and ($Glob[$i + 1] -eq '*')) {
                $i += 2
                if (($i -lt $Glob.Length) -and ($Glob[$i] -eq '/')) { $i += 1 }
                [void]$out.Append('.*')
            } else {
                $i += 1
                [void]$out.Append('[^/]*')
            }
            continue
        }
        if ($ch -eq '?') {
            [void]$out.Append('[^/]')
        } elseif ($ch -in @('\', '^', '$', '.', '+', '(', ')', '[', ']', '|')) {
            [void]$out.Append('\').Append($ch)
        } else {
            [void]$out.Append($ch)
        }
        $i++
    }
    return $out.ToString()
}

function Mg-GlobMatch {
    param([string]$Value, [string]$Glob)
    foreach ($expansion in (Expand-MgBraces -Glob $Glob)) {
        $ere = Convert-MgGlobToRegex -Glob $expansion
        if ($Value -match ('^' + $ere + '$')) { return $true }
    }
    return $false
}

# ---------------------------------------------------------------------------
# Bundle parsing + verdict (parity with bash mg_match)
# ---------------------------------------------------------------------------

$MgKnownMatchKeys = @('path_glob', 'command_glob', 'tool', 'attended')

function ConvertFrom-MgBundle {
    # Returns a list of clauses: {Id, Action, Reason, Record, Match[]}
    param([string]$BundlePath)
    $clauses = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $BundlePath -PathType Leaf)) { return $clauses }
    $inClauses = $false
    $inMatch = $false
    $cur = $null
    foreach ($raw in (Get-Content -LiteralPath $BundlePath)) {
        $line = $raw.TrimEnd()
        if ($line -match '^#\s+skipped') { continue }
        if ($line -match '^\s*clauses:\s*\[\]\s*$') { continue }
        if ($line -match '^\s*clauses:\s*$') { $inClauses = $true; $inMatch = $false; $cur = $null; continue }
        if ($inClauses -and $line -match '^[^\s#]') {
            # Section ends: flush the last in-flight clause, then stop.
            if ($null -ne $cur) { $clauses.Add($cur); $cur = $null }
            $inClauses = $false
        }
        if (-not $inClauses) { continue }
        $trimmed = $line.Trim()
        if (-not $trimmed) { continue }
        if ($trimmed -match '^-\s+id:\s*(.*)$') {
            if ($null -ne $cur) { $clauses.Add($cur) }
            $id = $Matches[1].Trim().Trim('"')
            $cur = [pscustomobject]@{ Id = $id; Action = ''; Reason = ''; Record = ''; Match = [System.Collections.Generic.List[string]]::new() }
            $inMatch = $false
            continue
        }
        if ($null -eq $cur) { continue }
        if ($trimmed -match '^match:\s*$') { $inMatch = $true; continue }
        if ($trimmed -match '^action:\s*(.*)$') { $cur.Action = $Matches[1].Trim().Trim('"'); $inMatch = $false; continue }
        if ($trimmed -match '^reason:\s*(.*)$') { $cur.Reason = $Matches[1].Trim().Trim('"'); $inMatch = $false; continue }
        if ($trimmed -match '^record:\s*(.*)$') { $cur.Record = $Matches[1].Trim().Trim('"'); $inMatch = $false; continue }
        if ($inMatch) {
            $cpos = $trimmed.IndexOf(':')
            if ($cpos -gt 0) {
                $k = $trimmed.Substring(0, $cpos).Trim()
                $v = $trimmed.Substring($cpos + 1).Trim().Trim('"')
                if ($k -in $MgKnownMatchKeys) {
                    $cur.Match.Add("$k=$v")
                    continue
                }
            }
            continue
        }
    }
    if ($null -ne $cur) { $clauses.Add($cur) }
    return $clauses
}

function ConvertFrom-MgJsonField {
    # Extract a top-level string/bool field from a flat JSON object (parity
    # with bash _mg_json_field; no ConvertFrom-Json to keep the hot path
    # identical across shells).
    param([string]$Json, [string]$Key)
    $pat = '"' + $Key + '"'
    $p = $Json.IndexOf($pat, [System.StringComparison]::Ordinal)
    if ($p -lt 0) { return '' }
    $i = $p + $pat.Length
    while (($i -lt $Json.Length) -and ($Json[$i] -in @(' ', "`t"))) { $i++ }
    if (($i -ge $Json.Length) -or ($Json[$i] -ne ':')) { return '' }
    $i++
    while (($i -lt $Json.Length) -and ($Json[$i] -in @(' ', "`t"))) { $i++ }
    if ($i -ge $Json.Length) { return '' }
    $ch = $Json[$i]
    if ($ch -eq '"') {
        $i++
        $sb = [System.Text.StringBuilder]::new()
        while ($i -lt $Json.Length) {
            $c = $Json[$i]
            if ($c -eq '\') {
                if ($i + 1 -lt $Json.Length) { [void]$sb.Append($Json[$i]).Append($Json[$i + 1]); $i += 2; continue }
                break
            }
            if ($c -eq '"') { break }
            [void]$sb.Append($c); $i++
        }
        return $sb.ToString()
    }
    $sb2 = [System.Text.StringBuilder]::new()
    while (($i -lt $Json.Length) -and ($Json[$i] -notin @(' ', "`t", ',', '}'))) {
        [void]$sb2.Append($Json[$i]); $i++
    }
    return $sb2.ToString()
}

function Mg-Match {
    param([string]$CallJson, [string]$BundlePath, [switch]$WithId)
    $tool = ConvertFrom-MgJsonField -Json $CallJson -Key 'tool'
    $path = ConvertFrom-MgJsonField -Json $CallJson -Key 'path'
    $command = ConvertFrom-MgJsonField -Json $CallJson -Key 'command'
    $attended = ConvertFrom-MgJsonField -Json $CallJson -Key 'attended'
    if (-not $attended) { $attended = 'true' }

    $bestDecision = 'allow'; $bestReason = ''; $bestRecord = ''
    $bestId = ''
    $rankBest = 0
    foreach ($clause in (ConvertFrom-MgBundle -BundlePath $BundlePath)) {
        if (-not $clause.Id) { continue }
        $ok = $true
        foreach ($kv in $clause.Match) {
            $eq = $kv.IndexOf('=')
            if ($eq -lt 1) { continue }
            $k = $kv.Substring(0, $eq)
            $v = $kv.Substring($eq + 1)
            switch ($k) {
                'path_glob' { if (-not (Mg-GlobMatch -Value $path -Glob $v)) { $ok = $false } }
                'command_glob' { if (-not (Mg-GlobMatch -Value $command -Glob $v)) { $ok = $false } }
                'tool' { if ($tool -notmatch ('^(' + ($v -replace '([\\\.\+\(\)\[\]\^\$])', '\$1') + ')$')) { $ok = $false } }
                'attended' { if ($attended -ne $v) { $ok = $false } }
            }
            if (-not $ok) { break }
        }
        if (-not $ok) { continue }
        $rank = switch ($clause.Action) {
            'allow' { 3 }
            'warn' { 2 }
            'deny' { 1 }
            default { 0 }
        }
        if ($rank -gt $rankBest) {
            $rankBest = $rank
            $bestDecision = $clause.Action
            $bestReason = $clause.Reason
            $bestRecord = $clause.Record
            $bestId = $clause.Id
        }
    }
    return (Mg-Verdict -Decision $bestDecision -Reason $bestReason -Record $bestRecord -Id $bestId -WithId:$WithId)
}

function Mg-Verdict {
    # Contract: all JSON emission via jq -n (bash) — the PowerShell twin uses
    # ConvertTo-Json -Compress (its jq equivalent); single line, same shape.
    # -WithId adds the winning clause id (replay only); the live guard
    # contract line stays {decision, reason, record}.
    param([string]$Decision, [string]$Reason, [string]$Record, [string]$Id = '', [switch]$WithId)
    if ($WithId) {
        $obj = [ordered]@{ decision = $Decision; reason = $Reason; record = $Record; id = $Id }
    } else {
        $obj = [ordered]@{ decision = $Decision; reason = $Reason; record = $Record }
    }
    return ($obj | ConvertTo-Json -Compress)
}

# ---------------------------------------------------------------------------
# CLI: -Check (parity with bash mg_cli_check)
# ---------------------------------------------------------------------------

function Write-MgAuditEntry {
    param(
        [string]$AuditPath, [string]$Decision, [string]$Reason,
        [string]$Record, [bool]$Unattended, [string]$Call, [string]$Stage
    )
    if (-not $AuditPath) { return }
    $ts = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $entry = [ordered]@{
        ts = $ts; decision = $Decision; reason = $Reason; record = $Record
        unattended = $Unattended; stage = $Stage
    }
    try { $entry.call = ($Call | ConvertFrom-Json) } catch { $entry.call = $null }
    Add-Content -LiteralPath $AuditPath -Value ($entry | ConvertTo-Json -Compress -Depth 4) -Encoding utf8NoBOM
}

function Invoke-MgCheck {
    param([string]$BundlePath, [string]$AuditPath)
    $isUnattended = [bool]$env:ADLC_RUN_ID
    $callJson = [Console]::In.ReadToEnd().Trim()

    $infraReason = 'memory-guard: policy bundle missing or corrupt'
    $crashReason = 'memory-guard: guard crashed evaluating the call'
    $bundleOk = ($BundlePath -and (Test-Path -LiteralPath $BundlePath -PathType Leaf) -and
        (Select-String -LiteralPath $BundlePath -Pattern '^version:' -Quiet))

    if (-not $bundleOk) {
        if ($isUnattended) {
            $reason = "$infraReason — fail-closed unattended (ADLC_RUN_ID=$env:ADLC_RUN_ID)"
            Write-Output (Mg-Verdict -Decision 'deny' -Reason $reason -Record '')
            Write-MgAuditEntry -AuditPath $AuditPath -Decision 'deny' -Reason $reason `
                -Record '' -Unattended $true -Call $callJson -Stage 'infra'
            exit 1
        }
        $reason = "$infraReason — fail-open attended"
        Write-Output (Mg-Verdict -Decision 'warn' -Reason $reason -Record '')
        Write-MgAuditEntry -AuditPath $AuditPath -Decision 'warn' -Reason $reason `
            -Record '' -Unattended $false -Call $callJson -Stage 'infra'
        [Console]::Error.WriteLine("memory-guard: WARNING $reason")
        exit 0
    }

    # CLI layer is authoritative for attendance (parity with bash).
    try {
        $obj = $callJson | ConvertFrom-Json
        $obj | Add-Member -NotePropertyName attended -NotePropertyValue (-not $isUnattended) -Force
        $callJson = $obj | ConvertTo-Json -Compress -Depth 8
    } catch {
        # Non-JSON stdin: leave as-is; Mg-Match extracts nothing -> defaults.
    }

    try {
        $verdict = Mg-Match -CallJson $callJson -BundlePath $BundlePath
    } catch {
        if ($isUnattended) {
            $reason = "$crashReason — fail-closed unattended"
            Write-Output (Mg-Verdict -Decision 'deny' -Reason $reason -Record '')
            Write-MgAuditEntry -AuditPath $AuditPath -Decision 'deny' -Reason $reason `
                -Record '' -Unattended $true -Call $callJson -Stage 'crash'
            exit 1
        }
        $reason = "$crashReason — fail-open attended"
        Write-Output (Mg-Verdict -Decision 'warn' -Reason $reason -Record '')
        Write-MgAuditEntry -AuditPath $AuditPath -Decision 'warn' -Reason $reason `
            -Record '' -Unattended $false -Call $callJson -Stage 'crash'
        [Console]::Error.WriteLine("memory-guard: WARNING $reason")
        exit 0
    }

    $v = $verdict | ConvertFrom-Json
    Write-Output $verdict
    if ($v.decision -in @('deny', 'warn')) {
        Write-MgAuditEntry -AuditPath $AuditPath -Decision $v.decision -Reason $v.reason `
            -Record $v.record -Unattended $isUnattended -Call $callJson -Stage 'match'
    }
    if ($v.decision -eq 'deny') { exit 1 }
    if ($v.decision -eq 'warn') {
        [Console]::Error.WriteLine("memory-guard: WARNING $($v.reason) (record: $($v.record))")
    }
    exit 0
}

if (-not $SourceOnly) {
    if (-not $Check) {
        [Console]::Error.WriteLine('usage: memory-guard.ps1 -Check [-Bundle <yml>] [-Audit <jsonl>] (stdin: call JSON)')
        exit 2
    }
    if (-not $Bundle) {
        # Resolve the bundle from the detected memory root (canonical
        # docs/memory → transition docs/adlc/memory → legacy .adlc/memory),
        # parity with memory-guard.sh's resolver-based default.
        $memRoot = $null
        foreach ($cand in @('docs/memory', 'docs/adlc/memory', '.adlc/memory')) {
            $p = Join-Path (Get-Location) (Join-Path $cand 'policies/memory-guard.yml')
            if (Test-Path $p) { $memRoot = $p; break }
        }
        if ($memRoot) { $Bundle = $memRoot } else { $Bundle = (Join-Path (Get-Location) 'docs/adlc/memory/policies/memory-guard.yml') }
    }
    if (-not $Audit) { $Audit = (Join-Path (Get-Location) '.adlc/policy-audit.jsonl') }
    Invoke-MgCheck -BundlePath $Bundle -AuditPath $Audit
}
