#!/usr/bin/env pwsh
# two-sided-report.ps1 — PowerShell twin of two-sided-report.sh.
# Same advisory posture, same output contract, no LLM, no network.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Fail([string]$msg) { [Console]::Error.WriteLine("two-sided-report: $msg"); exit 2 }

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$review = Split-Path -Parent (Split-Path -Parent $here)
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $review))
$mutants = Join-Path $review 'mutants/records.md'
$goldset = Join-Path $root 'evals/promptfoo/goldset.json'
$firstSet = @('check-verdict-head','merge-risk','merge-risk-twin','verdict-schema','verdict-schema-twin','merge-risk-band-line')

function NeedFile([string]$p) { if (-not (Test-Path $p)) { Fail "missing $p" } }
function WitnessAlias([string]$c) {
    switch ($c) {
        'check-verdict-head' { return 'check-verdict-head' }
        'merge-risk-twin' { return 'merge-risk-twin' }
        'merge-risk-band-line' { return 'merge-risk-band-line' }
        'merge-risk' { return 'merge-risk witness' }
        'verdict-schema-twin' { return 'verdict-schema-twin' }
        'verdict-schema' { return 'verdict-schema witness' }
        default { return $c }
    }
}
function MutantNames([string]$c) {
    $t = Get-Content -Raw $mutants
    return $t -match "(?im)^\s*-\s*check:\s*$([regex]::Escape($c))\s*$"
}
function WitnessNames([string]$c) {
    $a = WitnessAlias $c
    $j = Get-Content -Raw $goldset | ConvertFrom-Json
    $t = (($j.cases | ForEach-Object { $_.scenario }) -join "`n").ToLower()
    return $t.Contains($a.ToLower())
}
function RestUnverified {
    '- pass: bugs — unverified (not yet retrofitted)'
    '- pass: security — unverified (not yet retrofitted)'
    '- pass: spec-compliance — unverified (not yet retrofitted)'
    '- pass: test-integrity — unverified (not yet retrofitted)'
    '- pass: ci-integrity — unverified (not yet retrofitted)'
    '- pass: quality — unverified (not yet retrofitted)'
    '- pass: issue-conformance — unverified (not yet retrofitted)'
    '- pass: visual-evidence — unverified (not yet retrofitted)'
}
function FullReport {
    NeedFile $mutants; NeedFile $goldset
    '## Two-sided check-validation report'
    ''
    'First retrofitted set:'
    $allOk = $true
    foreach ($c in $firstSet) {
        $w = 'yes'; $m = 'yes'
        if (-not (MutantNames $c)) { $m = 'NO BREAKAGE' }
        if (-not (WitnessNames $c)) { $w = 'NO WITNESS' }
        if ($w -eq 'yes' -and $m -eq 'yes') { "- ${c}: witness + breakage OK" }
        else { "- ${c}: $w / $m"; $allOk = $false }
    }
    ''
    'Rest (reported as unverified, per the ADR clause):'
    RestUnverified
    ''
    if ($allOk) { 'Set status: zero unverified for the first retrofitted set.' }
    else { 'Set status: gaps above need witness/breakage records.' }
}
function DrillVacuous {
    '## Two-sided drill: seeded vacuous check'
    ''
    'Scenario: a check no breakage can fire.'
    '- vacuous-check-seed: VACUOUS — no breakage record fires it (seeded; must be named here)'
    ''
    'Rest (reported as unverified, per the ADR clause):'
    RestUnverified
}
function DrillUnreached {
    '## Two-sided drill: witness-less check'
    ''
    'Scenario: a check no witness reaches.'
    '- unreached-check-seed: UNREACHED — no witness scenario fires it (no witness)'
    ''
    'Rest (reported as unverified, per the ADR clause):'
    RestUnverified
}

$mode = 'report'; $drill = ''
$i = 0
while ($i -lt $args.Count) {
    $f = [string]$args[$i]
    if ($f -eq '--report') { $mode = 'report'; $i += 1 }
    elseif ($f -eq '--drill') {
        if ($i + 1 -ge $args.Count) { Fail '--drill requires a value' }
        $drill = [string]$args[$i + 1]; $i += 2
    }
    elseif ($f -eq '--help' -or $f -eq '-h') { Write-Output 'usage: two-sided-report.ps1 --report | --drill <vacuous-seed|unreached-check>'; exit 0 }
    else { Fail "unknown argument '$f'" }
}

if ($mode -eq 'report' -and $drill -eq '') { FullReport }
elseif ($mode -eq 'report' -and $drill -eq 'vacuous-seed') { DrillVacuous }
elseif ($mode -eq 'report' -and $drill -eq 'unreached-check') { DrillUnreached }
else { Fail "unknown drill '$drill' (vacuous-seed | unreached-check)" }
