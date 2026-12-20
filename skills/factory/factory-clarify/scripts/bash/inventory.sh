#!/usr/bin/env bash
# inventory.sh — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin: scripts/powershell/inventory.ps1.
#
# Usage: inventory.sh [drafts-dir] [record-id ...]   (default dir: .adlc/drafts)
#        RECORD_IDS="ADR-x CDR-y" inventory.sh       (the workflow passes ids this way)
#
# Scans .adlc/drafts/{adr,pdr,cdr,chdr,evals}/ and counts pending drafts:
# record files (ADR-/PDR-/CDR-/ChDR-/EVAL-*.md) whose status is pending per
# ledger-lib.sh (proposed, draft, discovered; CDR: anything not accepted or
# rejected). Drafts a human already
# ruled on wait for promotion, not for clarify, and are not counted; index
# files and other non-record files are never drafts. With record ids, only
# drafts whose file stem matches an id are counted.
#
# Prints one pending-by-class table with the oldest pending draft's age per
# class (frontmatter `date:`, else file mtime). When ADLC_STEP_OUTPUT is set
# (a workflow step), also writes {"<class>": "<count>", "<class>_ids": "<stems>",
# "chdr_slugs": "<ChDR stems without the ChDR- prefix>", "total": "<n>"} there (the engine accepts string values only); the workflow
# opens a class's clarify step and gate only when its count is above zero.
# Empty drafts → all zeros, exit 0.
#
# Workspace guard: factory-clarify reconciles the workspace store only. With
# the default dir, if .adlc/drafts is absent here but an ancestor holds
# .gitmodules or .adlc/workspace.yml, cwd is a child repo — exit 1 naming the
# workspace root instead of silently reporting zero pending.
set -euo pipefail
# shellcheck source=ledger-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ledger-lib.sh"

dir=".adlc/drafts"
if [ "$#" -ge 1 ] && [ -d "$1" ]; then dir="$1"; shift
elif [ ! -d "$dir" ]; then
  up="$(dirname "$(pwd -P)")"
  while [ "$up" != "/" ]; do
    if [ -f "$up/.gitmodules" ] || [ -f "$up/.adlc/workspace.yml" ]; then
      echo "factory-clarify: no .adlc/drafts here and $(pwd -P) sits inside workspace $up — run from the workspace root" >&2
      exit 1
    fi
    up="$(dirname "$up")"
  done
fi
ids="$* ${RECORD_IDS:-}"
ids="$(printf '%s' "$ids" | tr ',' ' ' | xargs || true)"

is_pending() { is_pending_status "$1" "$(record_status "$2" "$1")"; } # class file

wanted() {
  [ -z "$ids" ] && return 0
  case " $ids " in *" $1 "*) return 0;; *) return 1;; esac
}

epoch_of() { # file → epoch seconds of frontmatter date, else mtime
  local d e
  d="$(frontmatter_field "$1" date)"
  if [ -n "$d" ]; then
    e="$(date -d "$d" +%s 2>/dev/null || date -j -f %Y-%m-%d "$d" +%s 2>/dev/null || true)"
    [ -n "$e" ] && { echo "$e"; return 0; }
  fi
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0
}

now="$(date +%s)"
total=0
pairs=()
for cls in $ledger_classes; do
  count=0
  stems=""
  oldest_epoch=""
  oldest=""
  if [ -d "$dir/$cls" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      base="$(basename "$f")"
      is_record_file "$cls" "$base" || continue
      stem="${base%.md}"
      wanted "$stem" || continue
      is_pending "$cls" "$f" || continue
      count=$((count + 1))
      stems="${stems:+$stems }$stem"
      e="$(epoch_of "$f")"
      if [ -z "$oldest_epoch" ] || [ "$e" -lt "$oldest_epoch" ]; then oldest_epoch="$e"; oldest="$f"; fi
    done < <(find "$dir/$cls" -maxdepth 1 -name '*.md' -type f 2>/dev/null | sort)
  fi
  age="—"
  [ -n "$oldest" ] && age="$(( (now - oldest_epoch) / 86400 ))d ($oldest)"
  total=$((total + count))
  printf '%s: %d (oldest pending age: %s)\n' "$cls" "$count" "$age"
  pairs+=("$cls" "$count" "${cls}_ids" "$stems")
  # change-publish takes bare slugs (ChDR-<slug> → <slug>), not file stems.
  [ "$cls" = chdr ] && pairs+=("chdr_slugs" "$(printf '%s' "$stems" | sed -E 's/(^| )ChDR-/\1/g')")
done
printf 'total pending: %d\n' "$total"
if [ "$total" -eq 0 ]; then
  echo "no pending drafts — nothing to clarify"
fi
if [ -n "${ADLC_STEP_OUTPUT:-}" ]; then
  python3 -c 'import json, sys; a = sys.argv[1:]; print(json.dumps(dict(zip(a[::2], a[1::2]))))' \
    "${pairs[@]}" total "$total" > "$ADLC_STEP_OUTPUT"
fi
