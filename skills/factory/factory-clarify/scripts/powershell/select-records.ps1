#!/usr/bin/env pwsh
# select-records.ps1 — filter a drafts tree to explicit record IDs (adlc-workspace#33).
# PowerShell twin of bash/select-records.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: select-records.ps1 [drafts-dir] <id> [<id> ...]
# Lists record files (ledger-lib.ps1 naming) under drafts-dir/<class>/.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

$Dir = '.adlc/drafts'
$Ids = @($args)
if ($args.Count -ge 1 -and (Test-Path $args[0] -PathType Container)) {
    $Dir = $args[0]
    $Ids = @($args | Select-Object -Skip 1)
}

foreach ($cls in $LedgerClasses) {
    $clsDir = Join-Path $Dir $cls
    if (-not (Test-Path $clsDir)) { continue }
    $files = @(Get-ChildItem -Path $clsDir -Filter '*.md' -File |
        Where-Object { Test-RecordFile $cls $_.Name } |
        Sort-Object Name)
    foreach ($f in $files) {
        if ($Ids.Count -eq 0 -or $Ids -contains $f.BaseName) {
            Write-Output (Join-Path $clsDir $f.Name)
        }
    }
}
