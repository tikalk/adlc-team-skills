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
MC_FENCE_START='<!-- adlc:untrusted-memory:start -->'
MC_FENCE_END='<!-- adlc:untrusted-memory:end -->'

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
# CLI dispatch
# ---------------------------------------------------------------------------
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    bm25)
      [ $# -ge 3 ] || { echo "usage: memory-context.sh bm25 <query> <index.tsv>" >&2; exit 2; }
      mc_bm25 "$2" "$3"
      exit 0
      ;;
    -h|--help|usage)
      sed -n '2,14p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "usage: memory-context.sh [--cwd <dir>] [--family adr|pdr|chdr|cdr] [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>] [--sync-graph] [--budget <bytes>] [--json]" >&2
      exit 2
      ;;
  esac
fi
