#Requires -Version 7.0
<#
.SYNOPSIS
 Layer 5 pre-activation trace simulation (PowerShell twin of
 memory-guard-replay.sh). Replays a recorded pre-tool-use call trace (JSONL)
 against a compiled policy bundle and reports how many calls WOULD have been
 denied — use before flipping .hooks.json from log-only to enforce.

 Matching functions are dot-sourced from memory-guard.ps1 (-SourceOnly) so the
 replay and the live guard can never diverge.

 Usage:
   memory-guard-replay.ps1 -TracePath <calls.jsonl> -BundleFile <memory-guard.yml>

 Output (single line): {"total":N,"would_deny":n,"denied":[{"index":i,"call":{...},"reason":"...","id":"..."}]}
 Exit codes: 0 ok, 2 infra error (missing bundle, unreadable trace).
#>

param(
    [string]$TracePath,
    [string]$BundleFile
)

$ErrorActionPreference = 'Stop'

function Show-Usage {
    [Console]::Error.WriteLine('usage: memory-guard-replay.ps1 -TracePath <calls.jsonl> -BundleFile <memory-guard.yml>')
}

if (-not $TracePath -or -not $BundleFile) { Show-Usage; exit 2 }
if (-not (Test-Path -LiteralPath $BundleFile -PathType Leaf)) {
    [Console]::Error.WriteLine("error: bundle not found: $BundleFile"); exit 2
}
if (-not (Test-Path -LiteralPath $TracePath -PathType Leaf)) {
    [Console]::Error.WriteLine("error: trace not found: $TracePath"); exit 2
}

# Source the live guard's matcher (no CLI dispatch).
$guardPath = Join-Path $PSScriptRoot 'memory-guard.ps1'
if (-not (Get-Command -Name 'Mg-Match' -ErrorAction SilentlyContinue)) {
    . $guardPath -SourceOnly
}

$total = 0
$wouldDeny = 0
$denied = [System.Collections.Generic.List[object]]::new()
$idx = 0

foreach ($raw in (Get-Content -LiteralPath $TracePath)) {
    $idx++
    $line = $raw.Trim()
    if (-not $line) { continue }
    try {
        $obj = $line | ConvertFrom-Json
    } catch { continue }
    $total++
    $callJson = $obj | ConvertTo-Json -Compress -Depth 8
    $verdictJson = Mg-Match -CallJson $callJson -BundlePath $BundleFile -WithId
    $verdict = $verdictJson | ConvertFrom-Json
    if ($verdict.decision -eq 'deny') {
        $wouldDeny++
        $denied.Add([ordered]@{
            index = $idx - 1
            call = $obj
            reason = $verdict.reason
            id = $verdict.id
        })
    }
}

$out = [ordered]@{
    total = $total
    would_deny = $wouldDeny
    denied = $denied
}
$enc = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $enc
Write-Output ($out | ConvertTo-Json -Compress -Depth 6)
