#!/usr/bin/env pwsh
# alignment-report.ps1 — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin of bash/alignment-report.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Accepted records come from .adlc/drafts/{adr,pdr}/ (accepted in place) and
# the promoted memory: canonical docs/memory/ → transition docs/adlc/memory/
# → legacy .adlc/memory/ fallback, searched recursively for <class>/<sub-system>/
# records. Only record files with an accepted decision status (OKF v0.3
# x-adlc-status or legacy status:) count. File time: last commit time when
# tracked and unmodified, else mtime.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

$Root = if ($args.Count -ge 1) { $args[0] } else { '.' }
# Absolute root: paths built from it go to `git -C $Root` (bash twin parity).
$Root = (Resolve-Path -LiteralPath $Root).Path
$Shallow = ((& git -C $Root rev-parse --is-shallow-repository 2>$null) -eq 'true')

function Test-MemoryDirMarker([string]$Path, [string]$Kind) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $Path 'index.md') -PathType Leaf) { return $true }
    if ($Kind -eq 'canonical' -and (Test-Path -LiteralPath (Join-Path $Path 'subsystems.yml') -PathType Leaf)) { return $true }
    foreach ($fam in @('adr', 'pdr', 'chdr', 'cdr')) {
        if ((Test-Path -LiteralPath (Join-Path $Path $fam) -PathType Container) -or
            (Test-Path -LiteralPath (Join-Path $Path "$fam.md") -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path $Path "$fam/$fam.md") -PathType Leaf)) {
            return $true
        }
    }
    return $false
}

# Canonical docs/memory/ → transition docs/adlc/memory/ → legacy .adlc/memory/.
$Mem = ''
foreach ($cand in @(@('docs/memory', 'canonical'), @('docs/adlc/memory', 'transition'), @('.adlc/memory', 'legacy'))) {
    $p = Join-Path $Root $cand[0]
    if (Test-MemoryDirMarker $p $cand[1]) { $Mem = $p; break }
}

function Get-FileTime([string]$Path) {
    $t = $null
    $null = & git -C $Root rev-parse --is-inside-work-tree 2>$null
    if ($LASTEXITCODE -eq 0) {
        $null = & git -C $Root ls-files --error-unmatch -- $Path 2>$null
        if ($LASTEXITCODE -eq 0) {
            $null = & git -C $Root diff --quiet HEAD -- $Path 2>$null
            if ($LASTEXITCODE -eq 0) {
                $ct = & git -C $Root log -1 --format=%ct -- $Path 2>$null
                if ($LASTEXITCODE -eq 0 -and $ct) { $t = [long]$ct }
            }
        }
    }
    $global:LASTEXITCODE = 0
    if ($null -eq $t) { $t = [DateTimeOffset]::new((Get-Item $Path).LastWriteTimeUtc).ToUnixTimeSeconds() }
    return $t
}

function Get-NewestAccepted([string]$Class) {
    $best = $null
    $bestT = -1
    $dirs = @((Join-Path $Root ".adlc/drafts/$Class"))
    if ($Mem) { $dirs += (Join-Path $Mem $Class) }
    foreach ($d in $dirs) {
        if (-not (Test-Path -LiteralPath $d -PathType Container)) { continue }
        $files = @(Get-ChildItem -LiteralPath $d -Recurse -Filter '*.md' -File | Sort-Object FullName)
        foreach ($f in $files) {
            if (-not (Test-RecordFile $Class $f.Name)) { continue }
            if (-not (Test-AcceptedStatus (Get-RecordStatus $f.FullName $Class))) { continue }
            $t = Get-FileTime $f.FullName
            if ($t -gt $bestT) { $bestT = $t; $best = $f }
        }
    }
    if ($null -eq $best) { return $null }
    return @{ Time = $bestT; File = $best }
}

function Report-Lane([string]$Class, [string]$Compiled, [string]$Lane) {
    $name = Split-Path $Compiled -Leaf
    $latest = Get-NewestAccepted $Class
    if ($null -eq $latest) {
        Write-Output "${Class}: no accepted records — $name fresh"
        return
    }
    $compiledPath = Join-Path $Root $Compiled
    if (-not (Test-Path $compiledPath)) {
        Write-Output "${Class}: $Compiled missing — run the factory-intent $Lane refresh to compile it"
        return
    }
    $compiledT = Get-FileTime $compiledPath
    # Shallow clone: a tie is the boundary commit's time, not an ordering.
    if ($Shallow -and $latest.Time -eq $compiledT) {
        Write-Output "${Class}: cannot tell whether $name is stale — shallow clone gives $($latest.File.Name) and $name the same commit time (run git fetch --unshallow)"
        return
    }
    if ($latest.Time -gt $compiledT) {
        Write-Output "${Class}: $($latest.File.Name) accepted newer than $name → $name stale — run the factory-intent $Lane refresh"
    } else {
        Write-Output "${Class}: $name fresh (newest accepted: $($latest.File.Name))"
    }
}

Report-Lane 'adr' 'docs/adlc/architect/AD.md' 'architecture-lane (workflow-architecture.yml)'
Report-Lane 'pdr' 'docs/adlc/product/PRD.md' 'product-lane (workflow-product.yml)'
Write-Output 'factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)'
