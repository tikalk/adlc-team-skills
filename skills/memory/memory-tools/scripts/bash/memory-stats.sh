#!/usr/bin/env bash
# memory-stats.sh — Pure Bash OKF v0.3 memory & pending-draft statistics (JSON stdout).
# Zero Python dependencies; zero skills -> adlc-cli coupling.
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

CWD="."
DIRECTIVES=""

while [ $# -gt 0 ]; do
  case "$1" in
    --cwd)
      CWD="${2:-.}"
      shift 2
      ;;
    --directives)
      DIRECTIVES="${2:-}"
      shift 2
      ;;
    -h|--help)
      echo "usage: memory-stats.sh [--cwd <dir>] [--directives <dir>]"
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

RESOLVED_CWD="$(mc_abs_dir "$CWD")"
if [ -z "$RESOLVED_CWD" ]; then
  RESOLVED_CWD="$CWD"
fi

RESOLVED_DIRECTIVES=""
if [ -n "$DIRECTIVES" ] && [ -d "$DIRECTIVES" ]; then
  RESOLVED_DIRECTIVES="$(mc_abs_dir "$DIRECTIVES")"
fi

_is_skip_draft_name() {
  local lname
  lname="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$lname" in
    adr.md|pdr.md|chdr.md|cdr.md|evals.md|index.md|log.md|memory.md) return 0 ;;
    *) return 1 ;;
  esac
}

_count_family_files() {
  local dir="$1"
  local prefix="$2"
  if [ ! -d "$dir" ]; then
    echo 0
    return
  fi
  find "$dir" -type f 2>/dev/null | awk -v pfx="$prefix" '
    BEGIN { p = tolower(pfx); c = 0 }
    {
      n = $0
      sub(/^.*\//, "", n)
      ln = tolower(n)
      if (substr(ln, 1, length(p)) == p && substr(ln, length(ln) - 2) == ".md") c++
    }
    END { print c + 0 }
  '
}

_count_chdrs() {
  local mem_root="$1"
  local fc
  fc="$(_count_family_files "$mem_root/chdr" "chdr-")"
  if [ "$fc" -gt 0 ]; then
    echo "$fc"
    return
  fi
  local idx
  for idx in "$mem_root/chdr/chdr.md" "$mem_root/chdr.md"; do
    if [ -f "$idx" ]; then
      awk 'BEGIN { c = 0 } { if (tolower($0) ~ /^\|[ \t]*chdr/) c++ } END { print c + 0 }' "$idx"
      return
    fi
  done
  echo 0
}

_count_evals() {
  local cwd="$1"
  local mem_root="$2"
  if [ -n "$mem_root" ]; then
    _count_family_files "$mem_root/evals" "eval-"
    return
  fi
  local cand
  for cand in "$cwd/docs/memory/evals" "$cwd/docs/adlc/memory/evals" "$cwd/.adlc/memory/evals"; do
    if [ -d "$cand" ]; then
      _count_family_files "$cand" "eval-"
      return
    fi
  done
  echo 0
}

_count_org_cdrs() {
  local dir="$1"
  if [ -z "$dir" ] || [ ! -d "$dir" ]; then
    echo 0
    return
  fi
  if [ -f "$dir/CDR.md" ]; then
    awk '
      BEGIN { c = 0 }
      /^\|/ {
        if ($0 ~ /^\|[ \t]*ID[ \t]*\|/ || $0 ~ /^\|[ \t]*-+/) next
        c++
      }
      END { print c + 0 }
    ' "$dir/CDR.md"
    return
  fi
  local total=0 sub idx n
  for sub in rules personas examples; do
    idx="$dir/context_modules/$sub/index.md"
    if [ -f "$idx" ]; then
      n="$(awk 'BEGIN { c = 0 } /^\* \[/ { c++ } END { print c + 0 }' "$idx")"
      total=$((total + n))
    fi
  done
  echo "$total"
}

_count_pending_local_open() {
  local dir="$1"
  if [ ! -d "$dir" ]; then
    echo 0
    return
  fi
  local count=0 f base
  while IFS= read -r -d '' f; do
    base="$(basename -- "$f")"
    case "$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')" in
      *.md) ;;
      *) continue ;;
    esac
    if _is_skip_draft_name "$base"; then
      continue
    fi
    if grep -Eiq 'status:[ *]*(proposed|discovered|draft|captured|clarified)' "$f" 2>/dev/null; then
      count=$((count + 1))
    fi
  done < <(find "$dir" -maxdepth 1 -type f -print0 2>/dev/null)
  echo "$count"
}

_count_pending_cdrs() {
  local dir="$1"
  local directives="$2"
  local count=0 f base
  if [ -d "$dir" ]; then
    while IFS= read -r -d '' f; do
      base="$(basename -- "$f")"
      case "$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')" in
        *.md) ;;
        *) continue ;;
      esac
      if _is_skip_draft_name "$base"; then
        continue
      fi
      if ! grep -Eiq 'status:[ *]*(accepted|rejected)' "$f" 2>/dev/null; then
        count=$((count + 1))
      fi
    done < <(find "$dir" -maxdepth 1 -type f -print0 2>/dev/null)
  fi

  if [ -n "$directives" ] && [ -e "$directives/.git" ] && command -v git >/dev/null 2>&1; then
    if git -C "$directives" show-ref --verify --quiet refs/heads/adlc 2>/dev/null; then
      local fname body
      while IFS= read -r -d '' fname; do
        case "$fname" in
          CDR-*.md)
            body="$(git -C "$directives" show "adlc:drafts/cdr/$fname" 2>/dev/null || true)"
            if ! printf '%s\n' "$body" | grep -Eiq 'status:[ *]*(accepted|rejected)'; then
              count=$((count + 1))
            fi
            ;;
        esac
      done < <(git -C "$directives" ls-tree -z --name-only adlc:drafts/cdr/ 2>/dev/null || true)
    fi
  fi
  echo "$count"
}

_ROOT_RAW="$(mc_resolve_memory_root "$RESOLVED_CWD")"
MEMORY_ROOT="${_ROOT_RAW%%$'\t'*}"
LAYOUT="${_ROOT_RAW#*$'\t'}"

if [ -n "$MEMORY_ROOT" ]; then
  ADRS="$(_count_family_files "$MEMORY_ROOT/adr" "adr-")"
  PDRS="$(_count_family_files "$MEMORY_ROOT/pdr" "pdr-")"
  CHDRS="$(_count_chdrs "$MEMORY_ROOT")"
  PROJECT_CDRS="$(_count_family_files "$MEMORY_ROOT/cdr" "cdr-")"
else
  ADRS=0
  PDRS=0
  CHDRS=0
  PROJECT_CDRS=0
fi

EVALS="$(_count_evals "$RESOLVED_CWD" "$MEMORY_ROOT")"
ORG_CDRS="$(_count_org_cdrs "$RESOLVED_DIRECTIVES")"

if [ -n "${ADLC_DRAFTS:-}" ]; then
  case "$ADLC_DRAFTS" in
    /*) DRAFTS_ROOT="$ADLC_DRAFTS" ;;
    *)  DRAFTS_ROOT="$RESOLVED_CWD/$ADLC_DRAFTS" ;;
  esac
else
  DRAFTS_ROOT="$RESOLVED_CWD/.adlc/drafts"
fi

PEND_ADR="$(_count_pending_local_open "$DRAFTS_ROOT/adr")"
PEND_PDR="$(_count_pending_local_open "$DRAFTS_ROOT/pdr")"
PEND_CHDR="$(_count_pending_local_open "$DRAFTS_ROOT/chdr")"
PEND_CDR="$(_count_pending_cdrs "$DRAFTS_ROOT/cdr" "$RESOLVED_DIRECTIVES")"
PEND_EVALS="$(_count_pending_local_open "$DRAFTS_ROOT/evals")"

MEM_ROOT_JSON="$(mc_json_escape "$MEMORY_ROOT")"
LAYOUT_JSON="$(mc_json_escape "$LAYOUT")"

printf '{"memory_root": %s, "layout": %s, "org_cdrs": %d, "project_cdrs": %d, "adrs": %d, "pdrs": %d, "chdrs": %d, "evals": %d, "pending_drafts": {"adr": %d, "pdr": %d, "chdr": %d, "cdr": %d, "evals": %d}}\n' \
  "$MEM_ROOT_JSON" "$LAYOUT_JSON" "$ORG_CDRS" "$PROJECT_CDRS" "$ADRS" "$PDRS" "$CHDRS" "$EVALS" \
  "$PEND_ADR" "$PEND_PDR" "$PEND_CHDR" "$PEND_CDR" "$PEND_EVALS"
