#Requires -Version 7.0
<#
.SYNOPSIS
    Layer 3 retrieval engine (PowerShell twin of memory-context.sh): BM25
    stream 3, RRF fusion of three keyless streams, coverage-first L0/L1/L2
    packing into a fenced untrusted-memory brief (OKF v0.3 docs/adlc/memory store).

.CONTRACT
    Contract 2 (docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md):
    memory-context.ps1 [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]
      [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]
      [--sync-graph] [--budget <bytes>] [--json] [query]
    Empty store exits 0 with an empty brief — never non-zero on empty.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$McRrfK = 60
# BM25F-style title-field weight (eval-driven, spec §6.3.4):
$McTitleBoost = 2.0
$McL0Budget = 256
$McL1Budget = 500
$McFenceStart = '<!-- adlc:untrusted-memory:start -->'
$McFenceEnd = '<!-- adlc:untrusted-memory:end -->'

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
            if (-not $df.ContainsKey($t)) { $df[$t] = 0 }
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

# ---------------------------------------------------------------------------
# Task 2 — Invoke-McRrf: RRF (k=60) over stream files of rank<TAB>id lines.
# Authority weights: accepted-ADR/CDR x1.2, ChDR x1.0, wiki x0.8. Missing
# stream files are empty streams. Dedupe by id keeping the best score.
# ---------------------------------------------------------------------------
function Invoke-McRrf {
    param([string]$Stream1, [string]$Stream2, [string]$Stream3)
    $k = $McRrfK
    $fused = [ordered]@{}   # id -> score (insertion order = first seen)
    $order = [System.Collections.Generic.List[string]]::new()

    foreach ($path in @($Stream1, $Stream2, $Stream3)) {
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        foreach ($raw in [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $path).Path, [System.Text.Encoding]::UTF8)) {
            $line = $raw.TrimEnd("`r")
            if ($line -eq '') { continue }
            $parts = $line -split "`t", 2
            if ($parts.Count -lt 2) { continue }
            $rank = 0
            if (-not [int]::TryParse($parts[0], [ref]$rank)) { continue }
            $id = $parts[1]
            if (-not $id) { continue }
            $w = 0.8
            $lid = $id.ToLowerInvariant()
            if ($lid.StartsWith('adr-') -or $lid.StartsWith('cdr-') -or $lid.StartsWith('pdr-')) { $w = 1.2 }
            elseif ($lid.StartsWith('chdr-')) { $w = 1.0 }
            $contrib = (1.0 / ($k + $rank)) * $w
            if ($fused.Contains($id)) { $fused[$id] += $contrib } else { $fused[$id] = $contrib; $order.Add($id) }
        }
    }

    # stable sort descending by score
    $pairs = @()
    for ($i = 0; $i -lt $order.Count; $i++) {
        $pairs += [pscustomobject]@{ id = $order[$i]; score = [double]$fused[$order[$i]] }
    }
    $sorted = $pairs | Sort-Object -Property @{ Expression = { $_.score }; Descending = $true } -Stable
    foreach ($p in $sorted) {
        [Console]::WriteLine(("{0}`t{1:F6}" -f $p.id, $p.score))
    }
}

# ---------------------------------------------------------------------------
# Stream readers
# ---------------------------------------------------------------------------

function Read-McStream1 {
    # use_when lines from <memory_root>/<family>/<sub-system>/index.md
    param([string]$MemRoot, [string]$SubSystem, [string]$Query, [string]$OutFile, [string]$IndexFile)
    if (-not $MemRoot -or -not $SubSystem) { return }
    $pairs = [System.Collections.Generic.List[string]]::new()
    foreach ($fam in @('adr', 'pdr', 'chdr', 'cdr')) {
        $idx = Join-Path $MemRoot "$fam/$SubSystem/index.md"
        if (-not (Test-Path -LiteralPath $idx -PathType Leaf)) { continue }
        foreach ($raw in [System.IO.File]::ReadLines($idx, [System.Text.Encoding]::UTF8)) {
            $line = $raw.TrimEnd("`r")
            if ($line -notmatch '^[ \t]*-[ \t]+') { continue }
            $tgt = $null
            if ($line -match '\[\[([^]]+)\]\][ \t]*$') { $tgt = $Matches[1] }
            elseif ($line -match '\[([^]]+)\][ \t]*$') { $tgt = $Matches[1] }
            else { continue }
            $txt = $line -replace '^[ \t]*-[ \t]+', '' -replace "[ \t]*\[\[[^]]+\]\][ \t]*$", '' -replace "[ \t]*\[[^]]+\][ \t]*$", ''
            $txt = $txt.Trim().TrimEnd(':').Trim()
            $pairs.Add("$tgt`t$txt")
        }
    }
    if ($pairs.Count -eq 0) { return }
    [System.IO.File]::WriteAllLines($IndexFile, $pairs)
    $rank = 0
    $lines = [System.Collections.Generic.List[string]]::new()
    $bmpOut = Invoke-McBm25Capture -Query $Query -IndexFile $IndexFile
    foreach ($ln in $bmpOut) {
        if (-not $ln) { continue }
        $rank++
        $id = ($ln -split "`t")[0]
        $lines.Add("$rank`t$id")
    }
    if ($lines.Count -gt 0) { [System.IO.File]::WriteAllLines($OutFile, $lines) }
}

function Invoke-McBm25Capture {
    # Runs Get-McBm25 and captures its stdout lines (it writes via [Console]).
    param([string]$Query, [string]$IndexFile)
    $tmp = [System.IO.Path]::GetTempFileName()
    try {
        $old = [Console]::Out
        $sw = [System.IO.StringWriter]::new()
        [Console]::SetOut($sw)
        try { Get-McBm25 -Query $Query -IndexFile $IndexFile } finally { [Console]::SetOut($old) }
        return $sw.ToString() -split "`r?`n" | Where-Object { $_ -ne '' }
    } finally {
        Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
}

function Read-McStream2 {
    # memory-graph.json records filtered by repo/path-prefix
    param([string]$GraphFile, [string]$PathPrefix, [string]$Repo, [string]$OutFile)
    if (-not (Test-Path -LiteralPath $GraphFile -PathType Leaf)) { return }
    try { $graph = [System.IO.File]::ReadAllText($GraphFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json } catch { return }
    $rank = 0
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($rec in @($graph.records)) {
        if ($null -eq $rec -or -not $rec.id) { continue }
        if ($Repo) {
            $repos = @($rec.repos)
            if (-not ($repos | Where-Object { $_ -eq $Repo })) { continue }
        }
        if ($PathPrefix) {
            $paths = @($rec.paths)
            $matched = $paths | Where-Object {
                $p = [string]$_
                if ($p -like $PathPrefix) { return $true }
                # glob semantics: ** crosses directories; translate to regex
                $rx = [regex]::Escape($PathPrefix) -replace '\\\*\\\*', '.*' -replace '\\\*', '[^/]*'
                return ($p -match "^$rx$")
            }
            if (-not $matched) { continue }
        }
        $rank++
        $lines.Add("$rank`t$($rec.id)")
    }
    if ($lines.Count -gt 0) { [System.IO.File]::WriteAllLines($OutFile, $lines) }
}

function Read-McStream3 {
    # Two-field BM25F (spec §6.3.2 title boost, eval-driven): field 1 = the
    # flattened body, field 2 = the id slug scored on its own. Repeating the
    # id inside the body index self-cancels (every doc carries its own slug),
    # so the slug is a separate field fused with $McTitleBoost — slug-exact
    # matches can then outrank longer shared-vocabulary bodies that win on
    # BM25 length normalization alone (twin of mc_stream3 in bash).
    param([string]$MemRoot, [string]$Query, [string]$OutFile, [string]$IndexFile)
    if (-not $MemRoot) { return }
    $pairs = [System.Collections.Generic.List[string]]::new()
    $titlePairs = [System.Collections.Generic.List[string]]::new()
    foreach ($fam in @('adr', 'pdr', 'chdr', 'cdr')) {
        $famDir = Join-Path $MemRoot $fam
        if (-not (Test-Path -LiteralPath $famDir -PathType Container)) { continue }
        $skipNames = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]@('adr', 'pdr', 'chdr', 'cdr', 'index', 'log', 'MEMORY', 'memory', 'migration', 'README', 'readme'),
            [System.StringComparer]::OrdinalIgnoreCase
        )
        $files = Get-ChildItem -LiteralPath $famDir -Recurse -Filter '*.md' -File -ErrorAction SilentlyContinue
        foreach ($f in $files) {
            $id = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
            if ($skipNames.Contains($id)) { continue }
            $body = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8).Replace("`r`n", "`n")
            $pairs.Add("$id`t$body".Replace("`n", ' '))
            $titlePairs.Add("$id`t$id")
        }
    }
    if ($pairs.Count -eq 0) { return }
    [System.IO.File]::WriteAllLines($IndexFile, $pairs)
    $titleFile = "$IndexFile.title"
    [System.IO.File]::WriteAllLines($titleFile, $titlePairs)
    $bodyScores = Invoke-McBm25Capture -Query $Query -IndexFile $IndexFile
    $titleScores = Invoke-McBm25Capture -Query $Query -IndexFile $titleFile
    # Fuse: score = body + $McTitleBoost * title. Ties break by id (ordinal
    # asc) so output is deterministic and emission-order independent.
    $scored = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    foreach ($ln in $bodyScores) {
        if (-not $ln) { continue }
        $parts = $ln -split "`t"
        if ($parts.Count -lt 2) { continue }
        $seen[$parts[0]] = $scored.Count
        $scored.Add([pscustomobject]@{ id = $parts[0]; body = [double]$parts[1]; title = 0.0 })
    }
    foreach ($ln in $titleScores) {
        if (-not $ln) { continue }
        $parts = $ln -split "`t"
        if ($parts.Count -lt 2) { continue }
        if ($seen.ContainsKey($parts[0])) {
            $scored[$seen[$parts[0]]].title = [double]$parts[1]
        }
    }
    $ranked = $scored |
        ForEach-Object { [pscustomobject]@{ id = $_.id; fused = $_.body + ($McTitleBoost * $_.title) } } |
        Where-Object { $_.fused -gt 0 } |
        Sort-Object -Property @{ Expression = { $_.fused }; Descending = $true }, @{ Expression = { $_.id } } -Stable
    $rank = 0
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($r in $ranked) {
        $rank++
        $lines.Add("$rank`t$($r.id)")
    }
    if ($lines.Count -gt 0) { [System.IO.File]::WriteAllLines($OutFile, $lines) }
}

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
    if ($FusedFile -and (Test-Path -LiteralPath $FusedFile -PathType Leaf)) {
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

    return ,($out -join "`n")
}

# ---------------------------------------------------------------------------
# CLI dispatch (mirror of the bash dispatcher)
# ---------------------------------------------------------------------------
function Invoke-McMain {
    param([string]$Cwd, [string]$Family, [string]$SubSystem, [string]$Repo,
          [string]$PathPrefix, [string]$Tag, [bool]$SyncGraph, [int]$Budget,
          [bool]$Json, [string]$Query)

    if ($SyncGraph) { Invoke-McSyncGraph -Cwd $Cwd }

    $resolved = Resolve-McRealPath $Cwd
    if (-not $resolved) { $resolved = $Cwd }
    $rootRes = Resolve-MemoryRoot -Cwd $resolved
    $memRoot = $rootRes.Root

    if (-not $memRoot -or -not (Test-Path -LiteralPath $memRoot -PathType Container)) {
        $briefOut = ''
        if ($Json) {
            [Console]::WriteLine('{"matches": [], "brief": ""}')
        }
        exit 0
    }

    $tmp1 = [System.IO.Path]::GetTempFileName()
    $idx1 = [System.IO.Path]::GetTempFileName()
    $tmp2 = [System.IO.Path]::GetTempFileName()
    $tmp3 = [System.IO.Path]::GetTempFileName()
    $idx3 = [System.IO.Path]::GetTempFileName()
    $fused = [System.IO.Path]::GetTempFileName()
    try {
        Read-McStream1 -MemRoot $memRoot -SubSystem $SubSystem -Query $Query -OutFile $tmp1 -IndexFile $idx1
        Read-McStream2 -GraphFile (Join-Path $memRoot 'graph/memory-graph.json') -PathPrefix $PathPrefix -Repo $Repo -OutFile $tmp2
        Read-McStream3 -MemRoot $memRoot -Query $Query -OutFile $tmp3 -IndexFile $idx3
        # fused output capture
        $old = [Console]::Out
        $sw = [System.IO.StringWriter]::new()
        [Console]::SetOut($sw)
        try { Invoke-McRrf -Stream1 $tmp1 -Stream2 $tmp2 -Stream3 $tmp3 } finally { [Console]::SetOut($old) }
        $fusedLines = @($sw.ToString() -split "`r?`n" | Where-Object { $_ -ne '' })

        # pre-filters: --family (record file under <family>/), --tag (frontmatter tags)
        if ($Family -or $Tag) {
            $kept = [System.Collections.Generic.List[string]]::new()
            foreach ($line in $fusedLines) {
                $id = ($line -split "`t")[0]
                $rec = Get-McRecordFile -MemRoot $memRoot -Id $id
                if (-not $rec) { continue }
                if ($Family) {
                    $famDir = Join-Path $memRoot $Family
                    if (-not $rec.StartsWith($famDir, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                }
                if ($Tag) {
                    $head = [System.IO.File]::ReadAllText($rec, [System.Text.Encoding]::UTF8)
                    if ($head -notmatch "(?s)^---.*?tags:.*?$([regex]::Escape($Tag))") { continue }
                }
                $kept.Add($line)
            }
            $fusedLines = $kept
        }

        $script:McBudget = $Budget
        if ($fusedLines.Count -gt 0) { [System.IO.File]::WriteAllLines($fused, $fusedLines) } else { [System.IO.File]::WriteAllText($fused, '') }
        $brief = Invoke-McPack -FusedFile $fused -MemRoot $memRoot

        if ($Json) {
            $matchesList = [System.Collections.Generic.List[object]]::new()
            foreach ($line in $fusedLines) {
                $parts = $line -split "`t"
                $idLow = $parts[0].ToLowerInvariant()
                $fam = ''
                if ($idLow -match '^([a-z]+)-') { $fam = $Matches[1] }
                $score = 0.0
                if ($parts.Count -ge 2) { [double]::TryParse($parts[1], [ref]$score) | Out-Null }
                $matchesList.Add(@{ id = $parts[0]; family = $fam; sub_system = ''; score = $score })
            }
            $payload = @{ matches = $matchesList; brief = ($brief -join "`n") } | ConvertTo-Json -Depth 5 -Compress
            [Console]::WriteLine($payload)
        } else {
            if ($brief -is [array]) { foreach ($l in $brief) { [Console]::WriteLine($l) } }
            else { [Console]::WriteLine($brief) }
        }
        exit 0
    } finally {
        Remove-Item -LiteralPath $tmp1, $idx1, $tmp2, $tmp3, $idx3, $fused -ErrorAction SilentlyContinue
    }
}

function Invoke-McSyncGraph {
    # Sync code-graph output into docs/adlc/memory/graph/
    # (primary: .adlc/code-graph/; legacy fallback: graphify-out/).
    param([string]$Cwd)
    $primary = Join-Path $Cwd '.adlc/code-graph'
    $legacy = Join-Path $Cwd 'graphify-out'
    $hasPrimary = (Test-Path -LiteralPath (Join-Path $primary 'graph.json') -PathType Leaf) -or
                  (Test-Path -LiteralPath (Join-Path $primary 'wiki/index.md') -PathType Leaf)
    $src = if ($hasPrimary) { $primary }
           elseif (Test-Path -LiteralPath $legacy -PathType Container) { $legacy }
           else { return }
    $dst = Join-Path $Cwd 'docs/adlc/memory/graph'
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    $gj = Join-Path $src 'graph.json'
    if (Test-Path -LiteralPath $gj -PathType Leaf) {
        Copy-Item -LiteralPath $gj -Destination (Join-Path $dst 'graph.json') -Force
    }
    $wiki = Join-Path $src 'wiki/index.md'
    if (Test-Path -LiteralPath $wiki -PathType Leaf) {
        New-Item -ItemType Directory -Force -Path (Join-Path $dst 'wiki') | Out-Null
        Copy-Item -LiteralPath $wiki -Destination (Join-Path $dst 'wiki/index.md') -Force
    }
}

function Invoke-McCli {
    $usage = @(
        'usage: memory-context.ps1 [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]'
        '  [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]'
        '  [--sync-graph] [--budget <bytes>] [--json] [query]'
        ''
        'options:'
        '  --cwd <dir>          working directory (memory root resolved from here)'
        '  --family <fam>       pre-filter: adr | pdr | chdr | cdr'
        '  --sub-system <name>  stream 1: use_when lines from <sub-system>/index.md'
        '  --repo <name>        stream 2 pre-filter: memory-graph.json repos[]'
        '  --path-prefix <glob> stream 2 pre-filter: memory-graph.json paths[]'
        '  --tag <t>            pre-filter: record frontmatter tags'
        '  --sync-graph         sync graphify-out/ into docs/adlc/memory/graph/ first'
        '  --budget <bytes>     brief byte budget (default 4096)'
        '  --json               emit {"matches":[...],"brief":"..."} instead of the brief'
        '  query                free-text query driving BM25 (stream 3)'
    )
    $Cwd = '.'
    $Family = ''
    $SubSystem = ''
    $Repo = ''
    $PathPrefix = ''
    $Tag = ''
    $SyncGraph = $false
    $Budget = 4096
    $Json = $false
    $Query = ''
    $positional = [System.Collections.Generic.List[string]]::new()

    if ($args.Count -gt 0 -and $args[0] -in @('bm25', 'pack-file')) {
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
                for ($i = 2; $i -lt $args.Count; $i++) {
                    if ($args[$i] -eq '--budget') { $script:McBudget = [int]$args[$i + 1]; $i++ }
                }
                $out = Invoke-McPack -FusedFile $args[1] -MemRoot $env:MC_MEMORY_ROOT
                if ($out -is [array]) { foreach ($l in $out) { [Console]::WriteLine($l) } }
                else { foreach ($l in ($out -split "`n")) { [Console]::WriteLine($l) } }
                exit 0
            }
        }
    }

    $i = 0
    while ($i -lt $args.Count) {
        switch ($args[$i]) {
            '--cwd' { $Cwd = $args[$i + 1]; $i += 2; continue }
            '--family' { $Family = $args[$i + 1]; $i += 2; continue }
            '--sub-system' { $SubSystem = $args[$i + 1]; $i += 2; continue }
            '--repo' { $Repo = $args[$i + 1]; $i += 2; continue }
            '--path-prefix' { $PathPrefix = $args[$i + 1]; $i += 2; continue }
            '--tag' { $Tag = $args[$i + 1]; $i += 2; continue }
            '--sync-graph' { $SyncGraph = $true; $i++; continue }
            '--budget' { $Budget = [int]$args[$i + 1]; $i += 2; continue }
            '--json' { $Json = $true; $i++; continue }
            '-h' { $usage | ForEach-Object { [Console]::WriteLine($_) }; exit 0 }
            '--help' { $usage | ForEach-Object { [Console]::WriteLine($_) }; exit 0 }
            '--' { $i++; while ($i -lt $args.Count) { $positional.Add($args[$i]); $i++ }; continue }
            default {
                if ($args[$i].StartsWith('-')) {
                    [Console]::Error.WriteLine("error: unknown argument: $($args[$i])")
                    exit 2
                }
                $positional.Add($args[$i])
                $i++
                continue
            }
        }
    }
    if ($positional.Count -gt 0) { $Query = $positional[0] }
    Invoke-McMain -Cwd $Cwd -Family $Family -SubSystem $SubSystem -Repo $Repo `
        -PathPrefix $PathPrefix -Tag $Tag -SyncGraph $SyncGraph -Budget $Budget `
        -Json $Json -Query $Query
}

Invoke-McCli @args
