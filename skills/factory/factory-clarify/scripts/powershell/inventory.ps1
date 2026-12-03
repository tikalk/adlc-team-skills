#!/usr/bin/env pwsh
# inventory.ps1 — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin of bash/inventory.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: inventory.ps1 [drafts-dir]   (default: .adlc/drafts)

$ErrorActionPreference = 'Stop'

$Dir = if ($args.Count -ge 1) { $args[0] } else { '.adlc/drafts' }
$Classes = @('adr', 'pdr', 'cdr', 'chdr', 'evals')
$Indexes = @('adr.md', 'cdr.md', 'chdr.md', 'pdr.md')

$Total = 0
foreach ($cls in $Classes) {
    $count = 0
    $oldestAge = '—'
    $clsDir = Join-Path $Dir $cls
    if (Test-Path $clsDir) {
        $files = Get-ChildItem -Path $clsDir -Filter '*.md' -File |
            Where-Object { $Indexes -notcontains $_.Name } |
            Sort-Object Name
        $count = @($files).Count
        if ($count -gt 0) {
            $oldest = $files | Sort-Object LastWriteTime | Select-Object -First 1
            $days = [int]((Get-Date) - $oldest.LastWriteTime).TotalDays
            $oldestAge = "$days" + "d ($($oldest.FullName))"
        }
    }
    $Total += $count
    Write-Output "${cls}: $count (oldest pending age: $oldestAge)"
}
Write-Output "total pending: $Total"
if ($Total -eq 0) {
    Write-Output 'no pending drafts — nothing to clarify, no gate opened'
}
