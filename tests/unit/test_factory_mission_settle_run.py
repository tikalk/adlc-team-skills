"""The local session settles the run through settle-run.sh (adlc-workspace#467).

Every runner must call the factory-runbook skill's settle-run.sh once, as the
last thing it does after the run AND its checks — never after a supervised
`--plan` return or a gate wait (the placement contract, ADR-amendment-2; the
lane workflow in adlc-argo-wf!168 is the reference implementation). The lane
and adlc-cli's bundled runners do it in YAML; a local factory-mission session
has no workflow, so the skill text carries the contract.

Carries no record IDs; contracts are prose tokens and headings.
"""

from pathlib import Path

ROOT = Path(__file__).parent.parent.parent
MISSION_MD = ROOT / "skills/factory/factory-mission/SKILL.md"


def _local_section():
    text = MISSION_MD.read_text(encoding="utf-8")
    start = text.index("## In a local session")
    end = text.index("\n---", start)
    return text[start:end]


def test_settle_run_is_documented_in_the_local_session_section():
    section = _local_section()
    assert "settle-run.sh" in section, "the local session must call settle-run.sh"


def test_settle_run_call_names_the_three_flags():
    section = _local_section()
    for flag in ("--run-status", "--checks", "--since"):
        assert flag in section, f"the settle-run.sh call must name {flag}"
    # The flag values settle-run.sh validates (usage contract).
    for value in ("<succeeded|failed>", "<passed|failed|none>"):
        assert value in section, f"the settle-run.sh call must show {value}"
    assert "--since <run start ISO>" in section


def test_settle_runs_only_after_the_run_and_its_checks():
    section = _local_section()
    assert "after the run and its checks" in section
    assert "never after a `--plan` return or a gate wait" in section


def test_settle_is_the_last_tracker_write_before_the_completion_record():
    section = _local_section()
    assert "the last tracker write" in section
    assert "completion record" in section
