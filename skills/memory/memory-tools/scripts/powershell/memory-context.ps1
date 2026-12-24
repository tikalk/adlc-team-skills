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
# ---------------------------------------------------------------------------
# Task 3 — packer helpers (twin of mc_pack in bash)
# ---------------------------------------------------------------------------

function Get-McRecordFile {
    param([string]$MemRoot, [string]$Id)
    if (-not $MemRoot) { return $null }
    foreach ($fam in @('adr', 'pdr', 'chdr', 'cdr')) {
        $direct = Join-Path $MemRoot "$fam/$Id.md"
        if (Test-Path -LiteralPath $direct -PathType Leaf) { return $direct }
        $famDir = Join-Path $MemRoot $fam
        if (Test-Path -LiteralPath $famDir -PathType Container) {
            $hit = Get-ChildItem -LiteralPath $famDir -Recurse -Filter "$Id.md" -File -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
    }
    return $null
}

function Get-McUseWhen {
    param([string]$RecordFile)
    $inFm = $false
    $fmDone = $false
    foreach ($raw in [System.IO.File]::ReadLines($RecordFile, [System.Text.Encoding]::UTF8)) {
        $line = $raw.TrimEnd("`r")
        if (-not $fmDone -and $line -match '^---[ \t]*$') {
            if (-not $inFm) { $inFm = $true } else { $fmDone = $true }
            continue
        }
        if ($inFm -and -not $fmDone) { continue }
        if ($line -match '^[ \t]*use_when[ \t]*:[ \t]*(.*)$') { return $Matches[1].Trim() }
        if ($line -match '^[ \t]*-[ \t]+[Uu]se[ \t]+[Ww]hen[ \t]+(.*)$') { return $Matches[1].Trim() }
    }
    return ''
}

function Get-McProse {
    param([string]$RecordFile, [int]$Max = 500)
    $sb = [System.Text.StringBuilder]::new()
    $started = $false
    $inFm = $false
    $fmDone = $false
    foreach ($raw in [System.IO.File]::ReadLines($RecordFile, [System.Text.Encoding]::UTF8)) {
        $line = $raw.TrimEnd("`r").Trim()
        if (-not $fmDone -and $line -match '^---[ \t]*$') {
            if (-not $inFm) { $inFm = $true } else { $fmDone = $true }
            continue
        }
        if ($inFm -and -not $fmDone) { continue }
        if ($line.StartsWith('#')) { if ($started) { break } else { continue } }
        if ($line -eq '') { if ($started) { break } else { continue } }
        $started = $true
        if ($sb.Length -gt 0) { [void]$sb.Append(' ') }
        [void]$sb.Append($line)
        if ($sb.Length -ge $Max) { break }
    }
    $text = $sb.ToString()
    if ($text.Length -gt $Max) { $text = $text.Substring(0, $Max) }
    return $text
}

function Get-McUtf8Clamp {
    # Codepoint-safe byte clamp: cut at <= max UTF-8 bytes without splitting.
    param([string]$Text, [int]$MaxBytes)
    $enc = [System.Text.Encoding]::UTF8
    $bytes = $enc.GetBytes($Text)
    if ($bytes.Length -le $MaxBytes) { return $Text }
    $cut = $MaxBytes
    while ($cut -gt 0) {
        $b = $bytes[$cut]  # first excluded byte
        if (($b -band 0xC0) -eq 0x80) { $cut--; continue }
        break
    }
    return $enc.GetString($bytes, 0, $cut)
}

function Invoke-McPack {
    param([string]$FusedFile, [string]$MemRoot)
    $fenceStart = '<!-- adlc:untrusted-memory:start -->'
    $fenceEnd = '<!-- adlc:untrusted-memory:end -->'
    $fenceEscaped = '<!-- adlc:untrusted-memory:end-escaped -->'
    $budget = $McBudget
    $reserve = ($fenceStart.Length + $fenceEnd.Length + 80)

    $out = [System.Collections.Generic.List[string]]::new()
    $out.Add($fenceStart)
    $out.Add('## Governing records (L0 use_when)')
    $usedBytes = ($fenceStart.Length + '## Governing records (L0 use_when)'.Length + 2)

    $omitted = [System.Collections.Generic.List[string]]::new()
    $l0Ids = [System.Collections.Generic.List[string]]::new()

    $fusedLines = @()
    if (Test-Path -LiteralPath $FusedFile -PathType Leaf) {
        $fusedLines = [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $FusedFile).Path, [System.Text.Encoding]::UTF8) |
            ForEach-Object { $_.TrimEnd("`r") } | Where-Object { $_ -ne '' }
    }

    # Pass 1 (L0): cover all matches
    foreach ($line in $fusedLines) {
        $id = ($line -split "`t")[0]
        $rec = Get-McRecordFile -MemRoot $MemRoot -Id $id
        if (-not $rec) { $omitted.Add($id); continue }
        $uw = Get-McUseWhen -RecordFile $rec
        if (-not $uw) { $uw = $id }
        $uw = Get-McUtf8Clamp -Text $uw -MaxBytes $McL0Budget
        $l0Line = "- [$id] $uw"
        $l0Bytes = [System.Text.Encoding]::UTF8.GetByteCount($l0Line)
        if (($usedBytes + $l0Bytes + 1 + $reserve) -gt $budget) { $omitted.Add($id); continue }
        $out.Add($l0Line)
        $usedBytes += $l0Bytes + 1
        $l0Ids.Add($id)
    }

    # Pass 2 (L1): deepen top matches
    $out.Add('## Detail (L1)')
    foreach ($id in $l0Ids) {
        $rec = Get-McRecordFile -MemRoot $MemRoot -Id $id
        if (-not $rec) { continue }
        $prose = Get-McProse -RecordFile $rec -Max $McL1Budget
        if (-not $prose) { continue }
        $prose = Get-McUtf8Clamp -Text $prose -MaxBytes $McL1Budget
        $l1Line = "- [$id] $prose"
        $l1Bytes = [System.Text.Encoding]::UTF8.GetByteCount($l1Line)
        if (($usedBytes + $l1Bytes + 1 + $reserve) -gt $budget) { break }
        $out.Add($l1Line)
        $usedBytes += $l1Bytes + 1
    }

    # Pass 3 (L2): whole bodies only
    foreach ($id in $l0Ids) {
        $rec = Get-McRecordFile -MemRoot $MemRoot -Id $id
        if (-not $rec) { continue }
        $body = [System.IO.File]::ReadAllText($rec, [System.Text.Encoding]::UTF8).Replace($fenceEnd, $fenceEscaped)
        $bBytes = [System.Text.Encoding]::UTF8.GetByteCount($body)
        if (($usedBytes + $bBytes + 1 + $reserve) -gt $budget) { continue }
        $out.Add("### $id")
        $out.Add($body)
        $usedBytes += $bBytes + 1
    }

    # Omitted-pointer reserve
    $out.Add('## Omitted')
    foreach ($oid in $omitted) { $out.Add("- [[$oid]]") }
    $out.Add($fenceEnd)

    foreach ($l in $out) { [Console]::WriteLine($l) }
}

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
        'pack-file' {
            if ($args.Count -lt 2) {
                [Console]::Error.WriteLine('usage: memory-context.ps1 pack-file <fused.tsv> [--budget <bytes>]')
                exit 2
            }
            $script:McBudget = 4096
            $rest = @($args | Select-Object -Skip 2)
            for ($i = 0; $i -lt $rest.Count; $i++) {
                if ($rest[$i] -eq '--budget') {
                    $script:McBudget = [int]$rest[$i + 1]
                    $i++
                }
            }
            $memRoot = $env:MC_MEMORY_ROOT
            Invoke-McPack -FusedFile $args[1] -MemRoot $memRoot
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
