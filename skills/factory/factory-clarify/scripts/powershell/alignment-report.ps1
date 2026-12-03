#!/usr/bin/env pwsh
# alignment-report.ps1 — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin of bash/alignment-report.sh. One behavior, two platform scripts;
# keep in lockstep.

$ErrorActionPreference = 'Stop'

$Root = if ($args.Count -ge 1) { $args[0] } else { '.' }
$Mem = Join-Path $Root 'docs/adlc/memory'
if (-not (Test-Path $Mem)) { $Mem = Join-Path $Root '.adlc/memory' }

function Newest([string]$Dir) {
    if (-not (Test-Path $Dir)) { return $null }
    return Get-ChildItem -Path $Dir -Filter '*.md' -File |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Report-Lane([string]$Class, [string]$Compiled, [string]$Lane) {
    $latest = Newest (Join-Path $Mem $Class)
    if ($null -eq $latest) {
        Write-Output "${Class}: no accepted records — $Compiled fresh"
        return
    }
    $compiledPath = Join-Path $Root $Compiled
    if (-not (Test-Path $compiledPath)) {
        Write-Output "${Class}: $Compiled missing — run factory-intent $Lane refresh after accepting $($latest.Name)"
        return
    }
    $compiled = Get-Item $compiledPath
    if ($latest.LastWriteTime -gt $compiled.LastWriteTime) {
        Write-Output "${Class}: $($latest.Name) accepted newer than $($compiled.Name) → $($compiled.Name) stale — run factory-intent $Lane refresh ($Lane)"
    } else {
        Write-Output "${Class}: $($compiled.Name) fresh (newest accepted: $($latest.Name))"
    }
}

Report-Lane 'adr' 'AD.md' 'workflow-architecture.yml'
Report-Lane 'pdr' 'PRD.md' 'workflow-product.yml'
Write-Output 'factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)'
