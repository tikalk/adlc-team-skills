#!/usr/bin/env bash
# commit-drafts.sh — commit one class's draft rulings before its context gate (adlc-workspace#33).
# PowerShell twin: scripts/powershell/commit-drafts.ps1.
#
# Usage: commit-drafts.sh <class>   (adr | pdr | cdr | chdr | evals; cwd = project root)
#
# A context gate builds its decision list from git history and halts on any
# record under its glob that differs from HEAD, and the leaf clarify skills
# do not commit. This step commits exactly the class's gate glob (the
# ledger-lib.sh record_glob) and nothing else: other staged or modified
# paths are left as they are.
#
# Idempotent: nothing differing from HEAD under the glob → no commit, exit 0.
# A nested pause re-runs the whole lane on resume, so this step can run
# again on a head that moved since; it always commits on the current HEAD.
set -euo pipefail
# shellcheck source=ledger-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ledger-lib.sh"

cls="${1:?usage: commit-drafts.sh <adr|pdr|cdr|chdr|evals>}"
record_prefix "$cls" >/dev/null || { echo "commit-drafts: unknown class '$cls'" >&2; exit 2; }
spec=":(glob)$(record_glob "$cls")"

git add -A -- "$spec"
if git diff --cached --quiet -- "$spec"; then
  echo "$cls: no draft changes to commit"
  exit 0
fi
git commit -q -m "docs($cls): record factory-clarify rulings" -- "$spec"
echo "$cls: committed draft rulings at $(git rev-parse --short HEAD)"
