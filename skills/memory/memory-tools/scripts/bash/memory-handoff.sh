#!/usr/bin/env bash
# memory-handoff.sh — Regenerate the gitignored .adlc/handoff.md working-state
# anchor from authoritative state (git status, HEAD, modified docs/memory).
# Never summarizes a prior handoff: every run rebuilds from scratch.
# Spec §6.3.3; pure Bash; zero Python dependencies.
#
# CLI: memory-handoff.sh [--regen] [--cwd <dir>]
# Sections: ## Task / ## Touched Files / ## Open Decisions / ## HEAD / ## Links
set -euo pipefail

_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=memory-core.sh
source "$_SCRIPT_DIR/memory-core.sh"

CWD="."
REGEN=0

while [ $# -gt 0 ]; do
  case "$1" in
    --regen) REGEN=1; shift ;;
    --cwd) CWD="${2:-.}"; shift 2 ;;
    -h|--help)
      cat <<'MCHELP'
usage: memory-handoff.sh [--regen] [--cwd <dir>]

Regenerates the gitignored .adlc/handoff.md from authoritative git state:
  ## Task            current branch + short subject (authoritative state)
  ## Touched Files   git status porcelain (staged + unstaged + untracked)
  ## Open Decisions  modified/added files under docs/adlc/memory/ + pending drafts
  ## HEAD            full commit SHA of HEAD
  ## Links           [[wikilink]] pointers to the touched memory records
Never summarizes a prior handoff — every run is a full regeneration.
MCHELP
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [ "$REGEN" != "1" ]; then
  echo "nothing to do: pass --regen" >&2
  exit 2
fi

RESOLVED_CWD="$(mc_abs_dir "$CWD")"
if [ -z "$RESOLVED_CWD" ]; then
  RESOLVED_CWD="$CWD"
fi

command -v git >/dev/null 2>&1 || { echo "error: git not found" >&2; exit 1; }
if ! git -C "$RESOLVED_CWD" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "error: not a git work tree: $RESOLVED_CWD" >&2
  exit 1
fi

REPO_TOP="$(git -C "$RESOLVED_CWD" rev-parse --show-toplevel)"
BRANCH="$(git -C "$REPO_TOP" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "(detached)")"
SUBJECT="$(git -C "$REPO_TOP" log -1 --pretty=%s 2>/dev/null || echo "(no commits)")"
HEAD_SHA="$(git -C "$REPO_TOP" rev-parse HEAD 2>/dev/null || echo "(no commits)")"

# Touched files: porcelain status, stable sort, one path per line.
TOUCHED="$(git -C "$REPO_TOP" status --porcelain 2>/dev/null \
  | awk '{ status = substr($0, 1, 2); path = substr($0, 4); sub(/^"/, "", path); sub(/"$/, "", path); print path "\t" status }' \
  | awk -F'\t' '$1 != ".adlc/handoff.md" && $1 !~ /^\.adlc\// { print $1 }' \
  | LC_ALL=C sort -u || true)"

# Open decisions: touched files under docs/memory/ (any layout), plus
# pending drafts under .adlc/drafts/.
MEM_CHANGES="$(printf '%s\n' "$TOUCHED" | grep -E '^docs/(memory|adlc/memory)/' || true)"
DRAFT_CHANGES="$(git -C "$REPO_TOP" status --porcelain 2>/dev/null \
  | awk '{ status = substr($0, 1, 2); path = substr($0, 4); sub(/^"/, "", path); sub(/"$/, "", path); print path }' \
  | grep -E '^\.adlc/drafts/' | LC_ALL=C sort -u || true)"

TARGET="$REPO_TOP/.adlc/handoff.md"
mkdir -p "$REPO_TOP/.adlc"
TMP="$(mktemp "${TMPDIR:-/tmp}/mc-handoff.XXXXXX")"

{
  printf '# Handoff\n\n'
  printf '> Regenerated from authoritative git state by memory-handoff. Never edited by hand.\n\n'
  printf '## Task\n\n'
  printf -- '- Branch: %s\n' "$BRANCH"
  printf -- '- Last commit subject: %s\n' "$SUBJECT"
  printf '\n## Touched Files\n\n'
  if [ -n "$TOUCHED" ]; then
    printf '%s\n' "$TOUCHED" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      printf -- '- %s\n' "$f"
    done
  else
    printf -- '- (clean working tree)\n'
  fi
  printf '\n## Open Decisions\n\n'
  if [ -n "$MEM_CHANGES" ]; then
    printf '%s\n' "$MEM_CHANGES" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      printf -- '- memory state change: %s\n' "$f"
    done
  fi
  if [ -n "$DRAFT_CHANGES" ]; then
    printf '%s\n' "$DRAFT_CHANGES" | while IFS= read -r f; do
      [ -z "$f" ] && continue
      printf -- '- pending draft: %s\n' "$f"
    done
  fi
  if [ -z "$MEM_CHANGES" ] && [ -z "$DRAFT_CHANGES" ]; then
    printf -- '- (no memory state changes in the working tree)\n'
  fi
  printf '\n## HEAD\n\n'
  printf '%s\n' "$HEAD_SHA"
  printf '\n## Links\n\n'
  # [[wikilink]] pointers: touched memory records (without extension).
  printf '%s\n' "$MEM_CHANGES" | while IFS= read -r f; do
    [ -z "$f" ] && continue
    base="$(basename -- "$f")"
    base="${base%.md}"
    case "$base" in
      adr|pdr|chdr|cdr|index|log|MEMORY|memory|migration|README|readme) continue ;;
    esac
    printf -- '- [[%s]]\n' "$base"
  done
  if [ -z "$MEM_CHANGES" ]; then
    printf -- '- (no memory record links)\n'
  fi
} > "$TMP"

mc_atomic_write "$TARGET" "$TMP"
rm -f "$TMP"
exit 0
