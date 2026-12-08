#!/usr/bin/env bash
# alignment-report.sh — name which compiled docs accepted records make stale (adlc-workspace#33).
# PowerShell twin: scripts/powershell/alignment-report.ps1.
#
# Usage: alignment-report.sh [repo-root]   (default: .)
#
# Accepted records are read from BOTH places the decision model keeps them:
# the drafts the class gates just approved (.adlc/drafts/{adr,pdr}/ —
# accepted in place until the factory-intent refresh promotes them) and the
# promoted memory (docs/adlc/memory/{adr,pdr}/, legacy .adlc/memory
# fallback). Only record files (ADR-*/PDR-*.md) whose frontmatter status is
# accepted per ledger-lib.sh count; superseded, rejected and pending records
# never mark a document stale.
#
# Time of a file: its last commit time when it is tracked and unmodified
# (stable across clones and checkouts), else its mtime (uncommitted work is
# as new as it looks). In a shallow clone a tie is reported as unknown, not
# fresh. A record newer than the compiled
# docs/adlc/architect/AD.md (ADR) or docs/adlc/product/PRD.md (PDR) names
# the factory-intent lane refresh. Reports only — never writes AD.md or PRD.md.
set -euo pipefail
# shellcheck source=ledger-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ledger-lib.sh"

# Absolute root: file paths below are built from it and passed to `git -C
# "$root"`, which would re-resolve a relative path against itself.
root="$(cd "${1:-.}" && pwd)"
shallow=false
[ "$(git -C "$root" rev-parse --is-shallow-repository 2>/dev/null || true)" = true ] && shallow=true
mem="$root/docs/adlc/memory"
[ -d "$mem" ] || mem="$root/.adlc/memory"

file_time() { # path → epoch seconds (commit time when tracked + clean, else mtime)
  local f="$1" t=""
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    && git -C "$root" ls-files --error-unmatch -- "$f" >/dev/null 2>&1 \
    && git -C "$root" diff --quiet HEAD -- "$f" 2>/dev/null; then
    t="$(git -C "$root" log -1 --format=%ct -- "$f" 2>/dev/null || true)"
  fi
  [ -n "$t" ] || t="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)"
  echo "$t"
}

newest_accepted() { # class → "epoch<TAB>path" of the newest accepted record, or ""
  local cls="$1" d f best="" best_t=-1 t
  for d in "$root/.adlc/drafts/$cls" "$mem/$cls"; do
    [ -d "$d" ] || continue
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      is_record_file "$cls" "$(basename "$f")" || continue
      is_accepted_status "$(record_status "$f" "$cls")" || continue
      t="$(file_time "$f")"
      if [ "$t" -gt "$best_t" ]; then best_t="$t"; best="$f"; fi
    done < <(find "$d" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort)
  done
  [ -n "$best" ] && printf '%s\t%s' "$best_t" "$best"
  return 0
}

report_lane() {
  local class="$1" compiled="$2" lane="$3"
  local found latest latest_t compiled_t name
  name="$(basename "$compiled")"
  found="$(newest_accepted "$class")"
  [ -n "$found" ] || { echo "$class: no accepted records — $name fresh"; return 0; }
  latest_t="${found%%$'\t'*}"
  latest="${found#*$'\t'}"
  if [ ! -f "$root/$compiled" ]; then
    echo "$class: $compiled missing — run the factory-intent $lane refresh to compile it"
    return 0
  fi
  compiled_t="$(file_time "$root/$compiled")"
  # A shallow clone stamps every file in its boundary commit with that
  # commit's time, so a tie there says nothing about which is newer.
  if [ "$shallow" = true ] && [ "$latest_t" -eq "$compiled_t" ]; then
    echo "$class: cannot tell whether $name is stale — shallow clone gives $(basename "$latest") and $name the same commit time (run git fetch --unshallow)"
    return 0
  fi
  if [ "$latest_t" -gt "$compiled_t" ]; then
    echo "$class: $(basename "$latest") accepted newer than $name → $name stale — run the factory-intent $lane refresh"
  else
    echo "$class: $name fresh (newest accepted: $(basename "$latest"))"
  fi
}

report_lane adr docs/adlc/architect/AD.md "architecture-lane (workflow-architecture.yml)"
report_lane pdr docs/adlc/product/PRD.md "product-lane (workflow-product.yml)"
echo "factory-intent owns the recompile; factory-clarify reports only (never writes AD.md or PRD.md)"
