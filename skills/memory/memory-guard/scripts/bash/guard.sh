#!/usr/bin/env bash
# memory-guard hook shim — dispatches to the canonical memory-tools guard.
# The single source of truth stays skill-local in memory-tools
# (ADR-amendment-1-runbook-scripts-stay-skill-local-relocation-to: no
# vendored copies); this shim only bridges the hook dispatcher (which runs a
# skill's own scripts: entry) to it. The sibling is resolved from this
# script's installed location, so it works both in the skills repo checkout
# and in an installed .agents/skills tree.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
exec "$root/memory-tools/scripts/bash/memory-guard.sh" --check
