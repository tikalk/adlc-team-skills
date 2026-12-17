#!/usr/bin/env pwsh
# inventory.ps1 — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin of bash/inventory.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: inventory.ps1 [drafts-dir] [record-id ...]   (default dir: .adlc/drafts)
#        $env:RECORD_IDS = "ADR-x CDR-y"; inventory.ps1
#
# Counts record files (ledger-lib.ps1 naming) whose status is pending
# (proposed, draft, discovered). Age comes from frontmatter `date:`,
# else the file mtime. When $env:ADLC_STEP_OUTPUT is set, writes
# string-valued per-class counts and ids.
#
# Workspace guard (bash twin parity): with the default dir, if .adlc/drafts is
# absent but an ancestor holds .gitmodules or .adlc/workspace.yml, cwd is a
# child repo — exit 1 naming the workspace root.

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

$Dir = '.adlc/drafts'
$Rest = @($args)
if ($Rest.Count -ge 1 -and (Test-Path $Rest[0] -PathType Container)) {
    $Dir = $Rest[0]
    $Rest = @($Rest | Select-Object -Skip 1)
}
elseif (-not (Test-Path $Dir -PathType Container)) {
    $here = (Get-Location).ProviderPath
    $up = Split-Path -Parent $here
    while ($up) {
        if ((Test-Path (Join-Path $up '.gitmodules') -PathType Leaf) -or
            (Test-Path (Join-Path $up '.adlc/workspace.yml') -PathType Leaf)) {
            [Console]::Error.WriteLine("factory-clarify: no .adlc/drafts here and $here sits inside workspace $up — run from the workspace root")
            exit 1
        }
        $next = Split-Path -Parent $up
        if ($next -eq $up) { break }
        $up = $next
    }
}
$Ids = @((($Rest -join ' ') + ' ' + $env:RECORD_IDS) -split '[,\s]+' | Where-Object { $_ })

function Get-DraftDate($File) {
    $d = Get-FrontmatterField $File.FullName 'date'
    $parsed = [datetime]::MinValue
    if ($d -and [datetime]::TryParse($d, [ref]$parsed)) { return $parsed }
    return $File.LastWriteTime
}

$Now = Get-Date
$Total = 0
$Out = [ordered]@{}
foreach ($cls in $LedgerClasses) {
    $pending = @()
    $clsDir = Join-Path $Dir $cls
    if (Test-Path $clsDir) {
        $pending = @(Get-ChildItem -Path $clsDir -Filter '*.md' -File |
            Where-Object { Test-RecordFile $cls $_.Name } |
            Where-Object { $Ids.Count -eq 0 -or $Ids -contains $_.BaseName } |
            Where-Object { Test-PendingStatus (Get-RecordStatus $_.FullName $cls) $cls } |
            Sort-Object Name)
    }
    $age = '—'
    if ($pending.Count -gt 0) {
        $oldest = $pending | Sort-Object { Get-DraftDate $_ } | Select-Object -First 1
        $days = [int][math]::Floor(($Now - (Get-DraftDate $oldest)).TotalDays)
        $age = "${days}d ($($oldest.FullName))"
    }
    $Total += $pending.Count
    Write-Output "${cls}: $($pending.Count) (oldest pending age: $age)"
    $Out[$cls] = "$($pending.Count)"
    $Out["${cls}_ids"] = (@($pending | ForEach-Object { $_.BaseName }) -join ' ')
    # change-publish takes bare slugs (ChDR-<slug> → <slug>), bash twin parity.
    if ($cls -eq 'chdr') {
        $Out['chdr_slugs'] = (@($pending | ForEach-Object { $_.BaseName.Substring(5) }) -join ' ')
    }
}
Write-Output "total pending: $Total"
if ($Total -eq 0) {
    Write-Output 'no pending drafts — nothing to clarify'
}
$Out['total'] = "$Total"
if ($env:ADLC_STEP_OUTPUT) {
    $Out | ConvertTo-Json -Compress | Set-Content -Path $env:ADLC_STEP_OUTPUT -Encoding utf8
}
