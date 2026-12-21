# factory-orchestrator session_start notice — PowerShell twin of scripts/bash/notice.sh.
# Static text, no dependencies, never blocks the session.

if ($env:ADLC_EVENT -and $env:ADLC_EVENT -ne "session_start") { exit 0 }

@'
## Software factory available

The `factory-orchestrator` skill is installed: the front door of the software factory. It takes work at any stage (a new request or idea, a CI failure on a delivered PR, review findings, a merge, a reply to a factory question) and routes it to the factory skill that owns that stage.

- When the user's request is factory work and they did not invoke the skill, suggest it once, in one line: `/factory-orchestrator` (Claude Code, opencode) or `$factory-orchestrator` (Codex).
- Do not mention it for unrelated requests, and do not repeat the suggestion after the user declines.
'@
exit 0
