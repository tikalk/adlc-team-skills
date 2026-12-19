#!/usr/bin/env pwsh
# check-gitignore.ps1 — pin the R7 gitignore allowlist in this repo's .gitignore.
#
# PowerShell twin of scripts/bash/check-gitignore.sh (same contract, same exit
# codes: 1 on any failure, 0 with "R7 gitignore allowlist: OK" on success).
# Fails when:
#   1. a rule of the canonical allowlist is missing (a workspace --init setup
#      would add it, leaving .gitignore dirty in every runner pod);
#   2. new machine runtime state under .adlc/ is not ignored;
#   3. a tracked R7 exception (or this repo's own tracked exceptions, passed
#      via -Tracked with exact paths) is ignored;
#   4. a tracked file is ignored.
# The canonical list is dot-sourced from paths.ps1 next to this script;
# otherwise only checks 2-4 run (with workspace-specific tracked exceptions
# still enforced via $env:ADLC_TRACKED_EXCEPTIONS or -Tracked).
param(
    [string[]]$Tracked = @()
)
$ErrorActionPreference = "Stop"

$RepoRoot = (& git rev-parse --show-toplevel 2>$null).Trim()
if (-not $RepoRoot) { Write-Error "not inside a git repository"; exit 1 }
Set-Location $RepoRoot

$script:Fail = 0
function Bad([string]$msg) { Write-Error "FAIL: $msg" -ErrorAction Continue; $script:Fail = 1 }

$PathsPs1 = Join-Path $PSScriptRoot "paths.ps1"
if (Test-Path $PathsPs1) {
    . $PathsPs1
    $gitignore = Get-Content ".gitignore" -ErrorAction SilentlyContinue
    foreach ($rule in $GITIGNORE_RULES_ALLOWLIST) {
        if ($gitignore -notcontains $rule) { Bad "R7 rule missing from .gitignore: $rule" }
    }
} else {
    Write-Warning "note: $PathsPs1 not checked out; skipping the verbatim-rule check"
}

$RuntimePaths = @(
    ".adlc/workflows/runs/new-run/state.json",
    ".adlc/architect/other.json",
    ".adlc/worktrees/x/file",
    ".adlc/workspaces/x",
    ".adlc/evals/results/r.json",
    ".adlc/team-levelup-report.md",
    ".adlc/memory/index.json"
)
foreach ($p in $RuntimePaths) {
    & git check-ignore -q --no-index $p 2>$null
    if ($LASTEXITCODE -ne 0) { Bad "runtime path not ignored: $p" }
}

# Workspace-specific tracked exceptions: exact repo-relative paths that must
# stay tracked in THIS repo (R7 allows per-repo extensions). Core R7 ones are
# always enforced; -Tracked / $env:ADLC_TRACKED_EXCEPTIONS only ADDS repo ones.
$CoreTracked = @(
    ".adlc/init-options.json",
    ".adlc/workspace.yml",
    ".adlc/drafts/adr/ADR-1.md",
    ".adlc/evals/suite.yml",
    ".adlc/memory/evals/holdout.json",
    ".adlc/issues-provider.yml",
    ".adlc/architect/state.json"
)
$ExtraTracked = @($Tracked)
if ($env:ADLC_TRACKED_EXCEPTIONS) {
    $ExtraTracked += @($env:ADLC_TRACKED_EXCEPTIONS -split '\s+' | Where-Object { $_ -ne "" })
}
foreach ($p in ($CoreTracked + $ExtraTracked)) {
    & git check-ignore -q --no-index $p 2>$null
    if ($LASTEXITCODE -eq 0) { Bad "tracked exception is ignored: $p" }
}

$TrackedIgnored = (& git ls-files -ci --exclude-standard 2>$null) -join " "
if ($TrackedIgnored -ne "") { Bad "tracked files are ignored: $TrackedIgnored" }

if ($script:Fail -eq 0) { Write-Output "R7 gitignore allowlist: OK" }
exit $script:Fail
