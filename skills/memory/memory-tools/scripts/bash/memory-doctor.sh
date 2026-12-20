#!/usr/bin/env bash
# OKF v0.3 Invariant Linter, similarTo Dedup & Write-Path Guardrails wrapper (Bash).
# Invokes ../lib/memory_doctor.py with identical CLI arguments as memory-doctor.ps1.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_SCRIPT="$SCRIPT_DIR/../lib/memory_doctor.py"

if command -v python3 >/dev/null 2>&1; then
    PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
    PYTHON_BIN="python"
else
    echo "error: python3 or python is required to run memory-doctor" >&2
    exit 127
fi

exec "$PYTHON_BIN" "$LIB_SCRIPT" "$@"
