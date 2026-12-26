#!/usr/bin/env bash
# team-levelup.sh — Session-end & two-stage CDR lifecycle entry point
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

_usage() {
  cat << 'EOF'
usage: team-levelup.sh [--setup]
       team-levelup.sh --promote-local <draft-file> --sub-system <sub-system> --scope <project|org-candidate> [--verifier <human:id>]
       team-levelup.sh --list-upstream
       team-levelup.sh --mint-cdr <title> [namespace] [directives-dir]
EOF
}

if [[ $# -gt 0 ]]; then
  case "$1" in
    --setup)
      output_json
      exit 0
      ;;
    --promote-local)
      shift
      promote_local_cdr "$@"
      exit $?
      ;;
    --list-upstream)
      _tl_resolve_base_dirs
      list_upstream_candidates "$PROJECT_CDR_DIR"
      exit 0
      ;;
    --mint-cdr)
      shift
      resolve_team_levelup_paths >/dev/null
      mint_cdr_slug "${1:-}" "${2:-}" "${3:-}"
      exit $?
      ;;
    -h|--help)
      _usage
      exit 0
      ;;
    --sub-system|--scope|--verifier|--draft)
      # Allow --promote-local flags in any order when --promote-local appears later
      promote_local_cdr "$@"
      exit $?
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      _usage >&2
      exit 2
      ;;
  esac
fi

# Resolve paths (function sets PROJECT_ROOT/TEAM_AI_DIRECTIVES/BRANCH globals
# directly; output is informational only — never eval it)
resolve_team_levelup_paths >/dev/null

if [[ -z "$TEAM_AI_DIRECTIVES" ]] || [[ ! -d "$TEAM_AI_DIRECTIVES" ]]; then
  echo "Team AI directives repository not configured."
  echo "Run: /team-setup"
  exit 1
fi

# Ensure adlc orphan branch exists
ensure_adlc_branch "$TEAM_AI_DIRECTIVES"

# Output setup info
echo "ADLC_BRANCH=$ADLC_BRANCH"
echo "TEAM_AI_DIRECTIVES=$TEAM_AI_DIRECTIVES"
echo "LOCAL_CDR_DRAFTS_DIR=$LOCAL_CDR_DRAFTS_DIR"
echo "PROJECT_CDR_DIR=$PROJECT_CDR_DIR"
