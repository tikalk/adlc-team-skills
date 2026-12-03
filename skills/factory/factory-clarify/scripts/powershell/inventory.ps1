#!/usr/bin/env pwsh
# inventory.ps1 — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin of bash/inventory.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: inventory.ps1 [drafts-dir] [record-id ...]   (default dir: .adlc/drafts)
#        $env:RECORD_IDS = "ADR-x CDR-y"; inventory.ps1
#
# Counts *.md drafts whose frontmatter `status:` is `proposed`, `draft` or
# absent; index files (adr.md, cdr.md, chdr.md, pdr.md) are never drafts.
# Age comes from frontmatter `date:`, else the file mtime. When
# $env:ADLC_STEP_OUTPUT is set, writes string-valued per-class counts and ids.

$ErrorActionPreference = 'Stop'

$Dir = '.adlc/drafts'
$Rest = @($args)
if ($Rest.Count -ge 1 -and (Test-Path $Rest[0] -PathType Container)) {
    $Dir = $Rest[0]
    $Rest = @($Rest | Select-Object -Skip 1)
}
$Ids = @((($Rest -join ' ') + ' ' + $env:RECORD_IDS) -split '[,\s]+' | Where-Object { $_ })
$Classes = @('adr', 'pdr', 'cdr', 'chdr', 'evals')
$Indexes = @('adr.md', 'cdr.md', 'chdr.md', 'pdr.md')

function Get-FrontmatterField([string]$Path, [string]$Key) {
    $lines = Get-Content -Path $Path -TotalCount 40
    if ($lines.Count -eq 0 -or $lines[0] -ne '---') { return '' }
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -eq '---') { break }
        if ($lines[$i].StartsWith("${Key}:")) {
            $v = $lines[$i].Substring($Key.Length + 1) -replace '#.*$', ''
            return $v.Trim().Trim('"')
        }
    }
    return ''
}

function Get-DraftDate($File) {
    $d = Get-FrontmatterField $File.FullName 'date'
    $parsed = [datetime]::MinValue
    if ($d -and [datetime]::TryParse($d, [ref]$parsed)) { return $parsed }
    return $File.LastWriteTime
}

$Now = Get-Date
$Total = 0
$Out = [ordered]@{}
foreach ($cls in $Classes) {
    $pending = @()
    $clsDir = Join-Path $Dir $cls
    if (Test-Path $clsDir) {
        $pending = @(Get-ChildItem -Path $clsDir -Filter '*.md' -File |
            Where-Object { $Indexes -notcontains $_.Name } |
            Where-Object { $Ids.Count -eq 0 -or $Ids -contains $_.BaseName } |
            Where-Object { @('', 'proposed', 'draft') -contains (Get-FrontmatterField $_.FullName 'status').ToLower() } |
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
}
Write-Output "total pending: $Total"
if ($Total -eq 0) {
    Write-Output 'no pending drafts — nothing to clarify'
}
$Out['total'] = "$Total"
if ($env:ADLC_STEP_OUTPUT) {
    $Out | ConvertTo-Json -Compress | Set-Content -Path $env:ADLC_STEP_OUTPUT -Encoding utf8
}
