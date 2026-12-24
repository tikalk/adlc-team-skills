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
    adr.md|pdr.md|chdr.md|cdr.md|evals.md|index.md|log.md|memory.md|migration.md|readme.md) return 0 ;;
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
      { sub(/\r$/, "") }
      tolower($0) ~ /^##[ \t]+(archived|deprecated)/ { exit }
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

_is_archived_cdr_file() {
  local f="$1"
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function clean(s) {
      s = trim(s)
      sub(/[ \t]+#.*$/, "", s)
      s = trim(s)
      gsub(/^["\047*]+|["\047*]+$/, "", s)
      return tolower(trim(s))
    }
    BEGIN {
      split("deprecated superseded archived rejected obsolete withdrawn retired", a, " ")
      for (i in a) ARCH[a[i]] = 1
      in_fm = 0; done_fm = 0; arch = 0
    }
    { sub(/\r$/, ""); if (NR == 1) sub(/^\xef\xbb\xbf/, "") }
    NR == 1 && /^---[ \t]*$/ { in_fm = 1; next }
    in_fm && /^(---|\.\.\.)[ \t]*$/ { in_fm = 0; done_fm = 1; exit }
    in_fm {
      if ($0 ~ /^[ \t]*status[ \t]*:/) {
        v = $0; sub(/^[ \t]*status[ \t]*:/, "", v)
        if (clean(v) in ARCH) arch = 1
      } else if ($0 ~ /^[ \t]*superseded[_-]by[ \t]*:/) {
        v = $0; sub(/^[ \t]*superseded[_-]by[ \t]*:/, "", v)
        cv = clean(v)
        if (cv != "" && cv != "null" && cv != "~") arch = 1
      }
    }
    END { exit (arch ? 0 : 1) }
  ' "$f" 2>/dev/null
}

_count_project_cdrs() {
  local mem_root="$1"
  if [ -z "$mem_root" ]; then
    echo 0
    return
  fi
  local idx="$mem_root/cdr/cdr.md"
  if [ -f "$idx" ]; then
    awk '
      function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
      function split_md(line, cells,    s, n, i) {
        s = trim(line)
        if (substr(s, 1, 1) != "|") return 0
        sub(/^\|/, "", s)
        gsub(/\\\|/, "\037", s)
        sub(/\|$/, "", s)
        n = split(s, cells, "|")
        for (i = 1; i <= n; i++) {
          gsub(/\037/, "|", cells[i])
          cells[i] = trim(cells[i])
        }
        return n
      }
      BEGIN {
        split("deprecated superseded archived rejected obsolete withdrawn retired", a, " ")
        for (i in a) ARCH[a[i]] = 1
        seen_h2 = 0; in_active = 0; in_table = 0; c_id = 0; c_st = 0; cnt = 0
      }
      {
        line = $0; sub(/\r$/, "", line)
        if (line ~ /^##[ \t]+/) {
          h = line; sub(/^##[ \t]+/, "", h); h = tolower(trim(h))
          seen_h2 = 1
          if (h == "active") { in_active = 1; in_table = 0; c_id = 0; c_st = 0; next }
          if (in_active || h ~ /^(archived|deprecated)/) exit
          in_table = 0; c_id = 0; c_st = 0; next
        }
        if (!(in_active || !seen_h2)) next
        st = trim(line)
        if (substr(st, 1, 1) != "|") { in_table = 0; next }
        nc = split_md(st, cells)
        if (nc < 1) next
        if (tolower(cells[1]) == "id") {
          c_id = 1; c_st = 0
          for (i = 1; i <= nc; i++) {
            if (tolower(cells[i]) == "status") c_st = i
          }
          in_table = 1; next
        }
        if (cells[1] ~ /^[-:]+$/) next
        if (!in_table || c_id == 0) next
        if (cells[c_id] == "") next
        if (c_st > 0 && c_st <= nc) {
          sv = tolower(cells[c_st])
          if (sv in ARCH) next
        }
        cnt++
      }
      END { print cnt + 0 }
    ' "$idx"
    return
  fi
  if [ ! -d "$mem_root/cdr" ]; then
    echo 0
    return
  fi
  local count=0 f base lname
  while IFS= read -r -d '' f; do
    base="$(basename -- "$f")"
    lname="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"
    case "$lname" in
      cdr-*.md)
        if ! _is_archived_cdr_file "$f"; then
          count=$((count + 1))
        fi
        ;;
    esac
  done < <(find "$mem_root/cdr" -type f -print0 2>/dev/null)
  echo "$count"
}

_is_open_cdr_draft_stream() {
  awk '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function clean_val(s) {
      s = trim(s)
      sub(/[ \t]+#.*$/, "", s)
      s = trim(s)
      gsub(/^["\047*]+|["\047*]+$/, "", s)
      return tolower(trim(s))
    }
    BEGIN {
      split("proposed|draft|raw|captured|clarified|discovered|pending|handed off", o, "|")
      for (i in o) OPEN[o[i]] = 1
      n = 0
    }
    {
      line = $0; sub(/\r$/, "", line)
      if (NR == 1) sub(/^\xef\xbb\xbf/, "", line)
      n++; L[n] = line
    }
    END {
      has_fm = 0; fm_end = 0
      if (n >= 2 && L[1] ~ /^---[ \t]*$/) {
        for (i = 2; i <= n; i++) {
          if (L[i] ~ /^(---|\.\.\.)[ \t]*$/) { has_fm = 1; fm_end = i; break }
        }
      }
      found = 0; st = ""
      if (has_fm) {
        for (i = 2; i < fm_end; i++) {
          if (tolower(L[i]) ~ /^[ \t]*status[ \t]*:/) {
            v = L[i]; sub(/^[^:]*:/, "", v)
            st = clean_val(v); found = 1; break
          }
        }
      }
      if (!found) {
        start = has_fm ? (fm_end + 1) : 1
        for (i = start; i <= n; i++) {
          if (tolower(L[i]) ~ /^[ \t]*(#+[ \t]+|-[ \t]+)?(\*\*)?status(\*\*)?[ \t]*:/) {
            v = L[i]; sub(/^[^:]*:/, "", v)
            st = clean_val(v); found = 1; break
          }
        }
      }
      if (!found) exit 0
      exit (st in OPEN ? 0 : 1)
    }
  '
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
      if _is_open_cdr_draft_stream < "$f"; then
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
            if printf '%s\n' "$body" | _is_open_cdr_draft_stream; then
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
  PROJECT_CDRS="$(_count_project_cdrs "$MEMORY_ROOT")"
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

# JSON output always goes through jq -n (no manual string building).
jq -n \
  --arg memory_root "$MEMORY_ROOT" \
  --arg layout "$LAYOUT" \
  --argjson org_cdrs "$ORG_CDRS" \
  --argjson project_cdrs "$PROJECT_CDRS" \
  --argjson adrs "$ADRS" \
  --argjson pdrs "$PDRS" \
  --argjson chdrs "$CHDRS" \
  --argjson evals "$EVALS" \
  --argjson pending_drafts '{"adr":'$PEND_ADR',"pdr":'$PEND_PDR',"chdr":'$PEND_CHDR',"cdr":'$PEND_CDR',"evals":'$PEND_EVALS'}' \
  '{memory_root: $memory_root, layout: $layout, org_cdrs: $org_cdrs, project_cdrs: $project_cdrs, adrs: $adrs, pdrs: $pdrs, chdrs: $chdrs, evals: $evals, pending_drafts: $pending_drafts}'
