#!/usr/bin/env bash
# alignment-report.sh — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin: scripts/powershell/alignment-report.ps1.
#
# Usage: alignment-report.sh [repo-root]   (default: .)
#
# Compares the newest accepted record under docs/adlc/memory/{adr,pdr}/
# (dual-read: docs/adlc/memory first, legacy .adlc/memory fallback) against
# the compiled AD.md / PRD.md mtimes. A newer accepted ADR → the AD.md
# factory-intent architecture-lane refresh (workflow-architecture.yml); a
# newer accepted PDR → the PRD.md factory-intent product-lane refresh
# (workflow-product.yml). Reports only — never writes AD.md or PRD.md.
set -euo pipefail

root="${1:-.}"
mem="$root/docs/adlc/memory"
[ -d "$mem" ] || mem="$root/.adlc/memory"

newest() {
  local d="$1" latest=""
  [ -d "$d" ] || { echo ""; return 0; }
  while IFS= read -r f; do
    if [ -z "$latest" ] || [ "$f" -nt "$latest" ]; then latest="$f"; fi
  done < <(find "$d" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort)
  printf '%s' "$latest"
}

report_lane() {
  local class="$1" compiled="$2" lane="$3"
  local latest
  latest="$(newest "$mem/$class")"
  [ -n "$latest" ] || { echo "$class: no accepted records — $compiled fresh"; return 0; }
  if [ ! -f "$root/$compiled" ]; then
    echo "$class: $compiled missing — run factory-intent $lane refresh after accepting $(basename "$latest")"
    return 0
  fi
  if [ "$latest" -nt "$root/$compiled" ]; then
    echo "$class: $(basename "$latest") accepted newer than $compiled → $compiled stale — run factory-intent $lane refresh ($lane)"
  else
    echo "$class: $compiled fresh (newest accepted: $(basename "$latest"))"
  fi
}

report_lane adr AD.md workflow-architecture.yml
report_lane pdr PRD.md workflow-product.yml
echo "factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)"
