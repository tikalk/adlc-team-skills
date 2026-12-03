#!/usr/bin/env bash
# alignment-report.sh — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin: scripts/powershell/alignment-report.ps1.
#
# Usage: alignment-report.sh [repo-root]   (default: .)
#
# Compares the newest accepted record under docs/adlc/memory/{adr,pdr}/
# (dual-read: docs/adlc/memory first, legacy .adlc/memory fallback) against
# the compiled docs/adlc/architect/AD.md and docs/adlc/product/PRD.md
# mtimes. A newer accepted ADR → the factory-intent architecture-lane
# refresh (workflow-architecture.yml); a newer accepted PDR → the
# factory-intent product-lane refresh (workflow-product.yml). Index files
# (adr.md, pdr.md) are regenerated, not accepted, and are ignored. Reports
# only — never writes AD.md or PRD.md.
set -euo pipefail

root="${1:-.}"
mem="$root/docs/adlc/memory"
[ -d "$mem" ] || mem="$root/.adlc/memory"

newest() {
  local d="$1" latest=""
  [ -d "$d" ] || { echo ""; return 0; }
  while IFS= read -r f; do
    case "$(basename "$f")" in adr.md|pdr.md) continue;; esac
    if [ -z "$latest" ] || [ "$f" -nt "$latest" ]; then latest="$f"; fi
  done < <(find "$d" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort)
  printf '%s' "$latest"
}

report_lane() {
  local class="$1" compiled="$2" lane="$3"
  local latest name
  name="$(basename "$compiled")"
  latest="$(newest "$mem/$class")"
  [ -n "$latest" ] || { echo "$class: no accepted records — $name fresh"; return 0; }
  if [ ! -f "$root/$compiled" ]; then
    echo "$class: $compiled missing — run the factory-intent $lane refresh to compile it"
    return 0
  fi
  if [ "$latest" -nt "$root/$compiled" ]; then
    echo "$class: $(basename "$latest") accepted newer than $name → $name stale — run the factory-intent $lane refresh"
  else
    echo "$class: $name fresh (newest accepted: $(basename "$latest"))"
  fi
}

report_lane adr docs/adlc/architect/AD.md "architecture-lane (workflow-architecture.yml)"
report_lane pdr docs/adlc/product/PRD.md "product-lane (workflow-product.yml)"
echo "factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)"
