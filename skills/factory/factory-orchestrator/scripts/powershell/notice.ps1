# factory-orchestrator session_start notice — PowerShell twin of scripts/bash/notice.sh.
# Static text, no dependencies, never blocks the session.
#
# Opt-out: ADLC_ORCHESTRATOR_MODE=suggest  -> only suggest the skill once
#          ADLC_ORCHESTRATOR_MODE=off      -> print nothing
#          unset / anything else           -> auto (default)

if ($env:ADLC_EVENT -and $env:ADLC_EVENT -ne "session_start") { exit 0 }

$mode = if ($env:ADLC_ORCHESTRATOR_MODE) { $env:ADLC_ORCHESTRATOR_MODE } else { "auto" }
if ($mode -eq "off") { exit 0 }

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
- When the user's request is factory work (build, change or fix something; a CI failure; review findings; a merge; a reply to a factory question), invoke the `factory-orchestrator` skill yourself before acting, and say so in one line. Do not ask the user to run it.
- Do not invoke it for plain questions, explanations or chat; answer those directly.
- If the user says not to use the factory for a request, do not invoke it for that request. To turn auto-routing off, set `ADLC_ORCHESTRATOR_MODE=suggest` (suggest only) or `off` (silent).
'@
}
exit 0
