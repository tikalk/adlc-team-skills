#!/usr/bin/env bash
# select-records.sh — filter a drafts tree to explicit record IDs (adlc-workspace#33).
# PowerShell twin: scripts/powershell/select-records.ps1.
#
# Usage: select-records.sh [drafts-dir] <id> [<id> ...]
#
# Prints the absolute-ish paths of files under drafts-dir whose basename
# (minus .md) matches one of the requested IDs, one per line. No IDs →
# drains everything (all draft files, index files still excluded). Matching
# is exact on the stem; nothing else is emitted.
set -euo pipefail

dir="${1:-.adlc/drafts}"
if [ "${1:-}" != "" ] && [ -d "${1:-}" ]; then shift; else dir=".adlc/drafts"; fi

list_all() {
  find "$dir" -maxdepth 2 -name '*.md' -type f 2>/dev/null | sort | while IFS= read -r f; do
    case " $(basename "$f") " in
      *' adr.md '*|*' cdr.md '*|*' chdr.md '*|*' pdr.md '*) continue;;
    esac
    printf '%s\n' "$f"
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
