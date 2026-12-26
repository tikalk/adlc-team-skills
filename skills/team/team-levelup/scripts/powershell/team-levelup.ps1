# team-levelup.ps1 — Session-end & two-stage CDR lifecycle entry point
# (PowerShell twin of bash/team-levelup.sh; one behavior, two platform scripts.)
$ErrorActionPreference = 'Stop'
$script:ErrorView = 'ConciseView'

$SCRIPT_DIR = $PSScriptRoot
. (Join-Path $SCRIPT_DIR 'helpers.ps1')

function Show-Usage {
    param([bool]$ToStdErr = $false)
    $msg = @"
usage: team-levelup.ps1 [--setup]
       team-levelup.ps1 --promote-local <draft-file> --sub-system <sub-system> --scope <project|org-candidate> [--verifier <human:id>]
       team-levelup.ps1 --list-upstream
       team-levelup.ps1 --mint-cdr <title> [namespace] [directives-dir]
"@
    if ($ToStdErr) {
        [Console]::Error.WriteLine($msg)
    } else {
        Write-Output $msg
    }
}

if ($args.Count -ge 1) {
    $first = [string]$args[0]
    switch ($first) {
        '--setup' {
            Output-Json
            exit 0
        }
        '--promote-local' {
            $rest = if ($args.Count -gt 1) { [string[]]$args[1..($args.Count - 1)] } else { @() }
            $rc = Invoke-PromoteLocalCdr -CliArgs $rest
            exit $rc
        }
        '--list-upstream' {
            Resolve-TlBaseDirs
            Write-Output (Get-UpstreamCandidatesJson -CdrDir $script:PROJECT_CDR_DIR)
            exit 0
        }
        '--mint-cdr' {
            $null = Resolve-TeamLevelupPaths
            $t = if ($args.Count -ge 2) { [string]$args[1] } else { '' }
            $ns = if ($args.Count -ge 3) { [string]$args[2] } else { '' }
            $td = if ($args.Count -ge 4) { [string]$args[3] } else { '' }
            $res = Get-MintCdrSlug -Title $t -Namespace $ns -Td $td
            if (-not $res) { exit 1 }
            Write-Output $res
            exit 0
        }
        { $_ -in @('-h', '--help') } {
            Show-Usage -ToStdErr $false
            exit 0
        }
        { $_ -in @('--sub-system', '--scope', '--verifier', '--draft') } {
            $rc = Invoke-PromoteLocalCdr -CliArgs ([string[]]$args)
            exit $rc
        }
        default {
            [Console]::Error.WriteLine("ERROR: unknown argument: $first")
            Show-Usage -ToStdErr $true
            exit 2
        }
    }
}

# Resolve paths (function sets the script-scoped globals directly; output is
# informational only — never eval it)
$null = Resolve-TeamLevelupPaths

if (-not $script:TEAM_AI_DIRECTIVES -or -not (Test-Path -LiteralPath $script:TEAM_AI_DIRECTIVES -PathType Container)) {
    [Console]::Error.WriteLine('Team AI directives repository not configured.')
    [Console]::Error.WriteLine('Run: /team-setup')
    exit 1
}

# Ensure adlc orphan branch exists
Ensure-AdlcBranch $script:TEAM_AI_DIRECTIVES

# Output setup info
Write-Output "ADLC_BRANCH=$($script:ADLC_BRANCH)"
Write-Output "TEAM_AI_DIRECTIVES=$($script:TEAM_AI_DIRECTIVES)"
Write-Output "LOCAL_CDR_DRAFTS_DIR=$($script:LOCAL_CDR_DRAFTS_DIR)"
Write-Output "PROJECT_CDR_DIR=$($script:PROJECT_CDR_DIR)"
