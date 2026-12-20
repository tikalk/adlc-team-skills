#!/usr/bin/env bash
# Unified OKF v0.3 memory & draft statistics wrapper (Bash).
# Invokes ../lib/memory_stats.py with identical CLI arguments as memory-stats.ps1.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_SCRIPT="$SCRIPT_DIR/../lib/memory_stats.py"

if command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
    PYTHON_BIN="python"
else
    echo "error: python3 or python is required to run memory-stats" >&2
    exit 127
fi

exec "$PYTHON_BIN" "$LIB_SCRIPT" "$@"
