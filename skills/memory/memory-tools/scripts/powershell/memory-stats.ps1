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
    [string[]]@('adr.md', 'pdr.md', 'chdr.md', 'cdr.md', 'evals.md', 'index.md', 'log.md', 'memory.md'),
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
        (Join-Path $ResolvedCwd 'docs/memory/evals'),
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
        foreach ($line in [System.IO.File]::ReadLines($cdrMd)) {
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
            if ($text -notmatch '(?i)status:[ *]*(?:accepted|rejected)') { $c++ }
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
                        if ($body -notmatch '(?i)status:[ *]*(?:accepted|rejected)') { $c++ }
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
    $projectCdrs = Get-MsFamilyFileCount -FamilyDir (Join-Path $memRoot 'cdr') -Prefix 'cdr-'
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
