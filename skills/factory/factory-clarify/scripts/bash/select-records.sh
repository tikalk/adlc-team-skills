#!/usr/bin/env bash
# select-records.sh — filter a drafts tree to explicit record IDs (adlc-workspace#33).
# PowerShell twin: scripts/powershell/select-records.ps1.
#
# Usage: select-records.sh [drafts-dir] <id> [<id> ...]
#
# Prints the paths of record files under drafts-dir/{adr,pdr,cdr,chdr,evals}/
# (ledger-lib.sh naming: ADR-/PDR-/CDR-/ChDR-/EVAL-*.md) whose stem matches
# one of the requested IDs, one per line. No IDs → drains everything (every
# record file; index and other non-record files never listed). Matching is
# exact on the stem; nothing else is emitted.
set -euo pipefail
# shellcheck source=ledger-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ledger-lib.sh"

dir="${1:-.adlc/drafts}"
if [ "${1:-}" != "" ] && [ -d "${1:-}" ]; then shift; else dir=".adlc/drafts"; fi

list_all() {
  local cls
  for cls in $ledger_classes; do
    [ -d "$dir/$cls" ] || continue
    find "$dir/$cls" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort | while IFS= read -r f; do
      is_record_file "$cls" "$(basename "$f")" && printf '%s\n' "$f"
    done
  done
}

if [ "$#" -eq 0 ]; then
  list_all
  exit 0
fi

wanted="$*"
list_all | while IFS= read -r f; do
  stem="$(basename "$f" .md)"
  case " $wanted " in *" $stem "*) printf '%s\n' "$f";; esac
done
