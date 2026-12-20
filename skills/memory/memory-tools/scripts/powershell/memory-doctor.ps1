# OKF v0.3 Invariant Linter, similarTo Dedup & Write-Path Guardrails wrapper (PowerShell).
# Invokes ../lib/memory_doctor.py with identical CLI arguments as memory-doctor.sh.
$ErrorActionPreference = "Stop"

$LibScript = Join-Path $PSScriptRoot "../lib/memory_doctor.py"

$PythonCmd = Get-Command python3 -ErrorAction SilentlyContinue
if (-not $PythonCmd) {
    $PythonCmd = Get-Command python -ErrorAction SilentlyContinue
}
if (-not $PythonCmd) {
    [Console]::Error.WriteLine("error: python3 or python is required to run memory-doctor")
    exit 127
}

& $PythonCmd.Source $LibScript @args
exit $LASTEXITCODE
