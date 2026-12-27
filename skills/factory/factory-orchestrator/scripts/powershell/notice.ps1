# factory-orchestrator session_start notice — PowerShell twin of scripts/bash/notice.sh.
# Static text, no dependencies, never blocks the session.
#
# Prints only in a factory-wired repo: .adlc/issues-provider.yml exists in the
# project root (CWD) or in its workspace root (nearest ancestor with
# .gitmodules). Silent in unattended factory runs (ADLC_RUN_ID set).
#
# Opt-out: ADLC_ORCHESTRATOR_MODE=suggest  -> only suggest the skill once
#          ADLC_ORCHESTRATOR_MODE=off      -> print nothing
#          unset / anything else           -> auto (default; scoped to
#                                             tracked/mid-lifecycle factory work)

if ($env:ADLC_EVENT -and $env:ADLC_EVENT -ne "session_start") { exit 0 }

# Unattended factory runs have no developer to route; they need no notice.
if ($env:ADLC_RUN_ID) { exit 0 }

$mode = if ($env:ADLC_ORCHESTRATOR_MODE) { $env:ADLC_ORCHESTRATOR_MODE } else { "auto" }
if ($mode -eq "off") { exit 0 }

# Factory-wired check: the repo itself, else the workspace root.
function Test-FactoryWired {
    if (Test-Path -LiteralPath (Join-Path '.adlc' 'issues-provider.yml') -PathType Leaf) { return $true }
    $dir = (Get-Location).Path
    while ($dir) {
        if (Test-Path -LiteralPath (Join-Path $dir '.gitmodules')) {
            return (Test-Path -LiteralPath (Join-Path (Join-Path $dir '.adlc') 'issues-provider.yml') -PathType Leaf)
        }
        $parent = Split-Path -Parent $dir
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $false
}
if (-not (Test-FactoryWired)) { exit 0 }

@'
## Software factory available

The `factory-orchestrator` skill is installed: the front door of the software factory. It takes work at any stage (a new request or idea, a CI failure on a delivered PR, review findings, a merge, a reply to a factory question) and routes it to the factory skill that owns that stage.

'@

if ($mode -eq "suggest") {
@'
- When the user's request is factory work and they did not invoke the skill, suggest it once, in one line: `/factory-orchestrator` (Claude Code, opencode) or `$factory-orchestrator` (Codex).
- Do not mention it for unrelated requests, and do not repeat the suggestion after the user declines.
'@
} else {
@'
- When the user's request is tracked or mid-lifecycle factory work (an issue, PR or MR reference; a CI failure; review findings; a merge; a reply to a factory question; or a worklist, release or cleanup request), invoke the `factory-orchestrator` skill yourself before acting, and state in one line what the factory is handling. Do not ask the user to run it.
- For untracked build, change or fix requests (no issue, PR or MR reference), do not auto-invoke `factory-orchestrator`; work directly and, if the change looks substantial enough to track, offer it once in one line: `/factory-orchestrator` (Claude Code, opencode) or `$factory-orchestrator` (Codex).
- Do not invoke or suggest it for plain questions, explanations or chat; answer those directly.
- If the user says not to use the factory for a request, do not invoke or suggest it for that request. To switch modes, set `ADLC_ORCHESTRATOR_MODE=suggest` (suggest only) or `off` (silent).
'@
}
exit 0
