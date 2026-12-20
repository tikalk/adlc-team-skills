# Deterministic OKF v0.3 Index Compiler wrapper (PowerShell).
# Invokes ../lib/memory_index.py with identical CLI arguments as memory-index.sh.
$ErrorActionPreference = "Stop"

$LibScript = Join-Path $PSScriptRoot "../lib/memory_index.py"

$PythonCmd = Get-Command python3 -ErrorAction SilentlyContinue
if (-not $PythonCmd) {
    $PythonCmd = Get-Command python -ErrorAction SilentlyContinue
}
if (-not $PythonCmd) {
    [Console]::Error.WriteLine("error: python3 or python is required to run memory-index")
    exit 127
}

& $PythonCmd.Source $LibScript @args
exit $LASTEXITCODE
