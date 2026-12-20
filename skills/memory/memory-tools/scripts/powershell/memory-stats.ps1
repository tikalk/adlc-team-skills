# Unified OKF v0.3 memory & draft statistics wrapper (PowerShell).
# Invokes ../lib/memory_stats.py with identical CLI arguments as memory-stats.sh.
$ErrorActionPreference = "Stop"

$LibScript = Join-Path $PSScriptRoot "../lib/memory_stats.py"

$PythonCmd = Get-Command python3 -ErrorAction SilentlyContinue
if (-not $PythonCmd) {
    $PythonCmd = Get-Command python -ErrorAction SilentlyContinue
}
if (-not $PythonCmd) {
    [Console]::Error.WriteLine("error: python3 or python is required to run memory-stats")
    exit 127
}

& $PythonCmd.Source $LibScript @args
exit $LASTEXITCODE
