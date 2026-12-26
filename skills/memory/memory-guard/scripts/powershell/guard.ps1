# memory-guard hook shim — dispatches to the canonical memory-tools guard.
# Single source of truth stays in memory-tools (skill-local ADR); this shim
# only bridges the hook dispatcher to it, resolving the sibling from the
# installed location.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Resolve-Path (Join-Path $here "..\..\..")
& (Join-Path $root "memory-tools\scripts\powershell\memory-guard.ps1") -Check @args
