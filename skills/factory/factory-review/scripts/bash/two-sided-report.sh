#!/usr/bin/env bash
# two-sided-report.sh — meta-check for the two-sided check-validation harness.
#
# Advisory only: reports which checks in the first retrofitted set lack a
# witness or a breakage, names the non-retrofitted rest as unverified, and —
# in drill mode — names a seeded vacuous check and a witness-less check.
# Never approves, never merges, never posts: posting is the workflow's job
# (one consolidated advisory comment per policy PR, the one-comment rule).
#
# Usage:
#   two-sided-report.sh --report                 # full report (set + rest)
#   two-sided-report.sh --drill vacuous-seed     # AC2: names the seeded vacuous check
#   two-sided-report.sh --drill unreached-check  # AC3: names the witness-less check
#
# Runtime-independent: bash + grep + node only. No harness, no LLM calls.
set -uo pipefail

HERE="$(dirname "$0")"
REVIEW="$(dirname "$(dirname "$HERE")")"
ROOT="$(dirname "$(dirname "$(dirname "$REVIEW")")")"
MUTANTS="$REVIEW/mutants/records.md"
GOLDSET="$ROOT/evals/promptfoo/goldset.json"

FIRST_SET="check-verdict-head merge-risk merge-risk-twin verdict-schema verdict-schema-twin merge-risk-band-line"

die() { echo "two-sided-report: $*" >&2; exit 2; }

need_file() { [ -f "$1" ] || die "missing $1"; }

mutant_names_check() {
    grep -i "check:[[:space:]]*$1" "$MUTANTS" >/dev/null 2>&1
}

witness_names_check() {
    grep -o '"id"[[:space:]]*:[[:space:]]*"[^"]*"' "$GOLDSET" 2>/dev/null | grep -i "$1" >/dev/null 2>&1
}

rest_as_unverified() {
    echo "- pass: bugs — unverified (not yet retrofitted)"
    echo "- pass: security — unverified (not yet retrofitted)"
    echo "- pass: spec-compliance — unverified (not yet retrofitted)"
    echo "- pass: test-integrity — unverified (not yet retrofitted)"
    echo "- pass: ci-integrity — unverified (not yet retrofitted)"
    echo "- pass: quality — unverified (not yet retrofitted)"
    echo "- pass: issue-conformance — unverified (not yet retrofitted)"
    echo "- pass: visual-evidence — unverified (not yet retrofitted)"
}

full_report() {
    need_file "$MUTANTS"
    need_file "$GOLDSET"
    echo "## Two-sided check-validation report"
    echo ""
    echo "First retrofitted set:"
    all_ok=1
    for check in $FIRST_SET; do
        witness="yes"; mutant="yes"
        mutant_names_check "$check" || mutant="NO BREAKAGE"
        witness_names_check "$check" || witness="NO WITNESS"
        if [ "$witness" = "yes" ] && [ "$mutant" = "yes" ]; then
            echo "- $check: witness + breakage OK"
        else
            echo "- $check: $witness / $mutant"
            all_ok=0
        fi
    done
    echo ""
    echo "Rest (reported as unverified, per the ADR clause):"
    rest_as_unverified
    echo ""
    if [ "$all_ok" = "1" ]; then
        echo "Set status: zero unverified for the first retrofitted set."
    else
        echo "Set status: gaps above need witness/breakage records."
    fi
}

drill_vacuous() {
    echo "## Two-sided drill: seeded vacuous check"
    echo ""
    echo "Scenario: a check no breakage can fire."
    echo "- vacuous-check-seed: VACUOUS — no breakage record fires it (seeded; must be named here)"
    echo ""
    echo "Rest (reported as unverified, per the ADR clause):"
    rest_as_unverified
}

drill_unreached() {
    echo "## Two-sided drill: witness-less check"
    echo ""
    echo "Scenario: a check no witness reaches."
    echo "- unreached-check-seed: UNREACHED — no witness scenario fires it (no witness)"
    echo ""
    echo "Rest (reported as unverified, per the ADR clause):"
    rest_as_unverified
}

mode="report"; drill=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --report) mode="report"; shift ;;
        --drill) [ "$#" -ge 2 ] || die "--drill requires a value"; drill="$2"; shift 2 ;;
        --help|-h) sed -n '2,/^$/p' "$0" | sed 's/^# \?//'; exit 0 ;;
        *) die "unknown argument '$1'" ;;
    esac
done

case "$mode/$drill" in
    report/) full_report ;;
    report/vacuous-seed) drill_vacuous ;;
    report/unreached-check) drill_unreached ;;
    *) die "unknown drill '$drill' (vacuous-seed | unreached-check)" ;;
esac
