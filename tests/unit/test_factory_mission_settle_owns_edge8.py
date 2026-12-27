"""The pre-checks label move is gone — settle-run.sh owns edge 8 (adlc-workspace#468).

Every runner calls settle-run.sh at run end now (the lane: adlc-argo-wf!168;
adlc-cli's bundled runners: tikalk/adlc-cli#148; local sessions: the skill
text, adlc-team-skills#244), so factory-mission no longer moves the issue to
`validation` during the run — a "validation" said before the run-end settle
is the #248 window this closes. settle-run.sh decides the label from the
run, the checks and the open code MR together: `executing` → `validation`
(edge 8) or `executing` → `spec-gated` (edge 12).

Kept, deliberately: the `--plan` early exit (keeps `executing` for Phase 2)
and the `DECISION_RECORDS_CAPTURE_NEEDED` halt (`executing` → `spec-gated`
directly — settle-run's other half).

Carries no record IDs; contracts are prose tokens and headings.
"""

from pathlib import Path

ROOT = Path(__file__).parent.parent.parent
MISSION_MD = ROOT / "skills/factory/factory-mission/SKILL.md"
TRACKER_MD = ROOT / "skills/factory/factory-runbook/references/tracker-integration.md"
SETTLE_SH = ROOT / "skills/factory/factory-runbook/scripts/bash/settle-run.sh"


def _text():
    return MISSION_MD.read_text(encoding="utf-8")


def _section(text, start, end):
    s = text.index(start)
    return text[s:text.index(end, s)]


def _factory_run(text):
    return _section(text, "## In a factory run", "## In a local session")


def _local_session(text):
    return _section(text, "## In a local session", "\n---")


def _row8():
    line = next(
        ln for ln in TRACKER_MD.read_text(encoding="utf-8").splitlines()
        if ln.startswith("| 8 |")
    )
    return [c.strip() for c in line.split("|")[1:-1]]


# ── (a) the pre-checks validation move is gone from factory-mission ────────


def test_no_runner_step_moves_the_issue_to_validation():
    text = _text()
    assert "set-lifecycle.sh --issue <issue ref> --to validation" not in text, (
        "factory-mission must not instruct an executing -> validation move: "
        "settle-run.sh owns edge 8 at run end (adlc-workspace#468)"
    )
    assert "move the issue from `executing` to `validation`" not in text


def test_factory_run_step_3_has_no_label_move():
    step3 = next(
        (ln for ln in _factory_run(_text()).splitlines() if ln.strip().startswith("3.")),
        "",
    )
    assert step3, "factory-run step 3 must exist"
    assert "set-lifecycle.sh --to validation" not in step3, (
        "step 3 must not move the label to validation: settle-run.sh owns edge 8"
    )
    assert "not yours to move" in step3


def test_phase_6_no_longer_moves_validation():
    phase6 = _text()[_text().index("### Phase 6"):]
    assert "executing` to `validation" not in phase6


def test_run_end_settle_paragraph_stays_in_the_local_session():
    section = _local_session(_text())
    assert "settle-run.sh --run-status" in section
    assert "the run-end check decides the issue's lifecycle label" in section
    assert "the last tracker write before the completion record" in section


def test_factory_run_step_3_points_at_the_runner_not_an_agent_settle_call():
    step3 = next(
        (ln for ln in _factory_run(_text()).splitlines() if ln.strip().startswith("3.")),
        "",
    )
    assert step3, "factory-run step 3 must exist"
    assert "Run the run-end check" not in step3, (
        "step 3 must not tell the mission agent to run the run-end check: "
        "in a factory run the runner calls settle-run.sh after the run and "
        "its checks (#468 review I1)"
    )
    assert "settle-run.sh" not in step3, (
        "step 3 must not name settle-run.sh as a mission action: the runner "
        "owns it after the run and its checks (#468 review I1)"
    )
    assert "not yours to move" in step3
    assert "adlc-workspace#248" in step3
    assert "never leave the issue on `executing`" in step3


def test_local_session_run_end_settle_still_instructs_the_call():
    section = _local_session(_text())
    assert "call the `factory-runbook` skill's `bash scripts/bash/settle-run.sh" in section, (
        "the local-session run-end settle is the one place the agent calls "
        "settle-run.sh"
    )


# ── kept halves, pinned so the removal cannot eat them ─────────────────────


def test_plan_early_exit_path_is_kept():
    step2 = _factory_run(_text()).split("3. ")[0]
    assert "without moving the issue to `validation`" in step2
    assert "keep `executing` on the issue for Phase 2" in step2


def test_decision_records_halt_still_moves_spec_gated():
    text = _text()
    step2 = _factory_run(text).split("3. ")[0]
    assert "move lifecycle from `executing` back to `spec-gated`" in step2
    assert "<!-- factory-run:ended run=<run_id> issue=<iid> reason=decision-records -->" in step2


def test_step4_no_mr_path_is_kept():
    step4 = next(
        (ln for ln in _factory_run(_text()).splitlines() if ln.strip().startswith("4.")),
        "",
    )
    assert "set-lifecycle.sh --issue <issue ref> --to spec-gated" in step4


# ── (b) tracker-integration row 8: the reconciler owns edge 8 ───────────────


def test_row8_owner_no_longer_names_factory_mission():
    row = _row8()
    assert row[1] == "`executing` → `validation`"
    owner = row[3]
    assert "`factory-mission`" not in owner, (
        "factory-mission no longer owns edge 8's move on any runner: "
        "the run-end reconciler settles it (adlc-workspace#468)"
    )
    assert "settle-run.sh" in owner


def test_row8_owner_does_not_carry_the_stale_caveat():
    owner = _row8()[3]
    assert "no runner does yet" not in owner


def test_settle_run_header_matches_reality():
    header = SETTLE_SH.read_text(encoding="utf-8")
    assert "NOT CALLED BY ANY RUNNER YET" not in header
    assert "factory-mission step 3 still moves the label" not in header
