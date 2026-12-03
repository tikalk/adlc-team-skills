#!/usr/bin/env pwsh
# alignment-report.ps1 — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin of bash/alignment-report.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Compiled documents: docs/adlc/architect/AD.md and docs/adlc/product/PRD.md.
# Index files (adr.md, pdr.md) are regenerated, not accepted, and are ignored.

$ErrorActionPreference = 'Stop'

$Root = if ($args.Count -ge 1) { $args[0] } else { '.' }
$Mem = Join-Path $Root 'docs/adlc/memory'
if (-not (Test-Path $Mem)) { $Mem = Join-Path $Root '.adlc/memory' }

function Newest([string]$Dir) {
    if (-not (Test-Path $Dir)) { return $null }
    return Get-ChildItem -Path $Dir -Filter '*.md' -File |
        Where-Object { @('adr.md', 'pdr.md') -notcontains $_.Name } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Report-Lane([string]$Class, [string]$Compiled, [string]$Lane) {
    $name = Split-Path $Compiled -Leaf
    $latest = Newest (Join-Path $Mem $Class)
    if ($null -eq $latest) {
        Write-Output "${Class}: no accepted records — $name fresh"
        return
    }
    $compiledPath = Join-Path $Root $Compiled
    if (-not (Test-Path $compiledPath)) {
        Write-Output "${Class}: $Compiled missing — run the factory-intent $Lane refresh to compile it"
        return
    }
    $compiledItem = Get-Item $compiledPath
    if ($latest.LastWriteTime -gt $compiledItem.LastWriteTime) {
        Write-Output "${Class}: $($latest.Name) accepted newer than $name → $name stale — run the factory-intent $Lane refresh"
    } else {
        Write-Output "${Class}: $name fresh (newest accepted: $($latest.Name))"
    }
}

Report-Lane 'adr' 'docs/adlc/architect/AD.md' 'architecture-lane (workflow-architecture.yml)'
Report-Lane 'pdr' 'docs/adlc/product/PRD.md' 'product-lane (workflow-product.yml)'
Write-Output 'factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)'
