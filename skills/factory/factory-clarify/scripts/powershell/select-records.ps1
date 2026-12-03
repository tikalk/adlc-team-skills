#!/usr/bin/env pwsh
# select-records.ps1 — filter a drafts tree to explicit record IDs (adlc-workspace#33).
# PowerShell twin of bash/select-records.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: select-records.ps1 [drafts-dir] <id> [<id> ...]

$ErrorActionPreference = 'Stop'

$Dir = '.adlc/drafts'
$Ids = @($args)
if ($args.Count -ge 1 -and (Test-Path $args[0] -PathType Container)) {
    $Dir = $args[0]
    $Ids = @($args | Select-Object -Skip 1)
}
$Indexes = @('adr.md', 'cdr.md', 'chdr.md', 'pdr.md')

$files = @()
if (Test-Path $Dir) {
    # Same depth as bash `find -maxdepth 2`: the drafts dir and its class dirs.
    $files = @(Get-ChildItem -Path $Dir -Filter '*.md' -File) +
        @(Get-ChildItem -Path $Dir -Directory | ForEach-Object { Get-ChildItem -Path $_.FullName -Filter '*.md' -File }) |
        Where-Object { $Indexes -notcontains $_.Name } |
        Sort-Object FullName
}
if ($Ids.Count -eq 0) {
    foreach ($f in $files) { Write-Output $f.FullName }
    exit 0
}
foreach ($f in $files) {
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($f.Name)
    if ($Ids -contains $stem) { Write-Output $f.FullName }
}
