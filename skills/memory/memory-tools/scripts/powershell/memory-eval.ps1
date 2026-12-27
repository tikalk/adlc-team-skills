#Requires -Version 7.0
<#
.SYNOPSIS
    Retrieval golden-set evaluation (PowerShell twin of memory-eval.sh).
    Runs each labeled query through memory-context --json, scores recall@k /
    precision@k, prints a per-query table, exits 1 when any recall@k falls
    below the threshold (default 0.5).
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

function Show-MeHelp {
    @'
usage: memory-eval.ps1 [--cwd <dir>] --queries <golden.yml> [--k <n>]
                      [--threshold <0..1>] [--json] [--context <path>]

Scores recall@k for each labeled golden query via memory-context --json.
Exits 1 when any recall@k < threshold (default 0.5), 2 on invalid arguments.
'@ -split "`n" | ForEach-Object { [Console]::WriteLine($_) }
}

$Cwd = '.'
$Queries = ''
$K = 5
$Threshold = 0.5
$Json = $false
$Context = ''

$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--cwd' { $Cwd = $args[$i + 1]; $i += 2 }
        '--queries' { $Queries = $args[$i + 1]; $i += 2 }
        '--k' { $K = [int]$args[$i + 1]; $i += 2 }
        '--threshold' { $Threshold = [double]$args[$i + 1]; $i += 2 }
        '--json' { $Json = $true; $i++ }
        '--context' { $Context = $args[$i + 1]; $i += 2 }
        '-h' { Show-MeHelp; exit 0 }
        '--help' { Show-MeHelp; exit 0 }
        default {
            [Console]::Error.WriteLine("error: unknown argument: $($args[$i])")
            exit 2
        }
    }
}

if (-not $Queries) {
    [Console]::Error.WriteLine('error: --queries is required')
    exit 2
}

# Locate the sibling memory-context.
if (-not $Context) {
    $Context = Join-Path $PSScriptRoot 'memory-context.ps1'
}
if (-not (Test-Path -LiteralPath $Context -PathType Leaf)) {
    [Console]::Error.WriteLine("error: memory-context not found at: $Context")
    exit 2
}

# Resolve the repo toplevel for --cwd
$resolvedCwd = $Cwd
$top = (& git -C $Cwd rev-parse --show-toplevel 2>$null)
if ($LASTEXITCODE -eq 0 -and $top) { $resolvedCwd = $top.Trim() }

# Resolve a relative queries file against --cwd first
if (-not (Test-Path -LiteralPath $Queries -PathType Leaf)) {
    $cand = Join-Path $resolvedCwd $Queries
    if (Test-Path -LiteralPath $cand -PathType Leaf) { $Queries = $cand }
}
if (-not (Test-Path -LiteralPath $Queries -PathType Leaf)) {
    [Console]::Error.WriteLine("error: queries file not found: $Queries")
    exit 2
}

# Parse the golden set (YAML subset): - q: / expect: [a, b]
$blocks = [System.Collections.Generic.List[object]]::new()
$current = $null
foreach ($raw in [System.IO.File]::ReadLines((Resolve-Path -LiteralPath $Queries).Path, [System.Text.Encoding]::UTF8)) {
    $line = $raw.TrimEnd("`r")
    if ($line -match '^[ \t]*-[ \t]+q[ \t]*:[ \t]*(.*)$') {
        if ($current) { $blocks.Add($current) }
        $current = @{ q = $Matches[1].Trim('"').Trim(); expect = @() }
        continue
    }
    if ($line -match '^[ \t]*expect[ \t]*:[ \t]*(.*)$') {
        $e = $Matches[1] -replace '[\[\]]', '' -replace '[ \t]', ''
        if ($current) { $current.expect = @($e -split ',' | Where-Object { $_ }) }
        continue
    }
}
if ($current) { $blocks.Add($current) }

$total = 0
$passing = 0
$results = [System.Collections.Generic.List[object]]::new()
$ctxScript = $Context

# Enumerate the store's record slugs once, so golden expectations that name
# records which do not exist at all get an explicit warning instead of a
# silent recall 0 (legacy-slug drift guard; cf. docs/memory/MIGRATION.md).
$storeIds = @()
$memDir = Join-Path $resolvedCwd "docs/adlc/memory"
if (Test-Path $memDir) {
    $storeIds = @(Get-ChildItem -Path $memDir -Recurse -Filter "*.md" -File |
        Where-Object { $_.FullName -notmatch '\\evals\\' -and $_.Name -ne 'index.md' } |
        ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.Name) } |
        Sort-Object -Unique)
}

foreach ($block in $blocks) {
    $q = $block.q
    if (-not $q) { continue }
    $total++
    $expected = @($block.expect | Where-Object { $_ })
    foreach ($cid in $expected) {
        if ($storeIds -notcontains $cid) {
            [Console]::Error.WriteLine("warning: expected ID '$cid' not in store — golden label references a missing record (rename? removal?); retrieval can never match it")
        }
    }
    $ctxOut = & pwsh -NoProfile -File $ctxScript --cwd $resolvedCwd --json $q 2>$null
    $ctxText = ($ctxOut -join "`n")
    $hitIds = @()
    try {
        $parsed = $ctxText | ConvertFrom-Json
        $hitIds = @($parsed.matches | Select-Object -First $K | ForEach-Object { $_.id })
    } catch { $hitIds = @() }

    $expected = @($block.expect | Where-Object { $_ })
    $recalled = @()
    foreach ($e in $expected) {
        if ($hitIds -contains $e) { $recalled += $e }
    }
    $recall = if ($expected.Count -eq 0) { 1.0 } else { [math]::Round($recalled.Count / $expected.Count, 2) }
    $results.Add(@{
        q        = $q
        expect   = $expected
        hit_ids  = $recalled
        recall   = $recall
    })
    if ($recall -ge $Threshold) { $passing++ }
}

if ($Json) {
    $payload = [ordered]@{
        k         = $K
        threshold = $Threshold
        total     = $total
        passing   = $passing
        queries   = $results
    }
    [Console]::WriteLine(($payload | ConvertTo-Json -Depth 5 -Compress))
} else {
    [Console]::WriteLine("query`texpect`trecall@$K`thits")
    foreach ($r in $results) {
        [Console]::WriteLine(("{0}`t{1}`t{2}`t{3}" -f $r.q, ($r.expect -join ','), $r.recall, ($r.hit_ids -join ',')))
    }
    [Console]::WriteLine("recall@$K >= $Threshold for $passing/$total queries")
}

if ($passing -lt $total) { exit 1 }
exit 0
