#!/usr/bin/env bash
# factory-orchestrator session_start notice — tells the agent the factory
# front door exists and that work requests route through it by default.
# Static text, no dependencies, never blocks the session.
#
# Prints only in a factory-wired repo: .adlc/issues-provider.yml exists in the
# project root (CWD) or in its workspace root (nearest ancestor with
# .gitmodules). Silent in unattended factory runs (ADLC_RUN_ID set).
#
# Opt-out: ADLC_ORCHESTRATOR_MODE=suggest  -> only suggest the skill once
#          ADLC_ORCHESTRATOR_MODE=off      -> print nothing
#          unset / anything else           -> auto (default)
set -u

# Only speak on session start; stay silent for any other event.
if [[ -n "${ADLC_EVENT:-}" && "${ADLC_EVENT}" != "session_start" ]]; then
  exit 0
fi

# Unattended factory runs have no developer to route; they need no notice.
[[ -n "${ADLC_RUN_ID:-}" ]] && exit 0

mode="${ADLC_ORCHESTRATOR_MODE:-auto}"
[[ "$mode" == "off" ]] && exit 0

# Factory-wired check: the repo itself, else the workspace root.
factory_wired() {
  [[ -f ".adlc/issues-provider.yml" ]] && return 0
  local dir="$PWD"
  while [[ -n "$dir" && "$dir" != "/" ]]; do
    if [[ -e "$dir/.gitmodules" ]]; then
      [[ -f "$dir/.adlc/issues-provider.yml" ]] && return 0
      return 1
    fi
    dir="$(dirname "$dir")"
  done
  return 1
}
factory_wired || exit 0

cat <<'EOF'
## Software factory available

The `factory-orchestrator` skill is installed: the front door of the software factory. It takes work at any stage (a new request or idea, a CI failure on a delivered PR, review findings, a merge, a reply to a factory question) and routes it to the factory skill that owns that stage.

EOF

if [[ "$mode" == "suggest" ]]; then
  cat <<'EOF'
- When the user's request is factory work and they did not invoke the skill, suggest it once, in one line: `/factory-orchestrator` (Claude Code, opencode) or `$factory-orchestrator` (Codex).
- Do not mention it for unrelated requests, and do not repeat the suggestion after the user declines.
EOF
else
  cat <<'EOF'
- When the user's request is factory work (build, change or fix something; a CI failure; review findings; a merge; a reply to a factory question), invoke the `factory-orchestrator` skill yourself before acting, and say so in one line. Do not ask the user to run it.
- Do not invoke it for plain questions, explanations or chat; answer those directly.
- If the user says not to use the factory for a request, do not invoke it for that request. To turn auto-routing off, set `ADLC_ORCHESTRATOR_MODE=suggest` (suggest only) or `off` (silent).
EOF
fi
exit 0
