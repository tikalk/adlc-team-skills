#!/usr/bin/env bash
# memory-graph-sync.sh — Layer 4: record-side scanner + deterministic memory-graph.json compiler.
# Pure Bash + POSIX awk + jq; zero Python; never mutates graph.json.
#
# CLI:
#   memory-graph-sync.sh scan-records --repo <dir>   -> JSON {okf_version, repo, records[]}
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

_OKF_VERSION="0.3"

# Repo name: basename of git toplevel (fallback: basename of dir)
_mg_repo_name() {
  local dir="$1"
  local top
  top="$(_mc_find_git_toplevel "$dir" || true)"
  if [ -n "$top" ]; then
    basename -- "$top"
  else
    basename -- "$(mc_abs_dir "$dir" 2>/dev/null || printf '%s' "$dir")"
  fi
}

# Classify a record filename to its family (empty = not a record)
_mg_family_of_file() {
  local lname
  lname="$(printf '%s' "$(basename -- "$1")" | tr '[:upper:]' '[:lower:]')"
  case "$lname" in
    adr-*.md) printf 'adr\n' ;;
    pdr-*.md) printf 'pdr\n' ;;
    chdr-*.md) printf 'chdr\n' ;;
    cdr-*.md) printf 'cdr\n' ;;
    *) printf '\n' ;;
  esac
}

# ---------------------------------------------------------------------------
# Task 1: record-side scanner
# Emits one single-line JSON record object per non-superseded record file.
# Frontmatter parse: status / x-adlc-sub-system / repos / paths (flow or block list).
# Symbols: backticked refs from the body, in appearance order, deduped.
# ---------------------------------------------------------------------------
_mg_record_json() {
  awk -v FAM="$2" -v REPO="$3" '
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function unquote(s,    n) {
      s = trim(s); n = length(s)
      if (n >= 2 && substr(s,1,1) == "\047" && substr(s,n,1) == "\047") {
        s = substr(s, 2, n-2); gsub(/\047\047/, "\047", s); return s
      }
      if (n >= 2 && substr(s,1,1) == "\"" && substr(s,n,1) == "\"") {
        s = substr(s, 2, n-2); gsub(/\\["\\]/, "&", s); return s
      }
      if (s == "null" || s == "~") return ""
      return s
    }
    function jesc(s) {
      gsub(/\\/, "\\\\", s)
      gsub(/"/, "\\\"", s)
      gsub(/\t/, "\\t", s)
      gsub(/\r/, "\\r", s)
      gsub(/\n/, "\\n", s)
      return "\"" s "\""
    }
    # JSON array from CSV of already-unquoted values
    function jarr(csv, sep,    n, a, i, out) {
      if (csv == "") return "[]"
      n = split(csv, a, sep)
      out = "["
      for (i = 1; i <= n; i++) {
        if (i > 1) out = out ", "
        out = out jesc(a[i])
      }
      return out "]"
    }
    function jarr_from_syms(    i, out) {
      if (SYM_N == 0) return "[]"
      out = "["
      for (i = 1; i <= SYM_N; i++) {
        if (i > 1) out = out ", "
        out = out jesc(SYMS[i])
      }
      return out "]"
    }
    function add_sym(s,    key) {
      s = trim(s)
      if (s == "") return
      if (s in SYM_SEEN) return
      SYM_SEEN[s] = 1
      SYMS[++SYM_N] = s
    }
    BEGIN {
      split("deprecated superseded archived rejected obsolete withdrawn retired", A, " ")
      for (i in A) ARCH[A[i]] = 1
      id = ""; fam = FAM; sub_sys = ""; status = ""
      repos_csv = ""; paths_csv = ""
      SYM_N = 0
      fm_state = 0
    }
    {
      line = $0
      sub(/\r$/, "", line)
      if (NR == 1 && line ~ /^---[ \t]*$/) { fm_state = 1; next }
      if (fm_state == 1) {
        if (line ~ /^(---|\.\.\.)[ \t]*$/) { fm_state = 2; next }
        # block list items inside frontmatter
        if (fm_list_key != "" && line ~ /^[ \t]*-[ \t]/) {
          item = unquote(substr(line, index(line, "-") + 1))
          if (item != "") {
            if (fm_list_key == "repos") repos_csv = (repos_csv == "" ? item : repos_csv "\036" item)
            else paths_csv = (paths_csv == "" ? item : paths_csv "\037" item)
          }
          next
        } else if (fm_list_key != "") {
          fm_list_key = ""
        }
        pos = index(line, ":")
        if (pos > 0) {
          key = trim(substr(line, 1, pos - 1))
          val = trim(substr(line, pos + 1))
          k = tolower(key)
          if (k == "status") {
            status = tolower(unquote(val))
          } else if (k == "x-adlc-sub-system") {
            sub_sys = unquote(val)
          } else if (k == "repos" || k == "paths") {
            if (k == "repos") HAS_REPOS_KEY = 1
            if (k == "paths") HAS_PATHS_KEY = 1
            if (substr(val, 1, 1) == "[" && substr(val, length(val), 1) == "]") {
              inner = trim(substr(val, 2, length(val) - 2))
              n = split(inner, parts, ",")
              for (i = 1; i <= n; i++) {
                e = unquote(parts[i])
                if (e != "") {
                  if (k == "repos") repos_csv = (repos_csv == "" ? e : repos_csv "\036" e)
                  else paths_csv = (paths_csv == "" ? e : paths_csv "\037" e)
                }
              }
            } else if (val == "") {
              # block list follows; "- item" lines handled above
              fm_list_key = k
            } else {
              if (k == "repos") repos_csv = unquote(val)
              else paths_csv = unquote(val)
            }
          }
        }
        next
      }
      if (fm_state == 0) next
      # block list items inside frontmatter
      if (fm_list_key != "" && line ~ /^[ \t]*-[ \t]/) {
        item = unquote(substr(line, index(line, "-") + 1))
        if (item != "") {
          if (fm_list_key == "repos") repos_csv = (repos_csv == "" ? item : repos_csv "\036" item)
          else paths_csv = (paths_csv == "" ? item : paths_csv "\037" item)
        }
        next
      } else if (fm_list_key != "") {
        fm_list_key = ""
      }
      # body: collect backticked refs as symbols (odd segments are inside backticks)
      n = split(line, bt, "`")
      for (i = 2; i <= n; i += 2) add_sym(bt[i])
      # body: collect [[wikilink]] targets as symbols
      rest = line
      while (match(rest, /\[\[[^]]+\]\]/)) {
        wl = substr(rest, RSTART + 2, RLENGTH - 4)
        pos2 = index(wl, "|")
        if (pos2 > 0) wl = substr(wl, 1, pos2 - 1)
        pos2 = index(wl, "#")
        if (pos2 > 0) wl = substr(wl, 1, pos2 - 1)
        add_sym(trim(wl))
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
    END {
      # record id from filename stem
      id = FILENAME
      sub(/^.*\//, "", id)
      sub(/\.[Mm][Dd]$/, "", id)
      # defaults: repos omitted -> this repo; paths omitted -> none
      if (repos_csv == "" && !HAS_REPOS_KEY) repos_csv = REPO
      if (paths_csv == "" && HAS_PATHS_KEY) paths_csv = ""
      archived = 0
      if (status != "" && status in ARCH) archived = 1
      if (archived) exit 0
      printf "{\"id\": %s, \"family\": %s, \"sub_system\": %s, \"status\": %s, \"repos\": %s, \"paths\": %s, \"symbols\": %s}\n", \
        jesc(id), jesc(fam), jesc(sub_sys), jesc(status), \
        jarr(repos_csv, "\036"), jarr(paths_csv, "\037"), jarr_from_syms()
    }
  ' "$1"
}

# mg_scan_records <memory_root> <repo_name> -> Contract 1 records JSON
mg_scan_records() {
  local mem_root="$1"
  local repo_name="$2"

  local tmpdir lines
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/mg-scan.XXXXXX")"
  lines="$tmpdir/lines.json"

  if [ -d "$mem_root" ]; then
    while IFS= read -r -d '' f; do
      family="$(_mg_family_of_file "$f")"
      [ -n "$family" ] || continue
      _mg_record_json "$f" "$family" "$repo_name" >> "$lines" || true
    done < <(find "$mem_root" -type f -print0 2>/dev/null | LC_ALL=C sort -z)
  fi

  # Deterministic: sort records by id, wrap per Contract 1.
  LC_ALL=C jq -s -S \
    --arg okf "$_OKF_VERSION" \
    --arg repo "$repo_name" \
    '{okf_version: $okf, repo: $repo, records: (map(select(.id != null)) | sort_by(.id))}' \
    < "$lines"

  rm -rf "$tmpdir"
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

usage() {
  echo "usage: memory-graph-sync.sh scan-records --repo <dir>" >&2
  exit 2
}

mg_scan_records_cmd() {
  local repo=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$repo" ] || usage
  local repo_dir
  repo_dir="$(mc_abs_dir "$repo")"
  [ -n "$repo_dir" ] || { echo "error: --repo dir not found: $repo" >&2; exit 2; }
  local repo_name resolved mem_root_path
  repo_name="$(_mg_repo_name "$repo_dir")"
  resolved="$(mc_resolve_memory_root "$repo_dir")"
  mem_root_path="${resolved%%$'\t'*}"
  if [ -z "$mem_root_path" ]; then
    jq -n --arg okf "$_OKF_VERSION" --arg repo "$repo_name" \
      '{okf_version: $okf, repo: $repo, records: []}'
    return 0
  fi
  mg_scan_records "$mem_root_path" "$repo_name"
}

main() {
  local cmd="${1:-}"
  shift || true
  case "$cmd" in
    scan-records) mg_scan_records_cmd "$@" ;;
    *) usage ;;
  esac
}

main "$@"
