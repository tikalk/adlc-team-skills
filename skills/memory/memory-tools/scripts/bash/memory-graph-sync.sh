#!/usr/bin/env bash
# memory-graph-sync.sh — Layer 4: record-side scanner + deterministic memory-graph.json compiler.
# Pure Bash + POSIX awk + jq; zero Python; never mutates graph.json.
#
# CLI:
#   memory-graph-sync.sh scan-records --repo <dir>   -> JSON {okf_version, repo, records[]}
#   memory-graph-sync.sh compile-overlay <graph.json> <records.json> --repo <name> --out <path>
#   memory-graph-sync.sh --repo <dir> [--graph-file <path>] [--provider <auto|graphify|none>]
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
      # NB: gsub replacement "\\x" collapses escapes in this awk build.
      # Use the ampersand form to double every backslash (see fix below).
      gsub(/\\/, "\\\\&", s)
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
    function add_sym(s) {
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
      # body: collect backticked refs as symbols.
      # Outside a span: \\ is an escaped backslash, \` is a literal backtick.
      # Inside a span: \\ is preserved verbatim so a following ` still closes;
      # a standalone `\` emits a single backslash; \` after non-empty content
      # is kept as a literal backtick (PR #255).
      if (index(line, "`") > 0) {
        len = length(line)
        in_bt = 0
        buf = ""
        p = 1
        while (p <= len) {
          c = substr(line, p, 1)
          c2 = (p < len ? substr(line, p, 2) : "")
          if (in_bt == 0) {
            if (c2 == "\\\\" || c2 == "\\`") {
              p += 2
              continue
            }
            if (c == "`") {
              in_bt = 1
              buf = ""
            }
            p++
          } else {
            if (c2 == "\\\\") {
              buf = buf "\\\\"
              p += 2
              continue
            }
            if (c2 == "\\`") {
              if (buf == "") {
                add_sym("\\")
                in_bt = 0
                buf = ""
              } else {
                buf = buf "`"
              }
              p += 2
              continue
            }
            if (c == "`") {
              add_sym(buf)
              in_bt = 0
              buf = ""
            } else {
              buf = buf c
            }
            p++
          }
        }
      }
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
  # Capture jq exit status explicitly so callers using `|| rc=$?` (which
  # disables `set -e` inside this function) never see a silent exit 0.
  local jq_rc=0
  LC_ALL=C jq -s -S \
    --arg okf "$_OKF_VERSION" \
    --arg repo "$repo_name" \
    '{okf_version: $okf, repo: $repo, records: (map(select(.id != null)) | sort_by(.id))}' \
    < "$lines" || jq_rc=$?

  rm -rf "$tmpdir"
  return "$jq_rc"
}

# ---------------------------------------------------------------------------
# Task 2: node-side join + memory-graph.json compiler
# ---------------------------------------------------------------------------

# mg_compile_overlay <graph.json> <records.json> <repo_name> <out_path>
# Validates graph.json BEFORE any output write; fails loudly on malformed input.
# Byte-deterministic: jq -S (sorted keys), no timestamps, stable join order.
mg_compile_overlay() {
  local graph="$1" records="$2" repo_name="$3" out="$4"

  # Validate BEFORE writing anything (fail loudly on truncated/malformed input).
  jq -e '
    (type == "object") and
    (.nodes | type == "array") and
    (all(.nodes[]; (.id | type == "string") and (.community | type == "number")))
  ' "$graph" > /dev/null || {
    echo "error: malformed graph.json: $graph" >&2
    return 1
  }

  local tmpd
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/mg-compile.XXXXXX")"

  # Deterministic join, done in one jq program over records.json (which embeds
  # nothing of the graph) and graph.json (passed as second file, never mutated).
  # Match priority per plan: paths glob vs source_file, then symbol vs label/id,
  # then symbol vs source_file. Node order = graph.json order.
  # Pre-index label/id/source_file and attached ids for O(N + R*S + N*P) runtime (+ O(K log K) per-record unique sort).
  jq -s -S '
    def globre:
      gsub("(?<c>[\\[\\]{}()+^$|.\\\\])"; "\\" + .c)
      | gsub("\\*\\*"; "\u0001")
      | gsub("\\*"; "[^/]*")
      | gsub("\\x01"; ".*")
      | gsub("\\?"; "[^/]");
    # mg-jq-index-by:start
    def index_by(f):
      reduce .[] as $n ({};
        ($n | f) as $k
        | if ($k | type) == "string" and $k != "" then .[$k] += [$n.__i] else . end);
    # mg-jq-index-by:end
    .[0] as $g
    | .[1] as $rj
    | ($g.nodes // []) as $nodes
    | ($nodes | to_entries | map(.value + {__i: .key})) as $inodes
    | ($inodes | index_by(.label)) as $by_label
    | ($inodes | index_by(.id)) as $by_id
    | ($inodes | index_by(.source_file)) as $by_sf
    | ($rj.records // []) as $recs
    | ($recs
       | map(. as $r
           | ($r.paths // []) as $pats
           | ($r.symbols // []) as $syms
           | (
               [($syms[] | select(type == "string") | (($by_label[.] // [])[], ($by_id[.] // [])[], ($by_sf[.] // [])[]))]
               + (if ($pats | length) > 0
                  then ($pats | map("^" + globre + "$")) as $res
                       | [$inodes[]
                          | . as $n
                          | ($n.source_file // "") as $sf
                          | select($sf != "" and any($res[]; . as $re | $sf | test($re)))
                          | $n.__i]
                  else [] end)
             | unique
             | map($nodes[.].id)
             ) as $nids
           | $r + {node_ids: $nids}
         )) as $recs_out
    | (reduce ($recs_out[] | .node_ids[]) as $id ({}; .[$id] = true)) as $attached
    | ([$nodes[]
        | . as $n
        | select($attached[$n.id])
        | {cid: $n.community, label: ($n.community_name // ""), nid: $n.id}]
       | sort_by(.cid)
       | group_by(.cid)
       | map({id: .[0].cid, label: .[0].label, node_ids: map(.nid)})) as $comms
    | {okf_version: $rj.okf_version, repo: $rj.repo,
       records: $recs_out, communities: $comms}
  ' "$graph" "$records" > "$tmpd/out.json" || {
    echo "error: overlay join failed" >&2
    rm -rf "$tmpd"
    return 1
  }

  mc_atomic_write "$out" "$tmpd/out.json"
  rm -rf "$tmpd"
}

# ---------------------------------------------------------------------------
# Task 3: --repo end-to-end sync
# ---------------------------------------------------------------------------

# mg_sync_repo <repo_dir> [graph_file] [provider] -> writes <repo>/docs/adlc/memory/graph/memory-graph.json
# Never mutates input graph.json.
# Input precedence:
#   1. --graph-file <path> (or ADLC_CODE_GRAPH_FILE) — direct normalized JSON, zero CLI execution
#   2. --provider <auto|graphify|none> (or ADLC_CODE_GRAPH_PROVIDER; legacy MG_NO_GRAPHIFY=1 -> none)
# Cache precedence:
#   primary: .adlc/code-graph/graph.json
#   legacy:  .adlc/graphify-cache/graph.json
mg_sync_repo() {
  local repo_dir="$1"
  local graph_file="${2:-${ADLC_CODE_GRAPH_FILE:-}}"
  local provider="${3:-${ADLC_CODE_GRAPH_PROVIDER:-}}"
  local primary_cache="$repo_dir/.adlc/code-graph/graph.json"
  local legacy_cache="$repo_dir/.adlc/graphify-cache/graph.json"
  local out_dir="$repo_dir/docs/adlc/memory/graph"
  local out="$out_dir/memory-graph.json"
  local resolved_graph=""

  if [ -n "$provider" ]; then
    case "$provider" in
      auto|graphify|none) ;;
      *)
        echo "error: invalid --provider '$provider' (expected: auto, graphify, none)" >&2
        exit 2
        ;;
    esac
  fi

  if [ -n "$graph_file" ]; then
    if [ ! -f "$graph_file" ]; then
      echo "error: --graph-file not found: $graph_file" >&2
      return 1
    fi
    resolved_graph="$graph_file"
  else
    if [ -z "$provider" ]; then
      if [ "${MG_NO_GRAPHIFY:-0}" = "1" ]; then
        provider="none"
      else
        provider="auto"
      fi
    fi

    local producer_ran=0
    # Refresh the primary cache when a built-in producer is allowed and available.
    if [ "$provider" != "none" ] && command -v graphify >/dev/null 2>&1; then
      producer_ran=1
      (cd "$repo_dir" && graphify update . >/dev/null 2>&1) || true
      local gtop=""
      if [ -f "$repo_dir/graphify-out/graph.json" ]; then
        gtop="$repo_dir/graphify-out/graph.json"
      else
        local grel
        grel="$(cd "$repo_dir" && find . -maxdepth 2 -name graph.json -path '*graphify*' 2>/dev/null | head -n 1 || true)"
        [ -n "$grel" ] && gtop="$repo_dir/${grel#./}"
      fi
      if [ -n "$gtop" ] && [ -f "$gtop" ] && [ "$gtop" != "$primary_cache" ]; then
        mkdir -p "$repo_dir/.adlc/code-graph"
        cp -f "$gtop" "$primary_cache"
      elif [ -f "$repo_dir/graph.json" ]; then
        mkdir -p "$repo_dir/.adlc/code-graph"
        cp -f "$repo_dir/graph.json" "$primary_cache"
      fi
    elif [ "$provider" = "graphify" ]; then
      echo "note: provider 'graphify' not available on PATH; checking cached graphs" >&2
    fi

    if [ -f "$primary_cache" ]; then
      resolved_graph="$primary_cache"
      if [ "$producer_ran" -eq 0 ]; then
        echo "note: code-graph producer skipped/unavailable; reusing cached $primary_cache" >&2
      fi
    elif [ -f "$legacy_cache" ]; then
      resolved_graph="$legacy_cache"
      if [ "$producer_ran" -eq 0 ]; then
        echo "note: code-graph producer skipped/unavailable; reusing legacy cached $legacy_cache" >&2
      fi
    elif [ "$producer_ran" -eq 1 ]; then
      echo "error: graphify ran but produced no graph.json, and no cache exists at $primary_cache (or legacy $legacy_cache)" >&2
      return 1
    else
      echo "error: no code-graph producer available and no cached graph.json at $primary_cache (or legacy $legacy_cache)" >&2
      return 1
    fi
  fi

  local repo_name resolved mem_root_path
  repo_name="$(_mg_repo_name "$repo_dir")"
  resolved="$(mc_resolve_memory_root "$repo_dir")"
  mem_root_path="${resolved%%$'\t'*}"
  [ -n "$mem_root_path" ] || { echo "error: no memory root under $repo_dir" >&2; return 1; }

  local tmpd rc=0
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/mg-sync.XXXXXX")"
  mg_scan_records "$mem_root_path" "$repo_name" > "$tmpd/records.json" || rc=$?
  if [ "$rc" -eq 0 ]; then
    mg_compile_overlay "$resolved_graph" "$tmpd/records.json" "$repo_name" "$out" || rc=$?
  fi
  rm -rf "$tmpd"
  return "$rc"
}

mg_sync_repo_cmd() {
  local repo="" graph_file="" provider=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
      --graph-file) [ $# -ge 2 ] || usage; graph_file="$2"; shift 2 ;;
      --provider) [ $# -ge 2 ] || usage; provider="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$repo" ] || usage
  local repo_dir
  repo_dir="$(mc_abs_dir "$repo")"
  [ -n "$repo_dir" ] || { echo "error: --repo dir not found: $repo" >&2; exit 2; }
  mg_sync_repo "$repo_dir" "$graph_file" "$provider"
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

usage() {
  echo "usage: memory-graph-sync.sh scan-records --repo <dir> | compile-overlay <graph.json> <records.json> --repo <name> --out <path> | --repo <dir> [--graph-file <path>] [--provider <auto|graphify|none>]" >&2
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
    compile-overlay) mg_compile_overlay_cmd "$@" ;;
    --repo) mg_sync_repo_cmd --repo "$@" ;;
    *) usage ;;
  esac
}

mg_compile_overlay_cmd() {
  local graph="" records="" repo="" out=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; shift 2 ;;
      --out) out="${2:-}"; shift 2 ;;
      *)
        if [ -z "$graph" ]; then graph="$1"
        elif [ -z "$records" ]; then records="$1"
        else usage
        fi
        shift
        ;;
    esac
  done
  [ -n "$graph" ] && [ -n "$records" ] && [ -n "$out" ] || usage
  [ -n "$repo" ] || repo="$(basename -- "$records")"
  mg_compile_overlay "$graph" "$records" "$repo" "$out"
}

main "$@"
