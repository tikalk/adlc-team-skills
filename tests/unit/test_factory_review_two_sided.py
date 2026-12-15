"""Two-sided check validation (AC1-AC3): witness + breakage records exist and the meta-check names gaps.

TDD RED step: nothing in `mutants/`, no two-sided report script, and no
witness/breakage wiring exists yet, so every assertion below FAILS until the
harness lands. The observed checks are frozen by the verdict contract (the
harness observes, it never alters marker grammar) and the report names the
non-retrofitted rest as unverified (the ADR's "rest reported as unverified"
clause), never claims them.
"""
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
REVIEW = ROOT / "skills/factory/factory-review"
MUTANTS_DIR = REVIEW / "mutants"
REPORT_BASH = REVIEW / "scripts/bash/two-sided-report.sh"
REPORT_PWSH = REVIEW / "scripts/powershell/two-sided-report.ps1"
WORKFLOW = ROOT / ".github/workflows/two-sided-report.yml"

GOLDSET = ROOT / "evals/promptfoo/goldset.json"

FIRST_SET = [
    "check-verdict-head",
    "merge-risk",
    "merge-risk-twin",
    "verdict-schema",
    "verdict-schema-twin",
    "merge-risk-band-line",
]


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _goldset_ids():
    import json
    data = json.loads(GOLDSET.read_text(encoding="utf-8"))
    return {c.get("id", "") for c in data.get("cases", [])}


def test_mutants_dir_exists_with_breakage_records():
    """AC1: one breakage record per check in the first retrofitted set."""
    assert MUTANTS_DIR.is_dir(), f"missing mutants dir: {MUTANTS_DIR}"
    text = "\n".join(p.read_text(encoding="utf-8") for p in MUTANTS_DIR.iterdir() if p.is_file())
    for check in FIRST_SET:
        assert check in text, f"no breakage record names check {check!r}"


def test_mutant_records_carry_path_line_old_new_and_trigger():
    """AC1: each breakage record pins path-from-root, line, old->new, triggering input."""
    assert MUTANTS_DIR.is_dir(), f"missing mutants dir: {MUTANTS_DIR}"
    files = [p for p in MUTANTS_DIR.iterdir() if p.is_file()]
    assert files, "mutants dir holds no records"
    needed = ("path", "line", "old", "new", "trigger")
    for path in files:
        text = path.read_text(encoding="utf-8").lower()
        for token in needed:
            assert token in text, f"{path.name}: breakage record missing {token!r}"


def test_witness_scenarios_exist_in_goldset():
    """AC1: every check in the set has a named firing scenario in the goldset."""
    goldset_text = GOLDSET.read_text(encoding="utf-8").lower()
    import json
    scenarios = " ".join(c.get("scenario", "") for c in json.loads(GOLDSET.read_text(encoding="utf-8")).get("cases", [])).lower()
    witness_aliases = {
        "check-verdict-head": ("check-verdict-head",),
        "merge-risk": ("merge-risk witness",),
        "merge-risk-twin": ("merge-risk-twin",),
        "verdict-schema": ("verdict-schema witness",),
        "verdict-schema-twin": ("verdict-schema-twin",),
        "merge-risk-band-line": ("merge-risk-band-line",),
    }
    for check in FIRST_SET:
        aliases = witness_aliases.get(check, (check,))
        assert any(a in scenarios for a in aliases), f"no witness scenario names {check!r}"


def test_two_sided_report_script_exists_with_twins():
    """AC6 support: the meta-check report script exists as bash + powershell twins."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    assert REPORT_PWSH.exists(), f"missing report twin: {REPORT_PWSH}"


def test_two_sided_report_names_unreached_checks_and_unfired_mutants():
    """AC2/AC3: seeded vacuous and witness-less drills surface in the report output."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--drill", "vacuous-seed"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "vacuous" in result.stdout.lower(), "report never names the seeded vacuous check"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--drill", "unreached-check"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "unreached" in result.stdout.lower() or "no witness" in result.stdout.lower(), \
        "report never names the witness-less check"


def test_two_sided_report_names_rest_as_unverified():
    """ADR clause: checks outside the set are named as unverified, never claimed."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--report"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "unverified" in result.stdout.lower(), "report never names the non-retrofitted rest"


def test_two_sided_workflow_exists_and_is_advisory():
    """AC6: per-policy-PR trigger exists; advisory only (never a required check)."""
    assert WORKFLOW.exists(), f"missing workflow: {WORKFLOW}"
    text = _read(WORKFLOW)
    assert "pull_request" in text, "workflow never triggers per policy PR"
    assert "advisory" in text.lower(), "workflow must declare its advisory posture"


def test_two_sided_workflow_posts_one_comment():
    """AC6 one-comment rule: the workflow carries one advisory marker, updated not duplicated."""
    assert WORKFLOW.exists(), f"missing workflow: {WORKFLOW}"
    text = _read(WORKFLOW)
    assert "factory-review:two-sided-report" in text, "workflow carries no one-comment marker"
