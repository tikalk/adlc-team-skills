#!/usr/bin/env bash
# Deterministic OKF v0.3 Index Compiler wrapper (Bash).
# Invokes ../lib/memory_index.py with identical CLI arguments as memory-index.ps1.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_SCRIPT="$SCRIPT_DIR/../lib/memory_index.py"

if command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
    PYTHON_BIN="python"
else
    echo "error: python3 or python is required to run memory-index" >&2
    exit 127
fi

exec "$PYTHON_BIN" "$LIB_SCRIPT" "$@"
