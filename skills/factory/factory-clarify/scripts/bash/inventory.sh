#!/usr/bin/env bash
# inventory.sh — count pending drafts per class with age (adlc-workspace#33).
# PowerShell twin: scripts/powershell/inventory.ps1.
#
# Usage: inventory.sh [drafts-dir] [record-id ...]   (default dir: .adlc/drafts)
#        RECORD_IDS="ADR-x CDR-y" inventory.sh       (the workflow passes ids this way)
#
# Scans .adlc/drafts/{adr,pdr,cdr,chdr,evals}/ and counts pending drafts:
# *.md files whose frontmatter `status:` is `proposed` or absent. Drafts a
# human already ruled on (accepted, rejected, superseded, deprecated) wait
# for promotion, not for clarify, and are not counted. Index files (adr.md,
# cdr.md, chdr.md, pdr.md) are never drafts. With record ids, only drafts
# whose file stem matches an id are counted.
#
# Prints one pending-by-class table with the oldest pending draft's age per
# class (frontmatter `date:`, else file mtime). When ADLC_STEP_OUTPUT is set
# (a workflow step), also writes {"<class>": "<count>", "<class>_ids": "<stems>",
# "total": "<n>"} there (the engine accepts string values only); the workflow
# opens a class's clarify step and gate only when its count is above zero.
# Empty drafts → all zeros, exit 0.
set -euo pipefail

dir=".adlc/drafts"
if [ "$#" -ge 1 ] && [ -d "$1" ]; then dir="$1"; shift; fi
ids="$* ${RECORD_IDS:-}"
ids="$(printf '%s' "$ids" | tr ',' ' ' | xargs || true)"

classes="adr pdr cdr chdr evals"

is_index() {
  case "$1" in adr.md|cdr.md|chdr.md|pdr.md) return 0;; *) return 1;; esac
}

frontmatter_field() { # file field → value of the first `field:` in the leading --- block
  awk -v k="$2" '
    NR == 1 && $0 != "---" { exit }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/#.*/, "", v); gsub(/^[ \t"]+|[ \t"]+$/, "", v); print v; exit }
  ' "$1"
}

is_pending() {
  local s
  s="$(frontmatter_field "$1" status | tr '[:upper:]' '[:lower:]')"
  case "$s" in ""|proposed|draft) return 0;; *) return 1;; esac
}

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
for cls in $classes; do
  count=0
  stems=""
  oldest_epoch=""
  oldest=""
  if [ -d "$dir/$cls" ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      base="$(basename "$f")"
      is_index "$base" && continue
      stem="${base%.md}"
      wanted "$stem" || continue
      is_pending "$f" || continue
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
done
printf 'total pending: %d\n' "$total"
if [ "$total" -eq 0 ]; then
  echo "no pending drafts — nothing to clarify"
fi
if [ -n "${ADLC_STEP_OUTPUT:-}" ]; then
  python3 -c 'import json, sys; a = sys.argv[1:]; print(json.dumps(dict(zip(a[::2], a[1::2]))))' \
    "${pairs[@]}" total "$total" > "$ADLC_STEP_OUTPUT"
fi
