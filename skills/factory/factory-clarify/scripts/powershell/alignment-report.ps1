#!/usr/bin/env pwsh
# alignment-report.ps1 — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin of bash/alignment-report.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Accepted records come from .adlc/drafts/{adr,pdr}/ (accepted in place) and
# docs/adlc/memory/{adr,pdr}/ (legacy .adlc/memory fallback); only record
# files with an accepted status count. File time: last commit time when
# tracked and unmodified, else mtime.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

$Root = if ($args.Count -ge 1) { $args[0] } else { '.' }
# Absolute root: paths built from it go to `git -C $Root` (bash twin parity).
$Root = (Resolve-Path -LiteralPath $Root).Path
$Shallow = ((& git -C $Root rev-parse --is-shallow-repository 2>$null) -eq 'true')
$Mem = Join-Path $Root 'docs/adlc/memory'
if (-not (Test-Path $Mem)) { $Mem = Join-Path $Root '.adlc/memory' }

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
    foreach ($d in @((Join-Path $Root ".adlc/drafts/$Class"), (Join-Path $Mem $Class))) {
        if (-not (Test-Path $d)) { continue }
        $files = Get-ChildItem -Path $d -Filter '*.md' -File | Sort-Object FullName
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
