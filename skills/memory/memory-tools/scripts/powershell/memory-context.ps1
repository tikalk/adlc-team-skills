#Requires -Version 7.0
<#
.SYNOPSIS
    Layer 3 retrieval engine (PowerShell twin of memory-context.sh): BM25
    stream 3, RRF fusion of three keyless streams, coverage-first L0/L1/L2
    packing into a fenced untrusted-memory brief (OKF v0.3 docs/memory store).
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$McRrfK = 60
$McL0Budget = 256
$McL1Budget = 500
$McFenceStart = '<!-- adlc:untrusted-memory:start -->'
$McFenceEnd = '<!-- adlc:untrusted-memory:end -->'

# ---------------------------------------------------------------------------
# CLI dispatch (mirror of the bash dispatcher, appended after all functions)
# ---------------------------------------------------------------------------
function Invoke-McCli {
    if ($args.Count -eq 0) {
        [Console]::Error.WriteLine('usage: memory-context.ps1 [--cwd <dir>] [--family adr|pdr|chdr|cdr] [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>] [--sync-graph] [--budget <bytes>] [--json]')
        exit 2
    }
    switch ($args[0]) {
        'bm25' {
            if ($args.Count -lt 3) {
                [Console]::Error.WriteLine('usage: memory-context.ps1 bm25 <query> <index.tsv>')
                exit 2
            }
            Get-McBm25 -Query $args[1] -IndexFile $args[2]
            exit 0
        }
        default {
            [Console]::Error.WriteLine('usage: memory-context.ps1 [--cwd <dir>] [--family adr|pdr|chdr|cdr] [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>] [--sync-graph] [--budget <bytes>] [--json]')
            exit 2
        }
    }
}

# ---------------------------------------------------------------------------
# Task 1 — Get-McBm25: BM25 (k1=1.5, b=0.75) over a prebuilt id<TAB>text TSV.
# Tokenize on [a-z0-9_] after lowercasing. Output: id<TAB>score descending.
# Deterministic: ties broken by first appearance order.
# ---------------------------------------------------------------------------
function Get-McBm25 {
    param([string]$Query, [string]$IndexFile)
    if (-not (Test-Path -LiteralPath $IndexFile -PathType Leaf)) { return }

    $k1 = 1.5
    $b = 0.75
    $docs = @()   # ordered list of @{ id; tf = hashtable; len }
    $df = @{}     # term -> document frequency
    $dfOrder = [System.Collections.Generic.List[string]]::new()

    foreach ($rawLine in [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $IndexFile).Path, [System.Text.Encoding]::UTF8)) {
        $line = $rawLine.TrimEnd("`r")
        $pos = $line.IndexOf("`t")
        if ($pos -lt 0) { $id = $line; $text = '' } else { $id = $line.Substring(0, $pos); $text = $line.Substring($pos + 1) }
        if (-not $id) { continue }
        $tokens = Get-McTokens -Text $text
        $tf = @{}
        foreach ($t in $tokens) {
            if ($tf.ContainsKey($t)) { $tf[$t]++ } else { $tf[$t] = 1 }
        }
        foreach ($t in $tf.Keys) {
            if (-not $df.ContainsKey($t)) { $df[$t] = 0; [void]$dfOrder.Add($t) }
            $df[$t]++
        }
        $docs += ,@{ id = $id; tf = $tf; len = $tokens.Count }
    }

    $N = $docs.Count
    if ($N -eq 0) { return }
    $totalLen = 0.0
    foreach ($d in $docs) { $totalLen += $d.len }
    $avgLen = if ($totalLen -gt 0) { $totalLen / $N } else { 0.0 }

    $scores = @{}
    foreach ($qt in (Get-McTokens -Text $Query)) {
        if (-not $df.ContainsKey($qt)) { continue }
        $idf = [Math]::Log((($N - $df[$qt] + 0.5) / ($df[$qt] + 0.5)) + 1)
        for ($di = 0; $di -lt $N; $di++) {
            $d = $docs[$di]
            if (-not $d.tf.ContainsKey($qt)) { continue }
            $f = [double]$d.tf[$qt]
            $denom = $f + $k1 * (1 - $b + $b * ($d.len / $avgLen))
            $termScore = $idf * (($f * ($k1 + 1)) / $denom)
            if ($scores.ContainsKey($d.id)) { $scores[$d.id] += $termScore } else { $scores[$d.id] = $termScore }
        }
    }

    # Deterministic output: sort by score descending, ties keep doc order
    $ranked = [System.Collections.Generic.List[object]]::new()
    for ($di = 0; $di -lt $N; $di++) {
        $d = $docs[$di]
        if (-not $scores.ContainsKey($d.id) -or $scores[$d.id] -le 0) { continue }
        $s = [double]$scores[$d.id]
        $pos = $ranked.Count
        for ($i = $ranked.Count - 1; $i -ge 0; $i--) {
            $rs = [double]$ranked[$i].score
            if ($rs -gt $s) { $pos = $i + 1; break }
            if ($rs -eq $s) { $pos = $i + 1; break }
            $pos = $i
        }
        $ranked.Insert($pos, @{ id = $d.id; score = $s })
    }
    foreach ($r in $ranked) {
        [Console]::WriteLine(("{0}`t{1:F6}" -f $r.id, $r.score))
    }
}

# Tokenize on alphanumerics + underscore, lowercased (mawk-compatible [[:alnum:]_]).
function Get-McTokens {
    param([string]$Text)
    $out = [System.Collections.Generic.List[string]]::new()
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $Text.ToCharArray()) {
        if ([char]::IsLetterOrDigit($ch) -or $ch -eq '_') {
            [void]$sb.Append([char]::ToLowerInvariant($ch))
        } elseif ($sb.Length -gt 0) {
            $out.Add($sb.ToString())
            [void]$sb.Clear()
        }
    }
    if ($sb.Length -gt 0) { $out.Add($sb.ToString()) }
    return ,$out
}
Invoke-McCli @args
