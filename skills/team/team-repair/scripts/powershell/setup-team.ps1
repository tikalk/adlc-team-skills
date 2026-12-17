param(
    [switch]$Json
)

###############################################################################
# Inline path resolution (matches team setup scripts)
###############################################################################

$ProjectRoot = if ($env:PROJECT_ROOT) { $env:PROJECT_ROOT } else {
    try { (git rev-parse --show-toplevel 2>$null) } catch { $null }
}
if (-not $ProjectRoot) { $ProjectRoot = (Get-Location).Path }

$Branch = if ($env:BRANCH) { $env:BRANCH } else {
    try { (git branch --show-current 2>$null) } catch { 'unknown' }
}
if (-not $Branch) { $Branch = 'unknown' }

# Resolve team directives: env var → init-options.local.json → init-options.json → default
$TeamAiDirectives = $env:TEAM_AI_DIRECTIVES
if (-not $TeamAiDirectives) {
    # local file (untracked) wins over the tracked one; a relative value is relative to the project root
    foreach ($name in 'init-options.local.json', 'init-options.json') {
        $InitOptions = Join-Path $ProjectRoot ".adlc/$name"
        if (-not (Test-Path $InitOptions)) { continue }
        try {
            $v = (Get-Content $InitOptions -Raw | ConvertFrom-Json).team_ai_directives
        } catch {
            $v = ""
        }
        if ($v) {
            if (-not ([System.IO.Path]::IsPathRooted($v) -or $v.StartsWith('~'))) { $v = Join-Path $ProjectRoot ($v -replace '^\./', '') }
            $TeamAiDirectives = $v
            break
        }
    }
}
if (-not $TeamAiDirectives) {
    $TeamAiDirectives = Join-Path $ProjectRoot "team-ai-directives"
}

if ($Json) {
    @{ REPO_ROOT = $ProjectRoot; TEAM_AI_DIRECTIVES = $TeamAiDirectives; BRANCH = $Branch } | ConvertTo-Json -Compress
} else {
    "REPO_ROOT=$ProjectRoot"
    "TEAM_AI_DIRECTIVES=$TeamAiDirectives"
    "BRANCH=$Branch"
}
