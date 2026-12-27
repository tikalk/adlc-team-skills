#!/usr/bin/env bash
# memory-context.sh — Layer 3 retrieval engine: BM25 stream 3, RRF fusion of
# three keyless streams, and coverage-first L0/L1/L2 packing into a fenced
# untrusted-memory brief (OKF v0.3 docs/memory store).
# Pure Bash + POSIX awk; zero Python dependencies.
#
# CLI (Contract 2):
#   memory-context.sh [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]
#     [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]
#     [--sync-graph] [--budget <bytes>] [--json]
# Subcommands for testing: bm25 <query> <index.tsv>, rrf <s1> <s2> <s3>,
#   pack <fused.tsv> <memory_root>, pack-file <fused.tsv> --budget <bytes>
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

# ---------------------------------------------------------------------------
# Tunables (RRF k, authority weights, budgets) — spec §6.3.2
# ---------------------------------------------------------------------------
MC_RRF_K=60
MC_L0_BUDGET=256
MC_L1_BUDGET=500
# BM25F-style title-field weight: the record id slug is indexed as its own
# field and fused into the stream-3 score (eval-driven, spec §6.3.4).
MC_S3_TITLE_BOOST=2.0
MC_FENCE_START='<!-- adlc:untrusted-memory:start -->'
MC_FENCE_END='<!-- adlc:untrusted-memory:end -->'

MC_S1_INDEX="$(mktemp "${TMPDIR:-/tmp}/mc-s1-index.XXXXXX")"
MC_S1_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-s1.XXXXXX")"
MC_S2_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-s2.XXXXXX")"
MC_S3_INDEX="$(mktemp "${TMPDIR:-/tmp}/mc-s3-index.XXXXXX")"
MC_S3_TITLE_INDEX="$(mktemp "${TMPDIR:-/tmp}/mc-s3-title.XXXXXX")"
MC_S3_BODY_SCORES="$(mktemp "${TMPDIR:-/tmp}/mc-s3-body.XXXXXX")"
MC_S3_TITLE_SCORES="$(mktemp "${TMPDIR:-/tmp}/mc-s3-title-scores.XXXXXX")"
MC_S3_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-s3.XXXXXX")"
MC_FUSED_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-fused.XXXXXX")"
trap 'rm -f "$MC_S1_INDEX" "$MC_S1_FILE" "$MC_S2_FILE" "$MC_S3_INDEX" "$MC_S3_TITLE_INDEX" "$MC_S3_BODY_SCORES" "$MC_S3_TITLE_SCORES" "$MC_S3_FILE" "$MC_FUSED_FILE"' EXIT

# ---------------------------------------------------------------------------
# Task 1 — mc_bm25: BM25 (k1=1.5, b=0.75) over a prebuilt id<TAB>text TSV.
# Tokenize on [[:alnum:]_]+ lowercased. Output: id<TAB>score descending.
# Deterministic: ties broken by first appearance order.
# ---------------------------------------------------------------------------
mc_bm25() {
  local query="$1" index_file="${2:-}"
  [ -f "$index_file" ] || return 0

  # Build the term list from the query, then score every document with awk.
  # DF is computed in a first pass, scores in the second (single read each).
  awk -v query="$query" '
    BEGIN { K1 = 1.5; B = 0.75 }
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    # lowercased alnum/_ token stream of a string
    function tokenise(s,    n, i, m, ch, buf, out, k) {
      n = length(s)
      buf = ""; out = ""; k = 0
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch ~ /[[:alnum:]_]/) { buf = buf ch }
        else if (buf != "") { out = out tolower(buf) "\n"; k++; buf = "" }
      }
      if (buf != "") { out = out tolower(buf) "\n"; k++ }
      return out
    }
    {
      # TSV: first TAB is the id separator; text is everything after
      line = $0
      sub(/\r$/, "", line)
      pos = index(line, "\t")
      if (pos == 0) { id = line; text = "" } else {
        id = substr(line, 1, pos - 1)
        text = substr(line, pos + 1)
      }
      if (id == "") next
      N++
      doc_id[N] = id
      raw = tokenise(text)
      cnt = split(raw, toks, "\n")
      len[N] = cnt
      total_len += cnt
      for (j = 1; j <= cnt; j++) {
        t = toks[j]
        if (t == "") continue
        if (tf[N "," t] + 0 == 0) {
          if (!(t in df)) { df[t] = 0; terms[++T] = t }
          df[t]++  # document frequency: once per document
        }
        tf[N "," t]++
      }
    }
    END {
      qn = split(tokenise(query), qtoks, "\n")
      for (qi = 1; qi <= qn; qi++) {
        qt = qtoks[qi]
        if (qt == "") continue
        if (!(qt in df)) continue
        idf = log((N - df[qt] + 0.5) / (df[qt] + 0.5) + 1)
        for (d = 1; d <= N; d++) {
          f = tf[d "," qt] + 0
          if (f == 0) continue
          denom = f + K1 * (1 - B + B * (len[d] / (total_len / N)))
          score[d] += idf * (f * (K1 + 1)) / denom
        }
      }
      # emit descending, ties by document order (stable)
      for (d = 1; d <= N; d++) {
        if (score[d] + 0 <= 0) continue
        # insertion into ranked list
        r = RANKED; pos = r + 1
        for (i = RANKED; i >= 1; i--) {
          s_i = rscore[i] + 0
          if (s_i > score[d] + 0) { pos = i + 1; break }
          if (s_i == score[d] + 0) { pos = i + 1; break }  # stable tie
          pos = i  # shift up
        }
        # shift
        for (i = RANKED; i >= pos; i--) { rid[i + 1] = rid[i]; rscore[i + 1] = rscore[i] }
        rid[pos] = doc_id[d]; rscore[pos] = score[d] + 0
        RANKED++
      }
      for (i = 1; i <= RANKED; i++) printf "%s\t%.6f\n", rid[i], rscore[i]
    }
  ' "$index_file"
}

# ---------------------------------------------------------------------------
# Task 2 — mc_rrf: Reciprocal Rank Fusion (k=60) over stream files.
# Each stream file: rank<TAB>id lines (rank 1-based). Missing files = empty.
# Authority weights: accepted-ADR/CDR ×1.2, ChDR ×1.0, wiki ×0.8 (family
# prefix on the id). Dedupe by id keeping best score.
# ---------------------------------------------------------------------------
mc_rrf() {
  local s1="$1" s2="$2" s3="${3:-}"
  # Emit score<TAB>seq<TAB>id, then sort deterministically (score desc,
  # first-seen asc) with LC_ALL=C so ties never shuffle. No awk-side sort.
  awk -v k="$MC_RRF_K" -v s1="$s1" -v s2="$s2" -v s3="$s3" '
    function weight(id) {
      if (tolower(id) ~ /^adr-/ || tolower(id) ~ /^cdr-/ || tolower(id) ~ /^pdr-/) return 1.2
      if (tolower(id) ~ /^chdr-/) return 1.0
      return 0.8  # wiki and everything else
    }
    function add(id, rank,    contrib) {
      if (rank <= 0 || id == "") return
      contrib = 1.0 / (k + rank) * weight(id)
      if (!(id in fused)) { order[++M] = id; fused[id] = 0 }
      fused[id] += contrib
    }
    function read_stream(path) {
      if (path == "" || path == "/dev/null") return
      while ((getline line < path) > 0) {
        sub(/\r$/, "", line)
        if (line == "") continue
        pos = index(line, "\t")
        if (pos == 0) continue
        rank = substr(line, 1, pos - 1) + 0
        id = substr(line, pos + 1)
        add(id, rank)
      }
      close(path)
    }
    END {
      read_stream(s1); read_stream(s2); read_stream(s3)
      for (m = 1; m <= M; m++) {
        id = order[m]
        printf "%.6f\t%06d\t%s\n", fused[id], m, id
      }
    }
  ' /dev/null | LC_ALL=C sort -t "$(printf '\t')" -k1,1gr -k2,2n \
  | awk -F'\t' '{ printf "%s\t%s\n", $3, $1 }'
}

# ---------------------------------------------------------------------------
# Stream 1 — use_when lines from <sub-system>/index.md.
# Lines like `- Use when X: [[ADR-id]]` or `- Use when X: [ADR-id]` produce
# `rank<TAB>id` ranked by BM25 of the use_when text against the query.
# ---------------------------------------------------------------------------
mc_stream1() {
  local mem_root="$1" sub_system="$2" query="$3" fam dir
  [ -d "$mem_root" ] || return 0
  : > "$MC_S1_FILE"
  [ -n "$sub_system" ] || return 0
  for fam in adr pdr chdr cdr; do
    dir="$mem_root/$fam/$sub_system/index.md"
    if [ -f "$dir" ]; then
      # emit `id<TAB>use_when text` pairs for the BM25 index
      awk '
        function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
        function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
        function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
        {
          line = $0
          # list lines only: `- Use when ...: [[target]]` or `- ...: [target]`
          if (line !~ /^[ \t]*-[ \t]+/) next
          # extract the trailing bracketed target
          if (match(line, /\[\[[^]]+\]\]$/)) {
            tgt = substr(line, RSTART + 2, RLENGTH - 4)
          } else if (match(line, /\[[^]]+\]$/)) {
            tgt = substr(line, RSTART + 1, RLENGTH - 2)
          } else next
          # strip leading "- Use when " (case-insensitive) for the text
          txt = line
          sub(/^[ \t]*-[ \t]+([Uu]se[ \t]+[Ww]hen[ \t]+)?/, "", txt)
          # strip the trailing bracketed target from the text
          txt = substr(txt, 1, length(txt) - length(tgt) - 4)
          gsub(/:$/, "", txt)
          printf "%s\t%s\n", tgt, trim(txt)
        }
      ' "$dir"
    fi
  done | sort -u > "$MC_S1_INDEX"
  if [ -s "$MC_S1_INDEX" ]; then
    mc_bm25 "$query" "$MC_S1_INDEX" | awk -F'\t' '{ print NR "\t" $1 }' > "$MC_S1_FILE"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Stream 2 — memory-graph.json paths/repos filter (Contract 1).
# Emits `rank<TAB>id` lines for records whose paths/repos match the filters.
# ---------------------------------------------------------------------------
mc_stream2() {
  local graph_file="$1" path_prefix="$2" repo="$3"
  : > "$MC_S2_FILE"
  [ -f "$graph_file" ] || return 0
  jq -r --arg pp "$path_prefix" --arg repo "$repo" '
    (.records // [])[]
    | select(
        ($repo == "" or (.repos // [] | index($repo)))
        and ($pp == "" or ((.paths // []) | any(. as $p | $p | test($pp))))
      )
    | .id' "$graph_file" 2>/dev/null | awk '{ print NR "\t" $0 }' > "$MC_S2_FILE"
  return 0
}

# ---------------------------------------------------------------------------
# Stream 3 — cross-sub-system BM25 over the whole store (record files).
# Index: id<TAB>body text of every record file under <memory_root>/<family>/.
# ---------------------------------------------------------------------------
mc_stream3() {
  local mem_root="$1" query="$2"
  : > "$MC_S3_INDEX"; : > "$MC_S3_TITLE_INDEX"; : > "$MC_S3_FILE"
  [ -d "$mem_root" ] || return 0
  local f id
  while IFS= read -r -d '' f; do
    id="$(basename -- "$f")"
    id="${id%.md}"
    # records only: skip family index files (adr.md/index.md/log.md/MEMORY.md...)
    case "$id" in
      adr|pdr|chdr|cdr|index|log|MEMORY|memory|migration|README|readme) continue ;;
    esac
    # Two-field BM25F index (spec §6.3.2 title boost, eval-driven): field 1 =
    # the flattened body, field 2 = the id slug scored on its own. Repeating
    # the id inside the body index self-cancels (every doc carries its own
    # slug), so the slug is a separate field fused with MC_S3_TITLE_BOOST —
    # slug-exact matches can then outrank longer shared-vocabulary bodies
    # that win on BM25 length normalization alone.
    printf '%s\t' "$id"
    tr '\n\r' '  ' < "$f"
    printf '\n'
    printf '%s\t%s\n' "$id" "$id" >&3
  done > "$MC_S3_INDEX" 3> "$MC_S3_TITLE_INDEX"        < <(find "$mem_root/adr" "$mem_root/pdr" "$mem_root/chdr" "$mem_root/cdr" -type f -name '*.md' -print0 2>/dev/null)
  if [ -s "$MC_S3_INDEX" ]; then
    : > "$MC_S3_BODY_SCORES"; : > "$MC_S3_TITLE_SCORES"
    mc_bm25 "$query" "$MC_S3_INDEX" > "$MC_S3_BODY_SCORES" || true
    mc_bm25 "$query" "$MC_S3_TITLE_INDEX" > "$MC_S3_TITLE_SCORES" || true
    # Fuse: score = body + MC_S3_TITLE_BOOST * title. Ties break by id (asc,
    # LC_ALL=C) so output is deterministic and emission-order independent.
    awk -v wt="$MC_S3_TITLE_BOOST" -v bf="$MC_S3_BODY_SCORES" -v tf="$MC_S3_TITLE_SCORES" '
      function read_scores(path, is_title,   line, pos, id, s) {
        if (path == "" || path == "/dev/null") return
        while ((getline line < path) > 0) {
          sub(/\r$/, "", line)
          if (line == "") continue
          pos = index(line, "\t"); if (pos == 0) continue
          id = substr(line, 1, pos - 1); s = substr(line, pos + 1) + 0
          if (!(id in seen)) { order[++M] = id; seen[id] = 1; bs[id] = 0; ts[id] = 0 }
          if (is_title) ts[id] += s; else bs[id] += s
        }
        close(path)
      }
      END {
        read_scores(bf, 0); read_scores(tf, 1)
        for (m = 1; m <= M; m++) {
          id = order[m]
          f = bs[id] + wt * ts[id]
          if (f > 0) printf "%s\t%.6f\n", id, f
        }
      }
    ' /dev/null | LC_ALL=C sort -t "$(printf '\t')" -k2,2gr -k1,1     | awk -F'\t' '{ print NR "\t" $1 }' > "$MC_S3_FILE"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Full pipeline — streams → RRF → pack (Task 3 implements the packer).
# Global CLI state parsed in the dispatcher: MC_CWD MC_FAMILY MC_SUB_SYSTEM
# MC_REPO MC_PATH_PREFIX MC_TAG MC_SYNC_GRAPH MC_BUDGET MC_JSON MC_QUERY
# ---------------------------------------------------------------------------

# --sync-graph: sync code-graph output into <repo>/docs/adlc/memory/graph/
# (primary: .adlc/code-graph/; legacy fallback: graphify-out/).
mc_sync_graph() {
  local cwd="$1" src dst
  if [ -f "$cwd/.adlc/code-graph/graph.json" ] || [ -f "$cwd/.adlc/code-graph/wiki/index.md" ]; then
    src="$cwd/.adlc/code-graph"
  elif [ -d "$cwd/graphify-out" ]; then
    src="$cwd/graphify-out"
  else
    return 0
  fi
  dst="$cwd/docs/adlc/memory/graph"
  mkdir -p "$dst"
  if [ -f "$src/graph.json" ]; then
    cp -f "$src/graph.json" "$dst/graph.json" 2>/dev/null || true
  fi
  if [ -f "$src/wiki/index.md" ]; then
    mkdir -p "$dst/wiki"
    cp -f "$src/wiki/index.md" "$dst/wiki/index.md" 2>/dev/null || true
  fi
  return 0
}

mc_main() {
  local query="${MC_QUERY:-}"
  local mem_root layout raw
  raw="$(mc_resolve_memory_root "$MC_CWD")"
  mem_root="${raw%%$'\t'*}"
  layout="${raw#*$'\t'}"

  if [ "$MC_SYNC_GRAPH" = "1" ]; then
    mc_sync_graph "$MC_CWD"
  fi

  if [ -z "$mem_root" ] || [ ! -d "$mem_root" ]; then
    # Empty store: exit 0 with empty brief — never non-zero on empty.
    mc_emit "" ""
    return 0
  fi

  mc_stream1 "$mem_root" "$MC_SUB_SYSTEM" "$query"
  mc_stream2 "$mem_root/graph/memory-graph.json" "$MC_PATH_PREFIX" "$MC_REPO"
  mc_stream3 "$mem_root" "$query"
  mc_rrf "$MC_S1_FILE" "$MC_S2_FILE" "$MC_S3_FILE" > "$MC_FUSED_FILE"

  # Pre-filters on the fused list: --family and --tag drop non-matching ids.
  if [ -n "$MC_FAMILY" ] || [ -n "$MC_TAG" ]; then
    mc_apply_prefilters "$mem_root"
  fi

  local brief
  brief="$(mc_pack "$MC_FUSED_FILE" "$mem_root")"
  mc_emit "$brief" "$MC_FUSED_FILE"
}

# --family: keep ids whose record file lives under <memory_root>/<family>/.
# --tag: keep ids whose record frontmatter carries the tag.
mc_apply_prefilters() {
  local mem_root="$1" tmp id keep rec
  tmp="$(mktemp "${TMPDIR:-/tmp}/mc-filter.XXXXXX")"
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    id="${line%%$'\t'*}"
    keep=1
    if [ -n "$MC_FAMILY" ]; then
      keep=0
      if [ -n "$(find "$mem_root/$MC_FAMILY" -name "$id.md" -print -quit 2>/dev/null)" ]; then keep=1; fi
    fi
    if [ $keep -eq 1 ] && [ -n "$MC_TAG" ]; then
      rec="$(find "$mem_root" -name "$id.md" -print -quit 2>/dev/null || true)"
      if [ -z "$rec" ] || ! awk -v tag="$MC_TAG" '
        { sub(/\r$/, "") }
        NR == 1 && /^---[ \t]*$/ { infm = 1; next }
        infm && /^(---|\.\.\.)[ \t]*$/ { exit 1 }
        infm && /^[ \t]*tags[ \t]*:/ {
          v = $0
          sub(/^[ \t]*tags[ \t]*:[ \t]*/, "", v)
          if (index(v, tag) > 0) exit 0
        }
        END { exit 1 }
      ' "$rec"; then
        keep=0
      fi
    fi
    [ $keep -eq 1 ] && printf '%s\n' "$line" >> "$tmp"
  done < "$MC_FUSED_FILE"
  mv "$tmp" "$MC_FUSED_FILE"
}

# Emit either JSON (jq -n) or the fenced brief.
mc_emit() {
  local brief="$1" fused_file="$2"
  if [ "$MC_JSON" = "1" ]; then
    local json_rows="[]"
    if [ -s "$fused_file" ]; then
      json_rows="$(jq -Rn '
        [inputs | select(length > 0) | split("\t") |
         {id: .[0],
          family: ((.[0] | ascii_downcase | capture("^(?<f>[a-z]+)").f) // ""),
          sub_system: "",
          score: (.[1] | tonumber)}]
      ' < "$fused_file")"
    fi
    jq -n --arg brief "$brief" --argjson matches "$json_rows" \
      '{matches: $matches, brief: $brief}'
  else
    printf '%s\n' "$brief"
  fi
}

# ---------------------------------------------------------------------------
# Task 3 — mc_pack: coverage-first L0/L1/L2 packer + untrusted-memory fence.
# Input: fused `id<TAB>score` file; records resolved under MC_MEMORY_ROOT
# (or <memory_root>/<family>/<id>.md). Emits the fenced brief.
#
# Pass 1 (L0): `use_when` ≤256 B per record — cover ALL matches first.
# Pass 2 (L1): ≤500 B leading prose — deepen top matches while budget lasts.
# Pass 3 (L2): whole body only if it fits completely (never mid-body).
# Omitted-pointer reserve: exact [[paths]] of records that did not fit.
# Fence: MC_FENCE_START/END; body occurrences of the end marker escaped.
# ---------------------------------------------------------------------------

mc_record_file() {
  local mem_root="$1" id="$2" fam
  for fam in adr pdr chdr cdr; do
    if [ -f "$mem_root/$fam/$id.md" ]; then
      printf '%s\n' "$mem_root/$fam/$id.md"
      return 0
    fi
    # sub-system folder layout: <family>/<sub-system>/<id>.md
    local hit
    hit="$(find "$mem_root/$fam" -name "$id.md" -print -quit 2>/dev/null || true)"
    if [ -n "$hit" ]; then
      printf '%s\n' "$hit"
      return 0
    fi
  done
  return 1
}

# Extract the use_when line (≤256 B, codepoint-safe) from a record body.
mc_use_when_of() {
  awk -v max="$MC_L0_BUDGET" '
    function ltrim(s) { sub(/^[ \t]+/, "", s); return s }
    function rtrim(s) { sub(/[ \t]+$/, "", s); return s }
    function trim(s)  { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    { sub(/\r$/, "") }
    # skip frontmatter
    NR == 1 && /^---[ \t]*$/ { infm = 1; next }
    infm == 1 && /^(---|\.\.\.)[ \t]*$/ { infm = 2; next }
    infm == 1 { next }
    # `use_when:` line, or `- Use when ...:` list line, or first prose line
    infm == 2 && /^[ \t]*use_when[ \t]*:/ {
      v = $0
      sub(/^[ \t]*use_when[ \t]*:[ \t]*/, "", v)
      print trim(v)
      exit
    }
    infm == 2 && /^[ \t]*-[ \t]+[Uu]se[ \t]+[Ww]hen[ \t]+/ {
      v = $0
      sub(/^[ \t]*-[ \t]+/, "", v)
      print trim(v)
      exit
    }
    END { }
  ' "$1"
}

# First prose paragraph (≤500 B) of the record body.
mc_prose_of() {
  awk -v max="$MC_L1_BUDGET" '
    { sub(/\r$/, "") }
    NR == 1 && /^---[ \t]*$/ { infm = 1; next }
    infm == 1 && /^(---|\.\.\.)[ \t]*$/ { infm = 2; next }
    infm == 1 { next }
    infm == 2 && $0 ~ /^#/ { next }            # skip headings
    infm == 2 && trim($0) == "" { if (started) exit; else next }
    infm == 2 {
      started = 1
      buf = (buf == "" ? trim($0) : buf " " trim($0))
      if (length(buf) >= max) { print substr(buf, 1, max); exit }
    }
    END { if (buf != "") print substr(buf, 1, max) }
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  ' "$1"
}

# Codepoint-safe byte clamp: cut at <= max UTF-8 bytes without splitting a
# character. A byte is a continuation byte iff it is 0x80-0xBF; mawk's string
# comparison treats high bytes as unsigned when compared against sprintf("%c")
# boundaries, so: continuation <=> (c >= chr(128) && c <= chr(191)).
# Valid cut: the first EXCLUDED byte (cut+1) must not be a continuation byte.
mc_utf8_clamp() {
  printf '%s' "$1" | LC_ALL=C awk -v max="$2" '{
    s = $0
    n = length(s)
    lo = sprintf("%c", 128); hi = sprintf("%c", 191)
    if (n <= max) { printf "%s", s; exit }
    cut = max
    while (cut > 0 && cut < n) {
      nxt = substr(s, cut + 1, 1)
      if (nxt >= lo && nxt <= hi) { cut--; continue }
      break
    }
    printf "%s", substr(s, 1, cut)
    exit
  }'
}

mc_pack() {
  local fused_file="$1" mem_root="$2"
  local brief_file
  brief_file="$(mktemp "${TMPDIR:-/tmp}/mc-brief.XXXXXX")"

  # Fence + header (trusted instruction stays outside in the caller's prose;
  # everything inside the fence is untrusted memory).
  {
    printf '%s\n' "$MC_FENCE_START"
    printf '%s\n' "## Governing records (L0 use_when)"
  } > "$brief_file"

  # ---- Pass 1 (L0): cover ALL matches -------------------------------------
  local total=0 shown=0
  [ -f "$fused_file" ] && total=$(grep -c . "$fused_file" 2>/dev/null || echo 0)
  local omitted_list omitted_count=0 used_bytes
  omitted_list="$(mktemp "${TMPDIR:-/tmp}/mc-omitted.XXXXXX")"
  used_bytes=$(($(wc -c < "$brief_file")))

  local l0_ids_file l1_ids_file l2_ids_file
  l0_ids_file="$(mktemp "${TMPDIR:-/tmp}/mc-l0.XXXXXX")"
  l1_ids_file="$(mktemp "${TMPDIR:-/tmp}/mc-l1.XXXXXX")"
  l2_ids_file="$(mktemp "${TMPDIR:-/tmp}/mc-l2.XXXXXX")"

  # Fixed overhead: fence lines + omitted section head + end fence.
  local reserve=$(( ${#MC_FENCE_START} + ${#MC_FENCE_END} + 80 ))

  while IFS= read -r line; do
    [ -z "$line" ] && continue
    local id="${line%%$'\t'*}"
    local rec
    rec="$(mc_record_file "$mem_root" "$id" || true)"
    if [ -z "$rec" ]; then
      printf '%s\n' "$id" >> "$omitted_list"
      omitted_count=$((omitted_count + 1))
      continue
    fi
    local uw
    uw="$(mc_use_when_of "$rec")"
    [ -z "$uw" ] && uw="$id"
    uw="$(mc_utf8_clamp "$uw" "$MC_L0_BUDGET")"
    local l0_line="- [$id] $uw"
    local l0_bytes
    l0_bytes=${#l0_line}
    if [ $((used_bytes + l0_bytes + 1 + reserve)) -gt "$MC_BUDGET" ]; then
      printf '%s\n' "$id" >> "$omitted_list"
      omitted_count=$((omitted_count + 1))
      continue
    fi
    printf '%s\n' "$l0_line" >> "$brief_file"
    used_bytes=$((used_bytes + l0_bytes + 1))
    printf '%s\n' "$id" >> "$l0_ids_file"
  done < "$fused_file"

  # ---- Pass 2 (L1): deepen top matches ------------------------------------
  printf '%s\n' "## Detail (L1)" >> "$brief_file"
  while IFS= read -r id; do
    [ -z "$id" ] && continue
    local rec2 prose l1_line l1_bytes
    rec2="$(mc_record_file "$mem_root" "$id" || true)"
    [ -z "$rec2" ] && continue
    prose="$(mc_prose_of "$rec2")"
    [ -z "$prose" ] && continue
    prose="$(mc_utf8_clamp "$prose" "$MC_L1_BUDGET")"
    l1_line="- [$id] $prose"
    l1_bytes=${#l1_line}
    if [ $((used_bytes + l1_bytes + 1 + reserve)) -gt "$MC_BUDGET" ]; then
      break
    fi
    printf '%s\n' "$l1_line" >> "$brief_file"
    used_bytes=$((used_bytes + l1_bytes + 1))
    printf '%s\n' "$id" >> "$l1_ids_file"
  done < "$l0_ids_file"

  # ---- Pass 3 (L2): whole bodies only -------------------------------------
  while IFS= read -r id; do
    [ -z "$id" ] && continue
    local rec3 body bbytes
    rec3="$(mc_record_file "$mem_root" "$id" || true)"
    [ -z "$rec3" ] && continue
    # Escape nested fence-end markers before measuring (fence-escape first).
    body="$(sed -e "s|${MC_FENCE_END}|<!-- adlc:untrusted-memory:end-escaped -->|g" "$rec3")"
    bbytes=${#body}
    if [ $((used_bytes + bbytes + 1 + reserve)) -gt "$MC_BUDGET" ]; then
      continue
    fi
    printf '%s\n' "### $id" >> "$brief_file"
    printf '%s\n' "$body" >> "$brief_file"
    used_bytes=$((used_bytes + bbytes + 1))
    printf '%s\n' "$id" >> "$l2_ids_file"
  done < "$l0_ids_file"

  # ---- Omitted-pointer reserve --------------------------------------------
  printf '%s\n' "## Omitted" >> "$brief_file"
  while IFS= read -r oid; do
    [ -z "$oid" ] && continue
    printf '%s\n' "- [[$oid]]" >> "$brief_file"
  done < "$omitted_list"

  printf '%s\n' "$MC_FENCE_END" >> "$brief_file"

  cat "$brief_file"
  rm -f "$brief_file" "$omitted_list" "$l0_ids_file" "$l1_ids_file" "$l2_ids_file"
}


# ---------------------------------------------------------------------------
# CLI dispatch
# ---------------------------------------------------------------------------
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  # Default CLI state
  MC_CWD="."
  MC_FAMILY=""
  MC_SUB_SYSTEM=""
  MC_REPO=""
  MC_PATH_PREFIX=""
  MC_TAG=""
  MC_SYNC_GRAPH=0
  MC_BUDGET=4096
  MC_JSON=0
  MC_QUERY=""
  _MC_POSITIONAL=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --cwd) MC_CWD="${2:-.}"; shift 2 ;;
      --family) MC_FAMILY="${2:-}"; shift 2 ;;
      --sub-system) MC_SUB_SYSTEM="${2:-}"; shift 2 ;;
      --repo) MC_REPO="${2:-}"; shift 2 ;;
      --path-prefix) MC_PATH_PREFIX="${2:-}"; shift 2 ;;
      --tag) MC_TAG="${2:-}"; shift 2 ;;
      --sync-graph) MC_SYNC_GRAPH=1; shift ;;
      --budget) MC_BUDGET="${2:-4096}"; shift 2 ;;
      --json) MC_JSON=1; shift ;;
      -h|--help|usage)
        cat <<'MCHELP'
usage: memory-context.sh [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]
  [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]
  [--sync-graph] [--budget <bytes>] [--json] [query]

options:
  --cwd <dir>          working directory (memory root resolved from here)
  --family <fam>       pre-filter: adr | pdr | chdr | cdr
  --sub-system <name>  stream 1: use_when lines from <sub-system>/index.md
  --repo <name>        stream 2 pre-filter: memory-graph.json repos[]
  --path-prefix <glob> stream 2 pre-filter: memory-graph.json paths[]
  --tag <t>            pre-filter: record frontmatter tags
  --sync-graph         sync graphify-out/ into docs/adlc/memory/graph/ first
  --budget <bytes>     brief byte budget (default 4096)
  --json               emit {"matches":[...],"brief":"..."} instead of the brief
  query                free-text query driving BM25 (stream 3)
MCHELP
        exit 0
        ;;
      --) shift; while [ $# -gt 0 ]; do _MC_POSITIONAL+=("$1"); shift; done ;;
      -*)
        echo "error: unknown argument: $1" >&2
        exit 2
        ;;
      *)
        # First positional arg is the query (stream 1/3 need it); all
        # positionals are kept for subcommand dispatch (bm25/rrf/pack-file).
        _MC_POSITIONAL+=("$1")
        if [ ${#_MC_POSITIONAL[@]} -eq 1 ]; then MC_QUERY="$1"; fi
        shift
        ;;
    esac
  done

  case "${_MC_SUBCOMMAND:-}" in
    bm25|rrf|pack|pack-file) ;;  # handled below
  esac
  if [ ${#_MC_POSITIONAL[@]} -gt 0 ]; then
    case "${_MC_POSITIONAL[0]}" in
      bm25)
        [ ${#_MC_POSITIONAL[@]} -ge 3 ] || { echo "usage: memory-context.sh bm25 <query> <index.tsv>" >&2; exit 2; }
        mc_bm25 "${_MC_POSITIONAL[1]}" "${_MC_POSITIONAL[2]}"
        exit 0
        ;;
      rrf)
        mc_rrf "${_MC_POSITIONAL[1]:-}" "${_MC_POSITIONAL[2]:-/dev/null}" "${_MC_POSITIONAL[3]:-/dev/null}"
        exit 0
        ;;
      pack-file)
        _pf="${_MC_POSITIONAL[1]:-}"
        _pb="$MC_BUDGET"
        _rest=("${_MC_POSITIONAL[@]:2}")
        _i=0
        while [ $_i -lt ${#_rest[@]} ]; do
          case "${_rest[$_i]}" in
            --budget) _pb="${_rest[$_i+1]:-4096}"; _i=$((_i+2)) ;;
            *) _i=$((_i+1)) ;;
          esac
        done
        MC_BUDGET="$_pb"
        mc_pack "$_pf" "${MC_MEMORY_ROOT:-}"
        exit 0
        ;;
    esac
  fi
  mc_main
  exit 0
fi
