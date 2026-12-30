#!/usr/bin/env bash
# memory-workspace-index.sh — Layer 4 federated workspace index.
# Merges per-repo docs/memory/graph/memory-graph.json files, applies the ADLC
# seam overlay (decision bridges, polyglot seams, drift alerts), and compiles
# docs/memory/workspace-index.md + .adlc/workspace-graph.json.
# Pure Bash + POSIX awk + jq; zero Python; drift alerts advisory (exit 0).
#
# CLI:
#   memory-workspace-index.sh --workspace <dir> [--include-root]
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

usage() {
  echo "usage: memory-workspace-index.sh --workspace <dir> [--include-root]" >&2
  exit 2
}

# Repo discovery: submodules (.gitmodules paths) or first-level child dirs
# with a .git entry or a docs/memory/graph dir. Output: sorted one per line.
_mgws_discover_repos() {
  local ws="$1"
  local repos=""
  if command -v git >/dev/null 2>&1 && [ -f "$ws/.gitmodules" ]; then
    repos="$(git -C "$ws" config --file .gitmodules --get-regexp '\.path$' 2>/dev/null \
      | sed 's/^submodule\..*\.path[[:space:]]//' || true)"
  fi
  if [ -z "$(printf '%s' "$repos" | tr -d '[:space:]')" ]; then
    repos=""
    local d
    for d in "$ws"/*/; do
      d="${d%/}"
      [ -d "$d" ] || continue
      if [ -e "$d/.git" ] || [ -d "$d/docs/adlc/memory/graph" ]; then
        repos="${repos}$(basename -- "$d")"$'\n'
      fi
    done
  fi
  printf '%s' "$repos" | LC_ALL=C sort | sed '/^$/d'
}

# Main build: merges graphs, applies overlay, writes both outputs.
# Deterministic: sorted repo order; community ids offset by 1000*repo_index;
# node ids prefixed "<repo>__"; jq -S sorted keys; no timestamps.
_mgws_build() {
  local ws="$1"
  local include_root="$2"
  shift 2
  local out_json="$ws/.adlc/workspace-graph.json"
  local out_md="$ws/docs/adlc/memory/workspace-index.md"

  local tmpd
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/mgws.XXXXXX")"

  # Collect (repo, dir) candidates that have a memory-graph.json, optionally
  # including the workspace root itself keyed by basename(ws).
  local -a entries=()
  local seen=$'\n' name dir f
  for name in "$@"; do
    [ -n "$name" ] || continue
    dir="$ws/$name"
    f="$dir/docs/adlc/memory/graph/memory-graph.json"
    [ -f "$f" ] || continue
    case "$seen" in
      *$'\n'"$name"$'\n'*) continue ;;
    esac
    seen="${seen}${name}"$'\n'
    entries+=("${name}"$'\t'"${dir}")
  done
  if [ "$include_root" -eq 1 ]; then
    f="$ws/docs/adlc/memory/graph/memory-graph.json"
    if [ -f "$f" ]; then
      local root_name
      root_name="$(basename -- "$ws")"
      if [ -z "$root_name" ] || [ "$root_name" = "/" ]; then
        root_name="root"
      fi
      case "$seen" in
        *$'\n'"$root_name"$'\n'*)
          echo "note: skipping --include-root because child repo '$root_name' already exists" >&2
          ;;
        *)
          seen="${seen}${root_name}"$'\n'
          entries+=("${root_name}"$'\t'"${ws}")
          ;;
      esac
    fi
  fi

  local -a sorted_entries=()
  if [ "${#entries[@]}" -gt 0 ]; then
    local line
    while IFS= read -r line; do
      [ -n "$line" ] && sorted_entries+=("$line")
    done < <(printf '%s\n' "${entries[@]}" | LC_ALL=C sort -t $'\t' -k1,1)
  fi

  # Load per-repo graphs (only entries that have a memory-graph.json).
  # Read sibling graph.json (when present) into a temp file via jq -sc and
  # pass with --slurpfile to avoid ARG_MAX limits and handle empty, multi-doc,
  # or non-object node entries identically to PowerShell.
  : > "$tmpd/stream.ndjson"
  local i=0 entry gf nrepos=0
  if [ "${#sorted_entries[@]}" -gt 0 ]; then
    for entry in "${sorted_entries[@]}"; do
      name="${entry%%$'\t'*}"
      dir="${entry#*$'\t'}"
      f="$dir/docs/adlc/memory/graph/memory-graph.json"
      gf="$dir/docs/adlc/memory/graph/graph.json"
      if [ -f "$gf" ]; then
        if ! jq -sc '
          if length == 1 and (.[0] | type == "object") and ((.[0].nodes // []) | type == "array")
          then reduce (.[0].nodes[] | select((type == "object") and (.id | type == "string") and (.source_file | type == "string") and (.source_file != ""))) as $n ({}; .[$n.id] = $n.source_file)
          else {} end
        ' "$gf" > "$tmpd/sf.json" 2>/dev/null; then
          jq -n '{}' > "$tmpd/sf.json"
        fi
      else
        jq -n '{}' > "$tmpd/sf.json"
      fi
      jq -c --arg repo "$name" --argjson idx "$i" --slurpfile sf "$tmpd/sf.json" \
        '{repo: $repo, idx: $idx, mg: ., source_files: ($sf[0] // {})}' "$f" >> "$tmpd/stream.ndjson"
      i=$((i + 1))
      nrepos=$((nrepos + 1))
    done
  fi

  if [ "$nrepos" -eq 0 ]; then
    echo "error: no repo graphs found under $ws (expected <repo>/docs/adlc/memory/graph/memory-graph.json)" >&2
    rm -rf "$tmpd"
    return 1
  fi

  # Merge + overlay in one deterministic jq program.
  jq -s -S '
    [ .[] | {repo: .repo, off: (.idx * 1000), mg: .mg, sf: (.source_files // {})} ] as $repos
    | [$repos[]
       | . as $r
       | ($r.repo) as $repo
       | ($r.off) as $off
       | ($r.sf) as $sf
       | (($r.mg.communities // [])[]) as $c
       | {repo: $repo, off: $off, sf: $sf, cid: $c.id, label: ($c.label // ""), nids: ($c.node_ids // [])}]
      as $comm_src
    | [$comm_src[]
       | . as $c
       | $c.nids[] as $nid
       | ({id: ($c.repo + "__" + $nid),
           community: ($c.cid + $c.off),
           local_community: $c.cid,
           community_name: $c.label,
           repo: $c.repo}
          + (if (($c.sf[$nid] // "") != "") then {source_file: $c.sf[$nid]} else {} end))] as $nodes
    | [$comm_src[]
       | . as $c
       | {id: ($c.cid + $c.off), local_community: $c.cid, label: $c.label,
          repo: $c.repo, node_ids: [$c.nids[] | ($c.repo + "__" + .)]}] as $communities
    # Records: repos list = repos where the record id appears, plus explicit
    # non-empty repos frontmatter. repos: [] (workspace-wide) attaches to ALL.
    | [$repos[] | . as $rr | (($rr.mg.records // [])[]) | {rec: ., repo: $rr.repo}]
      as $pairs
    | ([$pairs[] | .rec.id] | unique) as $ids
    | ([$repos[].repo] | sort) as $all_repos
    | [$ids[] | . as $rid
       | [$pairs[] | select(.rec.id == $rid) | .rec] | first as $base
       | ([$pairs[] | select(.rec.id == $rid) | .repo] | unique) as $seen
       | ($base.repos // []) as $explicit
       | (if ($explicit | length) == 0
          then $all_repos
          else (($seen + $explicit) | unique) end) as $repos_list
       | $base + {repos: $repos_list}] as $records
    # Decision bridges: records governing >= 2 repos.
    | [$records[] | select((.repos | length) >= 2)
       | {record: .id, family: .family, repos: .repos}] as $bridges
    # Drift alerts (advisory): record symbols that match no workspace node id
    # or source_file. Exit code is never affected.
    | ([$nodes[] | .id | sub("^.*__"; "")] | unique) as $known_ids
    | ([$nodes[] | (.source_file // empty) | select(. != "")] | unique) as $known_files
    | [$pairs[]
       | . as $p
       | (($p.rec.symbols // [])[]) as $sym
       | select(($sym != null) and ($sym != "")
                and (($known_ids | index($sym)) == null)
                and (($known_files | index($sym)) == null))
       | {repo: $p.repo, record: $p.rec.id, symbol: $sym}] as $drift
    | {repos: [$repos[] | {repo: .repo, community_offset: .off}],
       nodes: $nodes, communities: $communities, records: $records,
       bridges: $bridges, drift_alerts: $drift}
  ' "$tmpd/stream.ndjson" > "$tmpd/workspace-graph.json"

  mkdir -p "$(dirname -- "$out_json")" "$(dirname -- "$out_md")"
  mc_atomic_write "$out_json" "$tmpd/workspace-graph.json"

  # Markdown compiled from the workspace graph via jq (deterministic lines).
  {
    printf '# Workspace Memory Index\n\n'
    printf '_Compiled by memory-workspace-index from per-repo memory-graph.json files. Do not hand-edit._\n\n'
    jq -r '
      def mdcell($s): ($s // "" | gsub("\\|"; "\\\\|") | gsub("\n"; " "));
      (."repos") as $repos
      | (."nodes") as $nodes
      | (."communities") as $communities
      | (."records") as $records
      | (."bridges") as $bridges
      | (."drift_alerts") as $drift
      | (
        "## Repo Catalog\n",
        "| Repo | Communities | Nodes |",
        "|---|---|---|",
        ([$repos[] as $r
          | ("| " + $r.repo
             + " | " + (($communities | map(select(.repo == $r.repo)) | length | tostring))
             + " | " + (($nodes | map(select(.repo == $r.repo)) | length | tostring))
             + " |\n")] | join("")),
        "## Decision-to-Repo Routing Matrix\n",
        "| Record | Family | Repos |",
        "|---|---|---|",
        ([$records[] as $r
          | ("| " + mdcell($r.id) + " | " + mdcell($r.family)
             + " | " + (($r.repos | sort | join(", "))) + " |\n")] | join("")),
        "## Cross-Repo Findings",
        "\n### Decision Bridges",
        (if ($bridges | length) == 0
         then "\n_None._"
         else ("\n| Record | Repos |\n|---|---|\n"
               + ([$bridges[]
                 | . as $b
                 | ("| " + mdcell($b.record) + " | "
                    + (($b.repos | sort | join(", "))) + " |")] | join("\n")))
         end),
        "\n### Polyglot Seams",
        "\n_Seam detection runs on the merged workspace graph; node-level cross-repo\nlinks live in `.adlc/workspace-graph.json` (community/`local_community` mapping)._",
        "\n### Drift Alerts",
        (if ($drift | length) == 0
         then "\n_None._"
         else ("\n| Repo | Record | Missing symbol |\n|---|---|---|\n"
               + ([$drift[]
                 | . as $d
                 | ("| " + $d.repo + " | " + mdcell($d.record) + " | "
                    + mdcell($d.symbol) + " |")] | join("\n")))
         end)
      )
      | .
    ' "$tmpd/workspace-graph.json"
  } > "$tmpd/workspace-index.md"
  # normalize: exactly one trailing newline (jq -r adds one per element)
  printf '%s\n' "$(cat "$tmpd/workspace-index.md")" > "$tmpd/workspace-index.md"

  mc_atomic_write "$out_md" "$tmpd/workspace-index.md"
  rm -rf "$tmpd"
}

main() {
  local ws="" include_root=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --workspace) [ $# -ge 2 ] || usage; ws="$2"; shift 2 ;;
      --include-root) include_root=1; shift ;;
      *) usage ;;
    esac
  done
  [ -n "$ws" ] || usage
  local ws_dir
  ws_dir="$(mc_abs_dir "$ws")"
  [ -n "$ws_dir" ] || { echo "error: --workspace dir not found: $ws" >&2; exit 2; }
  local -a repos=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && repos+=("$line")
  done < <(_mgws_discover_repos "$ws_dir")
  if [ "${#repos[@]}" -gt 0 ]; then
    _mgws_build "$ws_dir" "$include_root" "${repos[@]}"
  else
    _mgws_build "$ws_dir" "$include_root"
  fi
}

main "$@"
