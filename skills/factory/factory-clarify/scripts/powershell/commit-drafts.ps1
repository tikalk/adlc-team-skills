#!/usr/bin/env pwsh
# commit-drafts.ps1 — commit one class's draft rulings before its context gate (adlc-workspace#33).
# PowerShell twin of bash/commit-drafts.sh. One behavior, two platform scripts;
# keep in lockstep.
#
# Usage: commit-drafts.ps1 <class>   (adr | pdr | cdr | chdr | evals; cwd = project root)
# Commits exactly the class's gate glob; idempotent (nothing changed → no commit).

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ledger-lib.ps1')

if ($args.Count -lt 1) { Write-Error 'usage: commit-drafts.ps1 <adr|pdr|cdr|chdr|evals>'; exit 2 }
$Class = $args[0]
if (-not $LedgerPrefixes.ContainsKey($Class)) { [Console]::Error.WriteLine("commit-drafts: unknown class '$Class'"); exit 2 }
$Spec = ":(glob)$(Get-RecordGlob $Class)"

& git add -A -- $Spec
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& git diff --cached --quiet -- $Spec
if ($LASTEXITCODE -eq 0) {
    Write-Output "${Class}: no draft changes to commit"
    exit 0
}
& git commit -q -m "docs(${Class}): record factory-clarify rulings" -- $Spec
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Output "${Class}: committed draft rulings at $(& git rev-parse --short HEAD)"
