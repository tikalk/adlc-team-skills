"""
test_factory_orchestrator_notice.py — the factory-orchestrator session_start notice.

Pins the #303 record (ADR-factory-orchestrator-is-a-pure-router-it-delegates-every-sta-amendment-1):
the notice prints only on session start, only in a factory-wired repo
(.adlc/issues-provider.yml in the repo or its workspace root, the nearest
ancestor with .gitmodules), never in unattended runs (ADLC_RUN_ID), and
follows ADLC_ORCHESTRATOR_MODE (auto default / suggest / off).
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SKILL = ROOT / "skills/factory/factory-orchestrator"
SH = SKILL / "scripts/bash/notice.sh"
PS = SKILL / "scripts/powershell/notice.ps1"

AUTO_MARK = "invoke the `factory-orchestrator` skill yourself"
SCOPED_MARK = "tracked or mid-lifecycle factory work"
UNTRACKED_MARK = "do not auto-invoke `factory-orchestrator`; work directly"
OLD_BROAD_MARK = "build, change or fix something; a CI failure"
SUGGEST_MARK = "suggest it once"
HEADER = "## Software factory available"

needs_bash = pytest.mark.skipif(shutil.which("bash") is None, reason="needs bash")
needs_pwsh = pytest.mark.skipif(shutil.which("pwsh") is None, reason="needs pwsh")


def _wire(path):
    (path / ".adlc").mkdir(parents=True, exist_ok=True)
    (path / ".adlc/issues-provider.yml").write_text("provider: gitlab\n")


@pytest.fixture
def wired_repo(tmp_path):
    repo = tmp_path / "repo"
    repo.mkdir()
    _wire(repo)
    return repo


@pytest.fixture
def plain_repo(tmp_path):
    repo = tmp_path / "plain"
    repo.mkdir()
    return repo


@pytest.fixture
def workspace_child(tmp_path):
    """A child repo with no wiring of its own, inside a wired workspace."""
    ws = tmp_path / "ws"
    child = ws / "child"
    child.mkdir(parents=True)
    (ws / ".gitmodules").write_text("[submodule \"child\"]\n\tpath = child\n")
    _wire(ws)
    return child


@pytest.fixture
def unwired_workspace_child(tmp_path):
    """Nearest .gitmodules ancestor has no wiring; a wired dir further up must not count."""
    outer = tmp_path / "outer"
    _wire(outer)
    ws = outer / "ws"
    child = ws / "child"
    child.mkdir(parents=True)
    (ws / ".gitmodules").write_text("")
    return child


def _env(**extra):
    env = {k: v for k, v in os.environ.items()
           if k not in ("ADLC_EVENT", "ADLC_ORCHESTRATOR_MODE", "ADLC_RUN_ID")}
    env.update(extra)
    return env


def run_sh(cwd, **env):
    return subprocess.run(["bash", str(SH)], cwd=cwd, env=_env(**env),
                          capture_output=True, text=True)


def run_ps(cwd, **env):
    return subprocess.run(["pwsh", "-NoProfile", "-File", str(PS)], cwd=cwd,
                          env=_env(**env), capture_output=True, text=True)


RUNNERS = [pytest.param(run_sh, marks=needs_bash, id="bash"),
           pytest.param(run_ps, marks=needs_pwsh, id="pwsh")]


@pytest.mark.parametrize("run", RUNNERS)
@pytest.mark.parametrize("env", [{}, {"ADLC_ORCHESTRATOR_MODE": "auto"},
                                 {"ADLC_EVENT": "session_start"}],
                         ids=["unset", "auto", "session_start"])
def test_auto_is_default(run, env, wired_repo):
    r = run(wired_repo, **env)
    assert r.returncode == 0, r.stderr
    assert HEADER in r.stdout
    assert AUTO_MARK in r.stdout
    assert SCOPED_MARK in r.stdout
    assert UNTRACKED_MARK in r.stdout
    assert OLD_BROAD_MARK not in r.stdout
    assert SUGGEST_MARK not in r.stdout


@pytest.mark.parametrize("run", RUNNERS)
def test_suggest_mode(run, wired_repo):
    r = run(wired_repo, ADLC_ORCHESTRATOR_MODE="suggest")
    assert r.returncode == 0, r.stderr
    assert HEADER in r.stdout
    assert SUGGEST_MARK in r.stdout
    assert AUTO_MARK not in r.stdout
    assert SCOPED_MARK not in r.stdout
    assert UNTRACKED_MARK not in r.stdout


@pytest.mark.parametrize("run", RUNNERS)
def test_off_mode_silent(run, wired_repo):
    r = run(wired_repo, ADLC_ORCHESTRATOR_MODE="off")
    assert r.returncode == 0, r.stderr
    assert r.stdout == ""


@pytest.mark.parametrize("run", RUNNERS)
@pytest.mark.parametrize("event", ["session_end", "session_compact", "file_edited"])
def test_other_events_silent(run, event, wired_repo):
    r = run(wired_repo, ADLC_EVENT=event)
    assert r.returncode == 0, r.stderr
    assert r.stdout == ""


@pytest.mark.parametrize("run", RUNNERS)
def test_unwired_repo_silent(run, plain_repo):
    r = run(plain_repo)
    assert r.returncode == 0, r.stderr
    assert r.stdout == ""


@pytest.mark.parametrize("run", RUNNERS)
def test_workspace_root_wiring_counts(run, workspace_child):
    r = run(workspace_child)
    assert r.returncode == 0, r.stderr
    assert AUTO_MARK in r.stdout


@pytest.mark.parametrize("run", RUNNERS)
def test_only_nearest_workspace_root_counts(run, unwired_workspace_child):
    r = run(unwired_workspace_child)
    assert r.returncode == 0, r.stderr
    assert r.stdout == ""


@pytest.mark.parametrize("run", RUNNERS)
def test_unattended_run_silent(run, wired_repo):
    r = run(wired_repo, ADLC_RUN_ID="run-123")
    assert r.returncode == 0, r.stderr
    assert r.stdout == ""


def test_twins_share_text():
    """The PowerShell twin carries the same notice lines as the bash script."""
    sh, ps = SH.read_text(), PS.read_text()
    for mark in (HEADER, AUTO_MARK, SCOPED_MARK, UNTRACKED_MARK, SUGGEST_MARK, ".adlc/issues-provider.yml", "ADLC_RUN_ID"):
        assert mark in sh, mark
        assert mark in ps, mark
    assert OLD_BROAD_MARK not in sh
    assert OLD_BROAD_MARK not in ps


def test_skill_declares_notice_scripts():
    head = (SKILL / "SKILL.md").read_text().split("---", 2)[1]
    assert "sh: scripts/bash/notice.sh" in head
    assert "ps: scripts/powershell/notice.ps1" in head
