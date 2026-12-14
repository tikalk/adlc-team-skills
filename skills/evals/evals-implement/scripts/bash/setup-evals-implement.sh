#!/usr/bin/env bash
# setup-evals-implement.sh — Setup for evals-init (self-contained)
set -euo pipefail

resolve_project_root() {
  local dir
  dir="$(pwd)"
  while [[ "$dir" != "/" ]]; do
    if [[ -d "${dir}/.adlc" ]]; then
      echo "$dir"
      return
    fi
    dir="$(dirname "$dir")"
  done
  git rev-parse --show-toplevel 2>/dev/null || pwd
}

resolve_team_ai_directives() {
  local project_root="$1"
  local td="${TEAM_AI_DIRECTIVES:-}"
  [[ -n "$td" ]] && { echo "$td"; return; }
  # local file (untracked) wins over the tracked one; a relative value is relative to the project root
  local f
  for f in "${project_root}/.adlc/init-options.local.json" "${project_root}/.adlc/init-options.json"; do
    [[ -f "$f" ]] || continue
    td=$(jq -r '.team_ai_directives // empty' "$f" 2>/dev/null || true)
    if [[ -n "$td" ]]; then
      case "$td" in /*|'~'*|[A-Za-z]:*) ;; *) td="${project_root}/${td#./}" ;; esac
      echo "$td"; return
    fi
  done
  echo "${project_root}/team-ai-directives"
}

resolve_branch() {
  git branch --show-current 2>/dev/null || echo "unknown"
}

PROJECT_ROOT=$(resolve_project_root)
TEAM_AI_DIRECTIVES=$(resolve_team_ai_directives "$PROJECT_ROOT")
BRANCH=$(resolve_branch)

jq -n --arg rr "$PROJECT_ROOT" --arg td "$TEAM_AI_DIRECTIVES" --arg br "$BRANCH" \
  '{REPO_ROOT:$rr,TEAM_AI_DIRECTIVES:$td,BRANCH:$br}'