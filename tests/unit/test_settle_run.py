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
    {"status": "failed"},
    {"checks": "failed"},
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
@pytest.mark.parametrize("stray", [["intent", "executing"], ["executing", "done"]])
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
    r, labels, notes = run(cmd, tmp_path, labels=["executing"], thread=notes)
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


def test_both_twins_run_the_same_decision():
    sh = (SCRIPTS / "bash/settle-run.sh").read_text(encoding="utf-8")
    ps = (SCRIPTS / "powershell/settle-run.ps1").read_text(encoding="utf-8")
    assert sh.split("DECIDE_JS='\n", 1)[1].split("\n'\n", 1)[0] == ps.split("$decideJs = @'\n", 1)[1].split("\n'@", 1)[0]
