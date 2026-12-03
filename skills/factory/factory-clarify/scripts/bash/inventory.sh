#!/usr/bin/env bash
# inventory.sh — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin: scripts/powershell/inventory.ps1.
#
# Usage: inventory.sh [drafts-dir]   (default: .adlc/drafts)
#
# Scans .adlc/drafts/{adr,pdr,cdr,chdr,evals}/, counts *.md files excluding
# index files (adr.md, cdr.md, chdr.md, pdr.md — never drafts), prints one
# pending-by-class table with the oldest pending file's age per class.
# Empty drafts → all zeros, exit 0, no gate opened.
set -euo pipefail

dir="${1:-.adlc/drafts}"
classes="adr pdr cdr chdr evals"
indexes="adr.md cdr.md chdr.md pdr.md"

is_index() {
  case " $indexes " in *" $1 "*) return 0;; *) return 1;; esac
}

total=0
for cls in $classes; do
  count=0
  oldest=""
  oldest_age="—"
  if [ -d "$dir/$cls" ]; then
    while IFS= read -r f; do
      base="$(basename "$f")"
      is_index "$base" && continue
      count=$((count + 1))
      if [ -z "$oldest" ] || [ "$f" -ot "$oldest" ]; then oldest="$f"; fi
    done < <(find "$dir/$cls" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort)
    if [ -n "$oldest" ]; then
      oldest_age="$(( ($(date +%s) - $(stat -c %Y "$oldest" 2>/dev/null || stat -f %m "$oldest" 2>/dev/null || echo 0)) / 86400 ))d ($oldest)"
    fi
  fi
  total=$((total + count))
  printf '%s: %d (oldest pending age: %s)\n' "$cls" "$count" "$oldest_age"
done
printf 'total pending: %d\n' "$total"
if [ "$total" -eq 0 ]; then
  echo "no pending drafts — nothing to clarify, no gate opened"
fi
