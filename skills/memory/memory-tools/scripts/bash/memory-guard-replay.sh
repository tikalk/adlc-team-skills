#!/usr/bin/env bash
# memory-guard-replay.sh — Layer 5 pre-activation trace simulation.
#
# Replays a recorded pre-tool-use call trace (JSONL) against a compiled policy
# bundle and reports how many calls WOULD have been denied — use before
# flipping .hooks.json from log-only to enforce.
#
# Usage:
#   memory-guard-replay.sh --trace <calls.jsonl> --bundle <memory-guard.yml>
#
# stdin trace lines: {"tool":..., "path":..., "command":..., ...}
# Output (jq -n, single line): {"total":N,"would_deny":n,"denied":[...]}
#   denied[i] = {"index":<0-based line>, "call":<original JSON>, "reason":...}
# Exit codes: 0 ok, 2 infra error (missing bundle, unreadable trace).
#
# The matcher is sourced from memory-guard.sh so the replay and the live guard
# can never diverge.
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-guard.sh
source "$_SCRIPT_DIR/memory-guard.sh"

usage() {
  echo "usage: memory-guard-replay.sh --trace <calls.jsonl> --bundle <memory-guard.yml>" >&2
}

TRACE=""
BUNDLE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --trace) TRACE="${2:-}"; shift 2 ;;
    --bundle) BUNDLE="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

[ -n "$TRACE" ] && [ -n "$BUNDLE" ] || { usage; exit 2; }
[ -f "$BUNDLE" ] || { echo "error: bundle not found: $BUNDLE" >&2; exit 2; }
[ -f "$TRACE" ] || { echo "error: trace not found: $TRACE" >&2; exit 2; }

# Detect malformed JSONL lines so they are skipped, not counted.
# mg_match handles them (empty fields -> allow), but they must not inflate
# the total: only lines jq can parse are replayed.
_denied_json=""
total=0
would_deny=0
idx=0
while IFS= read -r line || [ -n "$line" ]; do
  idx=$((idx + 1))
  # entry "index" is the 0-based raw line number in the trace file.
  [ -n "$line" ] || continue
  if ! printf '%s' "$line" | jq -e . >/dev/null 2>&1; then
    continue
  fi
  total=$((total + 1))
  call_json="$(printf '%s' "$line" | jq -c .)"
  verdict="$(MG_WITH_ID=1 mg_match "$call_json" "$BUNDLE")"
  decision="$(printf '%s' "$verdict" | jq -r '.decision')"
  if [ "$decision" = "deny" ]; then
    would_deny=$((would_deny + 1))
    reason="$(printf '%s' "$verdict" | jq -r '.reason')"
    cid="$(printf '%s' "$verdict" | jq -r '.id')"
    entry="$(jq -nc --argjson idx "$((idx - 1))" --argjson call "$call_json" \
      --arg reason "$reason" --arg id "$cid" \
      '{index:$idx, call:$call, reason:$reason, id:$id}')"
    if [ -z "$_denied_json" ]; then
      _denied_json="$entry"
    else
      _denied_json="$_denied_json,$entry"
    fi
  fi
done < "$TRACE"

jq -nc --argjson total "$total" --argjson deny "$would_deny" \
  --argjson denied "[$_denied_json]" \
  '{total:$total, would_deny:$deny, denied:$denied}'
