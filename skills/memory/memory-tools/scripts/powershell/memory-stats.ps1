#Requires -Version 7.0
<#
.SYNOPSIS
    Pure PowerShell OKF v0.3 memory & pending-draft statistics (JSON stdout).
    Zero Python dependencies; zero skills -> adlc-cli coupling.
#>

. (Join-Path $PSScriptRoot 'memory-core.ps1')

$Cwd = '.'
$Directives = $null

$i = 0
while ($i -lt $args.Count) {
    switch ($args[$i]) {
        '--cwd' {
            $Cwd = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { '.' }
            $i += 2
        }
        '--directives' {
            $Directives = if ($i + 1 -lt $args.Count) { $args[$i + 1] } else { $null }
            $i += 2
        }
        { $_ -in @('-h', '--help') } {
            [Console]::WriteLine('usage: memory-stats.ps1 [--cwd <dir>] [--directives <dir>]')
            exit 0
        }
        default {
            [Console]::Error.WriteLine("error: unknown argument: $($args[$i])")
            exit 2
        }
    }
}

$SkipDraftNames = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('adr.md', 'pdr.md', 'chdr.md', 'cdr.md', 'evals.md', 'index.md', 'log.md', 'memory.md', 'migration.md', 'readme.md'),
    [System.StringComparer]::OrdinalIgnoreCase
)

$ArchivedStatuses = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('deprecated', 'superseded', 'archived', 'rejected', 'obsolete', 'withdrawn', 'retired'),
    [System.StringComparer]::OrdinalIgnoreCase
)

$OpenCdrDraftStatuses = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]@('proposed', 'draft', 'raw', 'captured', 'clarified', 'discovered', 'pending', 'handed off'),
    [System.StringComparer]::OrdinalIgnoreCase
)

function Get-MsFamilyFileCount {
    param([string]$FamilyDir, [string]$Prefix)
    if (-not (Test-Path -LiteralPath $FamilyDir -PathType Container)) { return 0 }
    $pfx = $Prefix.ToLowerInvariant()
    $count = 0
    foreach ($f in (Get-ChildItem -LiteralPath $FamilyDir -Recurse -File -ErrorAction SilentlyContinue)) {
        $n = $f.Name.ToLowerInvariant()
        if ($n.EndsWith('.md') -and $n.StartsWith($pfx)) { $count++ }
    }
    return $count
}

function Get-MsChdrCount {
    param([string]$MemRoot)
    $fc = Get-MsFamilyFileCount -FamilyDir (Join-Path $MemRoot 'chdr') -Prefix 'chdr-'
    if ($fc -gt 0) { return $fc }
    foreach ($idx in @((Join-Path $MemRoot 'chdr/chdr.md'), (Join-Path $MemRoot 'chdr.md'))) {
        if (Test-Path -LiteralPath $idx -PathType Leaf) {
            $c = 0
            foreach ($line in [System.IO.File]::ReadLines($idx)) {
                if ($line -match '(?i)^\|\s*chdr') { $c++ }
            }
            return $c
        }
    }
    return 0
}

function Get-MsEvalCount {
    param([string]$ResolvedCwd, [string]$MemRoot)
    if ($MemRoot) {
        return (Get-MsFamilyFileCount -FamilyDir (Join-Path $MemRoot 'evals') -Prefix 'eval-')
    }
    foreach ($cand in @(
        (Join-Path $ResolvedCwd 'docs/adlc/memory/evals'),
        (Join-Path $ResolvedCwd 'docs/adlc/memory/evals'),
        (Join-Path $ResolvedCwd '.adlc/memory/evals')
    )) {
        if (Test-Path -LiteralPath $cand -PathType Container) {
            return (Get-MsFamilyFileCount -FamilyDir $cand -Prefix 'eval-')
        }
    }
    return 0
}

function Get-MsOrgCdrCount {
    param([string]$Dir)
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir -PathType Container)) { return 0 }
    $cdrMd = Join-Path $Dir 'CDR.md'
    if (Test-Path -LiteralPath $cdrMd -PathType Leaf) {
        $c = 0
        foreach ($rawLine in [System.IO.File]::ReadLines($cdrMd)) {
            $line = $rawLine.TrimEnd("`r")
            if ($line -match '(?i)^##[ \t]+(?:archived|deprecated)') { break }
            if (-not $line.StartsWith('|')) { continue }
            if ($line -match '^\|\s*ID\s*\|' -or $line -match '^\|\s*-+') { continue }
            $c++
        }
        return $c
    }
    $total = 0
    foreach ($sub in @('rules', 'personas', 'examples')) {
        $idx = Join-Path $Dir "context_modules/$sub/index.md"
        if (Test-Path -LiteralPath $idx -PathType Leaf) {
            foreach ($line in [System.IO.File]::ReadLines($idx)) {
                if ($line.StartsWith('* [')) { $total++ }
            }
        }
    }
    return $total
}

function Split-MsMarkdownRow {
    param([string]$Line)
    $s = $Line.Trim()
    if (-not $s.StartsWith('|')) { return ,@() }
    $s = $s.Substring(1)
    $s = $s.Replace('\|', "`u{001F}")
    if ($s.EndsWith('|')) { $s = $s.Substring(0, $s.Length - 1) }
    $parts = $s -split '\|'
    $out = @()
    foreach ($p in $parts) {
        $out += $p.Replace("`u{001F}", '|').Trim()
    }
    return ,$out
}

function Test-MsArchivedCdrFile {
    param([string]$FilePath)
    $lines = [System.IO.File]::ReadAllLines($FilePath, [System.Text.Encoding]::UTF8)
    if ($lines.Count -lt 2) { return $false }
    $first = $lines[0].TrimEnd("`r").TrimStart([char]0xFEFF)
    if ($first -notmatch '^---[ \t]*$') { return $false }
    for ($k = 1; $k -lt $lines.Count; $k++) {
        $ln = $lines[$k].TrimEnd("`r")
        if ($ln -match '^(?:---|\.\.\.)[ \t]*$') { break }
        if ($ln -match '(?i)^[ \t]*status[ \t]*:(.*)$') {
            $v = (($Matches[1] -replace '[ \t]+#.*$', '').Trim() -replace '^["''*]+|["''*]+$', '').Trim()
            if ($ArchivedStatuses.Contains($v)) { return $true }
        } elseif ($ln -match '(?i)^[ \t]*superseded[_-]by[ \t]*:(.*)$') {
            $v = (($Matches[1] -replace '[ \t]+#.*$', '').Trim() -replace '^["''*]+|["''*]+$', '').Trim().ToLowerInvariant()
            if ($v -and $v -ne 'null' -and $v -ne '~') { return $true }
        }
    }
    return $false
}

function Get-MsProjectCdrCount {
    param([string]$MemRoot)
    if (-not $MemRoot) { return 0 }
    $idx = Join-Path $MemRoot 'cdr/cdr.md'
    if (Test-Path -LiteralPath $idx -PathType Leaf) {
        $seenH2 = $false
        $inActive = $false
        $inTable = $false
        $cId = -1
        $cSt = -1
        $cnt = 0
        foreach ($rawLine in [System.IO.File]::ReadLines($idx)) {
            $line = $rawLine.TrimEnd("`r")
            if ($line -match '^##[ \t]+(.+)$') {
                $h = $Matches[1].Trim().ToLowerInvariant()
                $seenH2 = $true
                if ($h -eq 'active') { $inActive = $true; $inTable = $false; $cId = -1; $cSt = -1; continue }
                if ($inActive -or $h -match '^(?:archived|deprecated)') { break }
                $inTable = $false; $cId = -1; $cSt = -1; continue
            }
            if (-not ($inActive -or -not $seenH2)) { continue }
            $st = $line.Trim()
            if (-not $st.StartsWith('|')) { $inTable = $false; continue }
            $cells = Split-MsMarkdownRow -Line $st
            if ($cells.Count -lt 1) { continue }
            if ($cells[0].ToLowerInvariant() -eq 'id') {
                $cId = 0; $cSt = -1
                for ($ci = 0; $ci -lt $cells.Count; $ci++) {
                    if ($cells[$ci].ToLowerInvariant() -eq 'status') { $cSt = $ci }
                }
                $inTable = $true; continue
            }
            if ($cells[0] -match '^[-:]+$') { continue }
            if (-not $inTable -or $cId -lt 0) { continue }
            if (-not $cells[$cId]) { continue }
            if ($cSt -ge 0 -and $cSt -lt $cells.Count -and $ArchivedStatuses.Contains($cells[$cSt])) { continue }
            $cnt++
        }
        return $cnt
    }
    $cdrDir = Join-Path $MemRoot 'cdr'
    if (-not (Test-Path -LiteralPath $cdrDir -PathType Container)) { return 0 }
    $count = 0
    foreach ($f in (Get-ChildItem -LiteralPath $cdrDir -Recurse -File -ErrorAction SilentlyContinue)) {
        $n = $f.Name.ToLowerInvariant()
        if ($n.EndsWith('.md') -and $n.StartsWith('cdr-')) {
            if (-not (Test-MsArchivedCdrFile -FilePath $f.FullName)) { $count++ }
        }
    }
    return $count
}

function Test-MsOpenCdrDraft {
    param([string]$Text)
    if ($null -eq $Text) { return $true }
    $lines = $Text -split "`n"
    for ($k = 0; $k -lt $lines.Count; $k++) {
        $lines[$k] = $lines[$k].TrimEnd("`r")
    }
    if ($lines.Count -gt 0) {
        $lines[0] = $lines[0].TrimStart([char]0xFEFF)
    }
    $hasFm = $false
    $fmEnd = -1
    if ($lines.Count -ge 2 -and $lines[0] -match '^---[ \t]*$') {
        for ($k = 1; $k -lt $lines.Count; $k++) {
            if ($lines[$k] -match '^(?:---|\.\.\.)[ \t]*$') {
                $hasFm = $true; $fmEnd = $k; break
            }
        }
    }
    $found = $false
    $st = ''
    if ($hasFm) {
        for ($k = 1; $k -lt $fmEnd; $k++) {
            if ($lines[$k] -match '(?i)^[ \t]*status[ \t]*:(.*)$') {
                $st = (($Matches[1] -replace '[ \t]+#.*$', '').Trim() -replace '^["''*]+|["''*]+$', '').Trim().ToLowerInvariant()
                $found = $true; break
            }
        }
    }
    if (-not $found) {
        $start = if ($hasFm) { $fmEnd + 1 } else { 0 }
        for ($k = $start; $k -lt $lines.Count; $k++) {
            if ($lines[$k] -match '(?i)^[ \t]*(?:#+[ \t]+|-[ \t]+)?(?:\*\*)?status(?:\*\*)?[ \t]*:(.*)$') {
                $st = (($Matches[1] -replace '[ \t]+#.*$', '').Trim() -replace '^["''*]+|["''*]+$', '').Trim().ToLowerInvariant()
                $found = $true; break
            }
        }
    }
    if (-not $found) { return $true }
    return $OpenCdrDraftStatuses.Contains($st)
}

function Get-MsPendingLocalOpen {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return 0 }
    $c = 0
    foreach ($f in (Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
        if (-not $f.Name.EndsWith('.md', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($SkipDraftNames.Contains($f.Name)) { continue }
        $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        if ($text -match '(?i)status:[ *]*(?:proposed|discovered|draft|captured|clarified)') { $c++ }
    }
    return $c
}

function Get-MsPendingCdrs {
    param([string]$Dir, [string]$DirectivesDir)
    $c = 0
    if (Test-Path -LiteralPath $Dir -PathType Container) {
        foreach ($f in (Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue)) {
            if (-not $f.Name.EndsWith('.md', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($SkipDraftNames.Contains($f.Name)) { continue }
            $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            if (Test-MsOpenCdrDraft -Text $text) { $c++ }
        }
    }
    if ($DirectivesDir -and (Test-Path -LiteralPath (Join-Path $DirectivesDir '.git')) -and (Get-Command git -ErrorAction SilentlyContinue)) {
        & git -C $DirectivesDir show-ref --verify --quiet refs/heads/adlc 2>$null
        if ($LASTEXITCODE -eq 0) {
            $lsOut = & git -C $DirectivesDir ls-tree --name-only adlc:drafts/cdr/ 2>$null
            if ($LASTEXITCODE -eq 0 -and $lsOut) {
                foreach ($fname in $lsOut) {
                    if ($fname -and $fname.StartsWith('CDR-') -and $fname.EndsWith('.md')) {
                        $body = (& git -C $DirectivesDir show "adlc:drafts/cdr/$fname" 2>$null) -join "`n"
                        if (Test-MsOpenCdrDraft -Text $body) { $c++ }
                    }
                }
            }
        }
    }
    return $c
}

$resolvedCwd = Resolve-McRealPath $Cwd
if (-not $resolvedCwd) { $resolvedCwd = $Cwd }
$resolvedDir = if ($Directives -and (Test-Path -LiteralPath $Directives -PathType Container)) { Resolve-McRealPath $Directives } else { $null }

$rootRes = Resolve-MemoryRoot -Cwd $resolvedCwd
$memRoot = $rootRes.Root
$layout = $rootRes.Kind

if ($memRoot) {
    $adrs = Get-MsFamilyFileCount -FamilyDir (Join-Path $memRoot 'adr') -Prefix 'adr-'
    $pdrs = Get-MsFamilyFileCount -FamilyDir (Join-Path $memRoot 'pdr') -Prefix 'pdr-'
    $chdrs = Get-MsChdrCount -MemRoot $memRoot
    $projectCdrs = Get-MsProjectCdrCount -MemRoot $memRoot
} else {
    $adrs = 0; $pdrs = 0; $chdrs = 0; $projectCdrs = 0
}

$evals = Get-MsEvalCount -ResolvedCwd $resolvedCwd -MemRoot $memRoot
$orgCdrs = Get-MsOrgCdrCount -Dir $resolvedDir

$draftsRoot = if ($env:ADLC_DRAFTS) {
    if ([System.IO.Path]::IsPathRooted($env:ADLC_DRAFTS)) { $env:ADLC_DRAFTS } else { Join-Path $resolvedCwd $env:ADLC_DRAFTS }
} else {
    Join-Path $resolvedCwd '.adlc/drafts'
}

$result = [ordered]@{
    memory_root    = $memRoot
    layout         = $layout
    org_cdrs       = $orgCdrs
    project_cdrs   = $projectCdrs
    adrs           = $adrs
    pdrs           = $pdrs
    chdrs          = $chdrs
    evals          = $evals
    pending_drafts = [ordered]@{
        adr   = (Get-MsPendingLocalOpen (Join-Path $draftsRoot 'adr'))
        pdr   = (Get-MsPendingLocalOpen (Join-Path $draftsRoot 'pdr'))
        chdr  = (Get-MsPendingLocalOpen (Join-Path $draftsRoot 'chdr'))
        cdr   = (Get-MsPendingCdrs (Join-Path $draftsRoot 'cdr') $resolvedDir)
        evals = (Get-MsPendingLocalOpen (Join-Path $draftsRoot 'evals'))
    }
}

[Console]::WriteLine(($result | ConvertTo-Json -Depth 5 -Compress))
exit 0
