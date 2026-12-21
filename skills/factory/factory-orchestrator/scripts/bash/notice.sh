#!/usr/bin/env bash
# factory-orchestrator session_start notice — tells the agent the factory
# front door exists so it can point the developer to it when a request is
# factory work. Static text, no dependencies, never blocks the session.
set -u

# Only speak on session start; stay silent for any other event.
if [[ -n "${ADLC_EVENT:-}" && "${ADLC_EVENT}" != "session_start" ]]; then
  exit 0
fi

cat <<'EOF'
## Software factory available

The `factory-orchestrator` skill is installed: the front door of the software factory. It takes work at any stage (a new request or idea, a CI failure on a delivered PR, review findings, a merge, a reply to a factory question) and routes it to the factory skill that owns that stage.

- When the user's request is factory work and they did not invoke the skill, suggest it once, in one line: `/factory-orchestrator` (Claude Code, opencode) or `$factory-orchestrator` (Codex).
- Do not mention it for unrelated requests, and do not repeat the suggestion after the user declines.
EOF
exit 0
