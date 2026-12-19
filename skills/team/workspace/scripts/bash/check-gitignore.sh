#!/usr/bin/env bash
# check-gitignore.sh — pin the R7 gitignore allowlist in this repo's .gitignore.
#
# Fails when:
#   1. a rule of the canonical allowlist is missing (a workspace --init setup
#      would add it, leaving .gitignore dirty in every runner pod);
#   2. new machine runtime state under .adlc/ is not ignored;
#   3. a tracked R7 exception (or this repo's own tracked exceptions, passed
#      via --tracked with exact paths) is ignored;
#   4. a tracked file is ignored.
# The canonical list is read from paths.sh next to this script; otherwise only
# checks 2-4 run (with the workspace-specific tracked exceptions still enforced
# via ADLC_TRACKED_EXCEPTIONS or --tracked).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

paths="${ADLC_PATHS_SH:-$(dirname "$0")/paths.sh}"
if [ -f "$paths" ]; then
  # shellcheck disable=SC1090
  source "$paths"
  for rule in "${GITIGNORE_RULES_ALLOWLIST[@]}"; do
    grep -qxF -- "$rule" .gitignore || bad "R7 rule missing from .gitignore: $rule"
  done
else
  echo "note: $paths not checked out; skipping the verbatim-rule check" >&2
fi

for p in .adlc/workflows/runs/new-run/state.json .adlc/architect/other.json \
         .adlc/worktrees/x/file .adlc/workspaces/x .adlc/evals/results/r.json \
         .adlc/team-levelup-report.md .adlc/memory/index.json; do
  git check-ignore -q --no-index "$p" || bad "runtime path not ignored: $p"
done

# Workspace-specific tracked exceptions: exact repo-relative paths that must
# stay tracked in THIS repo (R7 allows per-repo extensions — see the comment
# block under .gitignore's R7 section). Pass as: --tracked <path> [--tracked <path>...]
# or via the ADLC_TRACKED_EXCEPTIONS array. The R7 core exceptions (below)
# are always enforced; --tracked only ADDS repo-specific ones.
core_tracked=(
  .adlc/init-options.json .adlc/workspace.yml .adlc/drafts/adr/ADR-1.md
  .adlc/evals/suite.yml .adlc/memory/evals/holdout.json .adlc/issues-provider.yml
  .adlc/architect/state.json
)
extra_tracked=()
while [ $# -gt 0 ]; do
  case "$1" in
    --tracked) [ $# -ge 2 ] || { bad "usage: --tracked <path>"; exit 1; }
      extra_tracked+=("$2"); shift 2 ;;
    -h|--help) echo "usage: check-gitignore.sh [--tracked <repo-relative-path>]..."; exit 0 ;;
    *) bad "usage: check-gitignore.sh [--tracked <repo-relative-path>]..."; exit 1 ;;
  esac
done
if [ -n "${ADLC_TRACKED_EXCEPTIONS:-}" ]; then
  # shellcheck disable=SC2206
  extra_tracked+=(${ADLC_TRACKED_EXCEPTIONS})
fi
for p in "${core_tracked[@]}" "${extra_tracked[@]}"; do
  if git check-ignore -q --no-index "$p"; then bad "tracked exception is ignored: $p"; fi
done

tracked_ignored="$(git ls-files -ci --exclude-standard)"
[ -z "$tracked_ignored" ] || bad "tracked files are ignored: $(echo "$tracked_ignored" | tr '\n' ' ')"

[ "$fail" = 0 ] && echo "R7 gitignore allowlist: OK"
exit "$fail"
