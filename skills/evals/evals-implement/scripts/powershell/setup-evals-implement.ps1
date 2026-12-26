#!/usr/bin/env pwsh
# setup-evals-implement.ps1 — Setup for evals-init (self-contained)
$ErrorActionPreference = "Stop"

function Resolve-ProjectRoot {
    # Parity with the bash twin: resolve from the CALLER's cwd, not the
    # script location — the script lives in the skills tree, the project
    # is wherever the user (or a test) invoked it.
    $dir = (Get-Location).Path
    while ($dir -ne "") {
        if (Test-Path (Join-Path $dir ".adlc")) { return $dir }
        $parent = Split-Path $dir -Parent
        if ($parent -eq $dir) { break }
        $dir = $parent
    }
    $gitRoot = git rev-parse --show-toplevel 2>$null
    if ($gitRoot) { return $gitRoot }
    return (Get-Location).Path
}

function Resolve-TeamAiDirectives {
    param([string]$ProjectRoot)
    $td = $env:TEAM_AI_DIRECTIVES
    if ($td) { return $td }
    # a relative value is relative to the project root
    $initOpts = Join-Path $ProjectRoot ".adlc/init-options.json"
    if (Test-Path $initOpts) {
        try {
            $v = (Get-Content $initOpts -Raw | ConvertFrom-Json).team_ai_directives
            if ($v) {
                if ([System.IO.Path]::IsPathRooted($v) -or $v.StartsWith('~')) { return $v }
                return (Join-Path $ProjectRoot ($v -replace '^\./', ''))
            }
        } catch {}
    }
    return (Join-Path $ProjectRoot "team-ai-directives")
}

function Resolve-Branch {
    $b = git branch --show-current 2>$null
    if ($b) { return $b }
    return "unknown"
}

$ProjectRoot = Resolve-ProjectRoot
$TeamAiDirectives = Resolve-TeamAiDirectives $ProjectRoot
$Branch = Resolve-Branch

$result = @{
    REPO_ROOT = $ProjectRoot
    TEAM_AI_DIRECTIVES = $TeamAiDirectives
    BRANCH = $Branch
}

$result | ConvertTo-Json -Compress