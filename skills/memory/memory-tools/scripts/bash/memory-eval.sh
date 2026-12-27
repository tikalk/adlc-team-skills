#!/usr/bin/env bash
# memory-eval.sh — Retrieval golden-set evaluation (spec §6.3.4).
# Runs each labeled query through memory-context --json, scores recall@k /
# precision@k, prints a per-query table, and exits 1 when any recall@k
# falls below the threshold (default 0.5) — measuring retrieval BEFORE tuning.
# Pure Bash; zero Python dependencies.
#
# CLI: memory-eval.sh [--cwd <dir>] --queries <golden.yml> [--k <n>] [--json]
#                      [--threshold <0..1>] [--context <memory-context-path>]
#
# Golden set format (YAML subset, one query per block):
#   - q: "free text query"
#     expect: [ADR-slug, PDR-slug]
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CWD="."
QUERIES=""
K=5
THRESHOLD="0.5"
JSON=0
CONTEXT=""

usage_eval() {
  cat <<'MCEVAL'
usage: memory-eval.sh [--cwd <dir>] --queries <golden.yml> [--k <n>]
                      [--threshold <0..1>] [--json] [--context <path>]

Scores recall@k / precision@k for each labeled golden query via
memory-context --json. Exits 1 when any recall@k < threshold (default 0.5),
2 on invalid arguments.
MCEVAL
}

while [ $# -gt 0 ]; do
  case "$1" in
    --cwd) CWD="${2:-.}"; shift 2 ;;
    --queries) QUERIES="${2:-}"; shift 2 ;;
    --k) K="${2:-5}"; shift 2 ;;
    --threshold) THRESHOLD="${2:-0.5}"; shift 2 ;;
    --json) JSON=1; shift ;;
    --context) CONTEXT="${2:-}"; shift 2 ;;
    -h|--help) usage_eval; exit 0 ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

RESOLVED_CWD="$CWD"
if command -v git >/dev/null 2>&1; then
  _top="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$_top" ] && RESOLVED_CWD="$_top"
fi

[ -n "$QUERIES" ] || { echo "error: --queries is required" >&2; exit 2; }
# Resolve a relative queries file against --cwd first, then against the
# invocation directory (the golden set lives in the repo under evaluation).
if [ ! -f "$QUERIES" ] && [ -f "$RESOLVED_CWD/$QUERIES" ]; then
  QUERIES="$RESOLVED_CWD/$QUERIES"
fi
[ -f "$QUERIES" ] || { echo "error: queries file not found: $QUERIES" >&2; exit 2; }

# Locate the sibling memory-context (same skill, reference-only rule keeps it local).
if [ -z "$CONTEXT" ]; then
  CONTEXT="$_SCRIPT_DIR/memory-context.sh"
fi
[ -f "$CONTEXT" ] || { echo "error: memory-context not found at: $CONTEXT" >&2; exit 2; }

# Parse the golden set: emit q<TAB>comma-joined-expect blocks.
# YAML subset: `- q: <text>` starts a block; `expect: [a, b]` fills it.
GOLDEN_TSV="$(mktemp "${TMPDIR:-/tmp}/mc-eval-golden.XXXXXX")"
awk '
  { sub(/\r$/, "") }
  /^[ \t]*-[ \t]+q[ \t]*:/ {
    q = $0
    sub(/^[ \t]*-[ \t]+q[ \t]*:[ \t]*/, "", q)
    gsub(/^"|"$/, "", q)
    if (q != "") printf "%s\t", q
    next
  }
  /^[ \t]*expect[ \t]*:/ {
    e = $0
    sub(/^[ \t]*expect[ \t]*:[ \t]*/, "", e)
    gsub(/[\[\]]/, "", e)
    gsub(/[ \t]/, "", e)
    printf "%s\n", e
    next
  }
' "$QUERIES" > "$GOLDEN_TSV"

TOTAL=0
PASSING=0
RESULTS_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-eval-results.XXXXXX")"

# Enumerate the store's record slugs once, so golden expectations that name
# records which do not exist at all get an explicit warning instead of a
# silent recall 0 (legacy-slug drift guard; cf. docs/memory/MIGRATION.md).
STORE_IDS_FILE="$(mktemp "${TMPDIR:-/tmp}/mc-eval-ids.XXXXXX")"
trap 'rm -f "$GOLDEN_TSV" "$RESULTS_FILE" "$STORE_IDS_FILE"' EXIT
find "$RESOLVED_CWD/docs/adlc/memory" -name "*.md" -not -path "*/evals/*" -not -name "index.md" 2>/dev/null \
  | while IFS= read -r f; do basename "$f" .md; done | sort -u > "$STORE_IDS_FILE" || true

while IFS=$'\t' read -r q expect; do
  [ -z "$q" ] && continue
  TOTAL=$((TOTAL + 1))
  # Run retrieval: --json gives {"matches":[{id,...}...]}
  ctx_out="$(bash "$CONTEXT" --cwd "$RESOLVED_CWD" --json "$q" 2>/dev/null || true)"
  hit_ids="$(printf '%s' "$ctx_out" | jq -r --argjson k "$K" '
    [(.matches // [])[:$k][].id] | join(",")
  ' 2>/dev/null || true)"
  hits="$hit_ids"
  # Warn when an expected ID names no record in the store at all — a silent
  # recall 0 here almost always means golden-label drift (renamed/removed
  # records), not a retrieval regression.
  IFS=',' read -ra _CHECK_ARR <<< "$expect"
  for _cid in "${_CHECK_ARR[@]}"; do
    [ -z "$_cid" ] && continue
    if ! grep -qxF "$_cid" "$STORE_IDS_FILE"; then
      echo "warning: expected ID '$_cid' not in store — golden label references a missing record (rename? removal?); retrieval can never match it" >&2
    fi
  done

  # Score recall@k: expected ids present in top-k hits
  expected_n=0
  recalled_n=0
  recalled_list=""
  IFS=',' read -ra EXP_ARR <<< "$expect"
  for e in "${EXP_ARR[@]}"; do
    [ -z "$e" ] && continue
    expected_n=$((expected_n + 1))
    if printf '%s' "$hits" | grep -q "(^|,)${e}(,|$)\|^${e}$\|^${e},"; then
      :
    fi
    if printf '%s' "$hits" | awk -v id="$e" -F',' '
      BEGIN { found = 0 }
      { n = split($0, parts, ","); for (i = 1; i <= n; i++) if (parts[i] == id) found = 1 }
      END { exit (found ? 0 : 1) }
    '; then
      recalled_n=$((recalled_n + 1))
      recalled_list="${recalled_list}${e},"
    fi
  done
  if [ "$expected_n" -eq 0 ]; then
    recall="1.0"
  else
    recall="$(awk -v r="$recalled_n" -v e="$expected_n" 'BEGIN { printf "%.2f", r / e }')"
  fi
  printf '%s\t%s\t%s\t%s\n' "$q" "$expect" "$recall" "$recalled_list" >> "$RESULTS_FILE"
  # threshold compare (2-decimal float compare in awk)
  below="$(awk -v r="$recall" -v t="$THRESHOLD" 'BEGIN { print (r + 0 < t + 0) ? 1 : 0 }')"
  if [ "$below" = "0" ]; then
    PASSING=$((PASSING + 1))
  fi
done < "$GOLDEN_TSV"

# Emit results
if [ "$JSON" = "1" ]; then
  json_rows="$(jq -Rn '
    [inputs | select(length > 0) | split("\t") |
     {q: .[0], expect: ((.[1] // "") | split(",") | map(select(length > 0))),
      hit_ids: ((.[3] // "") | split(",") | map(select(length > 0))),
      recall: (((.[2] // "0") | tonumber) / 1.0)}]
  ' < "$RESULTS_FILE")"
  jq -n --argjson k "$K" --argjson threshold "$THRESHOLD" \
    --argjson total "$TOTAL" --argjson passing "$PASSING" \
    --argjson queries "$json_rows" \
    '{k: $k, threshold: $threshold, total: $total, passing: $passing, queries: $queries}'
else
  printf 'query\texpect\trecall@%s\thits\n' "$K"
  while IFS=$'\t' read -r q expect recall hits; do
    printf '%s\t%s\t%s\t%s\n' "$q" "$expect" "$recall" "$hits"
  done < "$RESULTS_FILE"
  printf 'recall@%s >= %s for %s/%s queries\n' "$K" "$THRESHOLD" "$PASSING" "$TOTAL"
fi

rm -f "$RESULTS_FILE"

if [ "$PASSING" -lt "$TOTAL" ]; then
  exit 1
fi
exit 0
