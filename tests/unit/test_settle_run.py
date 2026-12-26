"""The run-end check for lifecycle row 8 (adlc-workspace#254).

A run that leaves its code MR open and no `done` record must not stay on
`executing`; every other run must be left alone. Both twins run the same cases
against the fake tracker in tests/fixtures/fake-tracker.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SCRIPTS = ROOT / "skills/factory/factory-runbook/scripts"
FAKE = ROOT / "tests/fixtures/fake-tracker"
ISSUE = "tikalk/engineering/octopus-next#1507"
BRANCH = "factory/mission/octopus-next-1507"
URL = "https://gitlab.example.test/x/-/merge_requests/1302"
SINCE = "2026-11-09T10:00:00Z"
RUN = "run-7"

TWINS = [
    pytest.param(["bash", str(SCRIPTS / "bash/settle-run.sh")], id="bash",
                 marks=pytest.mark.requires_bash),
    pytest.param(["pwsh", "-NoProfile", "-File", str(SCRIPTS / "powershell/settle-run.ps1")], id="pwsh",
                 marks=pytest.mark.skipif(shutil.which("pwsh") is None, reason="needs pwsh (CI runs it)")),
]

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="needs node")


def mr(branch=BRANCH, state="opened", url=URL, source=1, target=1):
    return {"source_branch": branch, "state": state, "web_url": url,
            "source_project_id": source, "target_project_id": target}


def note(marker, at="2026-11-09T11:00:00Z", id=1):
    return {"id": id, "created_at": at, "body": f"<!-- {marker} -->\ntext"}


def record(outcome, **kw):
    status = "failed" if outcome in ("blocked", "failed") else "completed"
    return note(f"factory-mission:step=complete status={status} run={RUN} type=decision outcome={outcome}", **kw)


def run(cmd, tmp_path, labels=("executing",), mrs=None, thread=(), status="succeeded", checks="passed", env_extra=None, **knobs):
    (tmp_path / "labels.json").write_text(json.dumps(list(labels)))
    (tmp_path / "mrs.json").write_text(json.dumps([mr()] if mrs is None else mrs))
    if thread:
        (tmp_path / "notes.json").write_text(json.dumps(list(thread)))
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("FAKE_", "ADLC_")) and k not in ("WORKFLOW_INPUTS", "ISSUE_PROVIDER")}
    env.update({"PATH": f"{FAKE}{os.pathsep}{env['PATH']}", "FAKE_TRACKER_DIR": str(tmp_path),
                "GITLAB_HOST": "gitlab.example.test", "ADLC_RUN_ID": RUN}, **knobs)
    env.update(env_extra or {})
    flags = ["--checks", checks] if checks is not None else []
    r = subprocess.run([*cmd, "--issue", ISSUE, "--run-status", status, *flags, "--since", SINCE],
                       capture_output=True, text=True, env=env, cwd=tmp_path)
    notes_file = tmp_path / "notes.json"
    return r, json.loads((tmp_path / "labels.json").read_text()), (
        json.loads(notes_file.read_text()) if notes_file.exists() else [])


@pytest.mark.parametrize("cmd", TWINS)
def test_an_open_draft_code_mr_with_no_record_moves_and_says_so_once(cmd, tmp_path):
    r, labels, notes = run(cmd, tmp_path)
    assert r.returncode == 0, r.stdout + r.stderr
    assert labels == ["validation"] and len(notes) == 1
    body = notes[0]["body"]
    assert f"<!-- factory-mission:mr_urls run={RUN} urls={URL} -->" in body
    assert "run-end check" in body and "step=complete" not in body
    assert f"<!-- factory-settle-run run={RUN} -->" in body
    assert "no \"done\" record was found" in body  # no record at all: a recovery move
    assert "`executing`" in body and "``" not in body  # same text in both twins
    # A second call: the issue already moved, so nothing is posted.
    r, labels, notes = run(cmd, tmp_path, labels=labels, thread=notes)
    assert r.returncode == 0 and labels == ["validation"] and len(notes) == 1


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("case", [
    {"labels": ["parked"]},
    {"labels": ["spec-gated"]},
    {"labels": ["validation"]},
    {"labels": ["done"]},
    {"labels": []},
    {"mrs": []},
    {"mrs": [mr(branch="factory/intent/octopus-next-1507")]},
    {"mrs": [mr(branch="factory/mission/octopus-next-15")]},
    {"mrs": [mr(state="closed")]},
    {"mrs": [mr(state="merged")]},
    {"mrs": [mr(source=2)]},
    {"thread": [record("blocked")]},
    {"thread": [record("failed")]},
    {"thread": [record("no-op")]},
    {"thread": [note(f"factory-run:ended run={RUN} issue=1507 reason=decision-records")]},
], ids=lambda c: f"{next(iter(c))}")
def test_everything_else_is_left_alone(cmd, tmp_path, case):
    r, labels, notes = run(cmd, tmp_path, **case)
    assert r.returncode == 0, r.stdout + r.stderr
    assert "left as is" in r.stdout
    assert labels == case.get("labels", ["executing"])
    assert len(notes) == len(case.get("thread", []))


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("thread", [
    [record("failed", at="2026-11-01T00:00:00Z")],          # an earlier run's record
    [record("done")],                                       # done, but its label move failed
    [record("failed"), record("done", at="2026-11-09T12:00:00Z", id=2)],  # a retry that worked
], ids=["older-run", "done", "retried"])
def test_a_record_that_does_not_stop_the_move(cmd, tmp_path, thread):
    r, labels, _ = run(cmd, tmp_path, thread=thread)
    assert r.returncode == 0, r.stdout + r.stderr
    assert labels == ["validation"]


@pytest.mark.parametrize("cmd", TWINS)
def test_a_normal_completion_move_carries_no_warning(cmd, tmp_path):
    """N1: a healthy run (its record says done) must not ask a human to check for missing work."""
    r, labels, notes = run(cmd, tmp_path, thread=[record("done")])
    assert r.returncode == 0 and labels == ["validation"], r.stdout + r.stderr
    body = notes[0]["body"]
    assert "its checks did not fail" in body
    assert "Check that the work is complete" not in body and "no \"done\" record" not in body


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("bad", ["bad --> injected", "-x", "a b", "x\"y"])
def test_a_malformed_run_id_never_reaches_a_marker(cmd, tmp_path, bad):
    """N2: ADLC_RUN_ID goes into HTML comment markers, so it is validated like post-completion does."""
    for status, checks in (("succeeded", "passed"), ("failed", "passed")):
        r, labels, notes = run(cmd, tmp_path, status=status, checks=checks, env_extra={"ADLC_RUN_ID": bad})
        assert r.returncode == 2 and "invalid ADLC_RUN_ID" in r.stderr
        assert labels == ["executing"] and notes == []
        assert not (tmp_path / "calls.log").exists()  # checked before the first tracker call


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("labels, said", [(["validation"], "lifecycle: validation"), ([], "lifecycle: none"),
                                          (["parked"], "lifecycle: parked")])
def test_the_log_names_the_label_the_issue_is_on(cmd, tmp_path, labels, said):
    """N3: an issue already on validation said `lifecycle: none`."""
    r, after, _ = run(cmd, tmp_path, labels=labels)
    assert r.returncode == 0 and said in r.stdout and after == labels


@pytest.mark.parametrize("cmd", TWINS)
def test_a_runner_with_no_checks_step_says_none_and_still_moves(cmd, tmp_path):
    r, labels, _ = run(cmd, tmp_path, checks="none")
    assert r.returncode == 0 and labels == ["validation"], r.stdout + r.stderr


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("checks", [None, "maybe", ""])  # None = flag left out
def test_a_missing_checks_result_never_says_done(cmd, tmp_path, checks):
    """#248: "done" before the checks ran. A runner that forgot --checks gets
    an error and the issue stays where it is."""
    r, labels, notes = run(cmd, tmp_path, checks=checks)
    assert r.returncode == 2 and "--checks" in r.stderr
    assert labels == ["executing"] and notes == []


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("stray", [["intent", "executing"], ["executing", "done"], ["executing", "spec-gated"]])
def test_executing_beside_another_state_is_an_error_not_a_silent_skip(cmd, tmp_path, stray):
    r, labels, notes = run(cmd, tmp_path, labels=stray)
    assert r.returncode == 1 and "not 'executing' alone" in r.stderr
    assert labels == stray and notes == []


@pytest.mark.parametrize("cmd", TWINS)
def test_the_list_names_every_mr_of_the_mission_branch(cmd, tmp_path):
    other = "https://gitlab.example.test/y/-/merge_requests/9"
    r, labels, notes = run(cmd, tmp_path, mrs=[mr(state="merged", url=other), mr()])
    assert r.returncode == 0 and labels == ["validation"]
    assert f"urls={other},{URL} -->" in notes[0]["body"]


@pytest.mark.parametrize("cmd", TWINS)
def test_a_github_fork_pull_is_not_the_runs_own(cmd, tmp_path):
    fork = {"head": {"ref": BRANCH, "repo": {"full_name": "someone/octopus-next"}},
            "base": {"repo": {"full_name": "tikalk/octopus-next"}},
            "state": "open", "merged_at": None, "html_url": "https://github.com/tikalk/octopus-next/pull/9"}
    (tmp_path / "labels.json").write_text('["executing"]')
    (tmp_path / "mrs.json").write_text(json.dumps([fork]))
    env = {k: v for k, v in os.environ.items() if not k.startswith(("FAKE_", "ADLC_")) and k != "WORKFLOW_INPUTS"}
    env.update({"PATH": f"{FAKE}{os.pathsep}{env['PATH']}", "FAKE_TRACKER_DIR": str(tmp_path), "ISSUE_PROVIDER": "github"})
    r = subprocess.run([*cmd, "--issue", "tikalk/octopus-next#1507", "--run-status", "succeeded", "--checks", "passed",
                        "--since", SINCE], capture_output=True, text=True, env=env, cwd=tmp_path)
    assert r.returncode == 0 and "left as is" in r.stdout, r.stdout + r.stderr
    assert json.loads((tmp_path / "labels.json").read_text()) == ["executing"]


@pytest.mark.parametrize("cmd", TWINS)
def test_github_pulls_are_read_and_a_half_done_move_heals(cmd, tmp_path):
    url = "https://github.com/tikalk/engineering/pull/3"
    pull = {"head": {"ref": BRANCH, "repo": {"full_name": "tikalk/octopus-next"}},
            "base": {"repo": {"full_name": "tikalk/octopus-next"}},
            "state": "open", "merged_at": None, "html_url": url}
    (tmp_path / "labels.json").write_text('["executing"]')
    (tmp_path / "mrs.json").write_text(json.dumps([pull]))
    env = {k: v for k, v in os.environ.items() if not k.startswith(("FAKE_", "ADLC_")) and k != "WORKFLOW_INPUTS"}
    env.update({"PATH": f"{FAKE}{os.pathsep}{env['PATH']}", "FAKE_TRACKER_DIR": str(tmp_path),
                "ISSUE_PROVIDER": "github"})
    args = [*cmd, "--issue", "tikalk/octopus-next#1507", "--run-status", "succeeded", "--checks", "passed",
            "--since", "2026-11-09T12:00:00+02:00"]
    # GitHub adds and removes in two calls: here the remove does not happen.
    r = subprocess.run(args, capture_output=True, text=True, env={**env, "FAKE_IGNORE_REMOVE": "1"}, cwd=tmp_path)
    assert r.returncode == 1, r.stdout + r.stderr
    r = subprocess.run(args, capture_output=True, text=True, env=env, cwd=tmp_path)
    assert r.returncode == 0, r.stdout + r.stderr
    assert len(json.loads((tmp_path / "notes.json").read_text())) == 1
    assert json.loads((tmp_path / "labels.json").read_text()) == ["validation"]
    assert url in json.loads((tmp_path / "notes.json").read_text())[0]["body"]
    assert "since=2026-11-09T10:00:00.000Z" in (tmp_path / "calls.log").read_text()


@pytest.mark.parametrize("cmd", TWINS)
def test_an_unreadable_tracker_and_a_failed_move_are_errors(cmd, tmp_path):
    r, labels, _ = run(cmd, tmp_path, FAKE_READ_FAIL="1")
    assert r.returncode == 2 and labels == ["executing"]


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("knob, posted", [("FAKE_REFUSE", 0), ("FAKE_IGNORE_REMOVE", 1)])
def test_calling_again_heals_a_refused_note_or_move(cmd, tmp_path, knob, posted):
    r, labels, notes = run(cmd, tmp_path, **{knob: "1"})
    assert r.returncode == 1 and len(notes) == posted
    r, labels, notes = run(cmd, tmp_path, labels=labels, thread=notes)  # from what the first call left
    assert r.returncode == 0, r.stdout + r.stderr
    assert labels == ["validation"] and len(notes) == 1


@pytest.mark.parametrize("cmd", TWINS)
def test_this_runs_own_mr_list_is_not_replaced_by_a_shorter_one(cmd, tmp_path):
    """A record naming a GitHub PR too, whose label move failed: a newer list
    with only the GitLab MR would settle the issue `done` too early."""
    listed = record("done")
    listed["body"] += f"\n<!-- factory-mission:mr_urls run={RUN} urls={URL},https://github.com/o/r/pull/1 -->"
    r, labels, notes = run(cmd, tmp_path, thread=[listed])
    assert r.returncode == 0 and labels == ["validation"], r.stdout + r.stderr
    assert len(notes) == 2 and "factory-mission:mr_urls" not in notes[0]["body"]


@pytest.mark.parametrize("cmd", TWINS)
def test_a_stopping_record_on_a_later_page_is_read(cmd, tmp_path):
    busy = [note("factory:step", id=i) for i in range(100)]
    r, labels, _ = run(cmd, tmp_path, thread=busy + [record("failed", at="2026-11-09T12:00:00Z", id=200)],
                       FAKE_PAGE_SIZE="100")
    assert r.returncode == 0 and "left as is" in r.stdout, r.stdout + r.stderr
    assert labels == ["executing"]


# Edge 12: a failed run or failed checks must not leave the issue on `executing`.
FAILURES = [
    pytest.param({"status": "succeeded", "checks": "failed"}, "checks-failed", id="checks-failed"),
    pytest.param({"status": "failed", "checks": "passed"}, "step-failed", id="step-failed"),
    pytest.param({"status": "failed", "checks": "failed"}, "step-failed", id="both-says-step-failed"),
    pytest.param({"status": "failed", "checks": "none"}, "step-failed", id="step-failed-no-checks"),
]


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("args, reason", FAILURES)
def test_a_failed_run_or_failed_checks_take_edge_12_with_one_note(cmd, tmp_path, args, reason):
    r, labels, notes = run(cmd, tmp_path, **args)
    assert r.returncode == 0, r.stdout + r.stderr
    assert labels == ["spec-gated"] and len(notes) == 1
    assert f"<!-- factory-run:ended reason={reason} run={RUN} -->" in notes[0]["body"]
    assert "validation" not in notes[0]["body"].split("-->", 1)[1]
    # A second call: the issue already moved, so nothing is posted.
    r, labels, notes = run(cmd, tmp_path, labels=labels, thread=notes, **args)
    assert r.returncode == 0 and labels == ["spec-gated"] and len(notes) == 1


@pytest.mark.parametrize("cmd", TWINS)
def test_edge_12_does_not_need_an_open_mr(cmd, tmp_path):
    r, labels, notes = run(cmd, tmp_path, mrs=[], checks="failed")
    assert r.returncode == 0 and labels == ["spec-gated"] and len(notes) == 1, r.stdout + r.stderr
    assert "related_merge_requests" not in (tmp_path / "calls.log").read_text()  # never even asked


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("args", [p.values[0] for p in FAILURES], ids=lambda a: f"{a['status']}-{a['checks']}")
@pytest.mark.parametrize("labels", [["parked"], ["intent"], ["spec-gated"], ["validation"], ["done"], []])
def test_a_failure_leaves_an_issue_the_runtime_already_moved(cmd, tmp_path, args, labels):
    """`--from executing`: the runtime's own edge 11 / 12 (or a human) wins."""
    r, after, notes = run(cmd, tmp_path, labels=labels, **args)
    assert r.returncode == 0 and "left as is" in r.stdout, r.stdout + r.stderr
    assert after == labels and notes == []


@pytest.mark.parametrize("cmd", TWINS)
def test_a_failure_on_a_stray_label_pair_is_an_error(cmd, tmp_path):
    r, labels, notes = run(cmd, tmp_path, labels=["intent", "executing"], checks="failed")
    assert r.returncode == 1 and "not 'executing' alone" in r.stderr
    assert labels == ["intent", "executing"] and notes == []


@pytest.mark.parametrize("cmd", TWINS)
def test_a_failure_with_the_edge_8_label_beside_executing_is_an_error_before_any_note(cmd, tmp_path):
    r, labels, notes = run(cmd, tmp_path, labels=["executing", "validation"], checks="failed")
    assert r.returncode == 1 and "not 'executing' alone" in r.stderr
    assert labels == ["executing", "validation"] and notes == []


@pytest.mark.parametrize("cmd", TWINS)
def test_a_failure_on_an_issue_already_on_spec_gated_names_it(cmd, tmp_path):
    r, labels, notes = run(cmd, tmp_path, labels=["spec-gated"], checks="failed")
    assert r.returncode == 0 and "lifecycle: spec-gated" in r.stdout and labels == ["spec-gated"] and notes == []


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("body, counts", [
    (f"<!-- factory-run:ended reason=step-failed run={RUN}-->", True),          # no space before -->
    ("<!-- factory-run:ended reason=step-failed run=run-9 -->\nlog says run=" + RUN, False),  # prose, other run
    ("<!-- factory-run:ended reason=step-failed run=run-70 -->", False),        # prefix of another id
    (f"<!-- factory-run:ended run=run-9 -->\n<!-- factory-run:ended step=x run={RUN} -->", True),  # two markers
], ids=["no-space", "prose-of-another-run", "id-prefix", "two-markers"])
def test_only_an_ended_marker_naming_this_run_counts(cmd, tmp_path, body, counts):
    other = {"id": 1, "created_at": "2026-11-09T11:00:00Z", "body": body}
    r, labels, notes = run(cmd, tmp_path, status="failed", thread=[other])
    assert r.returncode == 0 and labels == ["spec-gated"], r.stdout + r.stderr
    assert len(notes) == (1 if counts else 2)


@pytest.mark.parametrize("cmd", TWINS)
def test_the_runtimes_own_ended_note_for_this_run_is_not_doubled(cmd, tmp_path):
    ended = note(f"factory-run:ended reason=step-failed run={RUN} step=execute")
    r, labels, notes = run(cmd, tmp_path, status="failed", thread=[ended])
    assert r.returncode == 0 and labels == ["spec-gated"] and len(notes) == 1, r.stdout + r.stderr


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("knob, posted", [("FAKE_REFUSE", 0), ("FAKE_IGNORE_REMOVE", 1)])
def test_calling_again_heals_a_refused_edge_12_note_or_move(cmd, tmp_path, knob, posted):
    r, labels, notes = run(cmd, tmp_path, checks="failed", **{knob: "1"})
    assert r.returncode == 1 and len(notes) == posted
    # The retry starts from what the first call really left: after a failed remove, both labels.
    assert labels == (["executing", "spec-gated"] if knob == "FAKE_IGNORE_REMOVE" else ["executing"])
    r, labels, notes = run(cmd, tmp_path, labels=labels, thread=notes, checks="failed")
    assert r.returncode == 0, r.stdout + r.stderr
    assert labels == ["spec-gated"] and len(notes) == 1


@pytest.mark.parametrize("cmd", TWINS)
def test_an_unreadable_tracker_is_an_error_on_a_failure_too(cmd, tmp_path):
    r, labels, _ = run(cmd, tmp_path, checks="failed", FAKE_READ_FAIL="1")
    assert r.returncode == 2 and labels == ["executing"]


def test_both_twins_run_the_same_decision():
    sh = (SCRIPTS / "bash/settle-run.sh").read_text(encoding="utf-8")
    ps = (SCRIPTS / "powershell/settle-run.ps1").read_text(encoding="utf-8")
    assert sh.split("DECIDE_JS='\n", 1)[1].split("\n'\n", 1)[0] == ps.split("$decideJs = @'\n", 1)[1].split("\n'@", 1)[0]
