"""`workspace.sh --link` lets a child sit on another commit (adlc-workspace#351).

Evidence: the review of adlc-llm-gateway!16 (Workflow
adlc-review-adlc-workspace-r5nrb, 2026-12-21) failed in all 4 attempts. The
review pod clones adlc-workspace, `adlc-cli workspace sync-mr` checks out the
MR head in the child, and then `workspace.sh --json --link` refused with
"Parent repository has uncommitted changes outside child repos": without
--force the check counted the child's own gitlink, which sync-mr had just
moved. Every review of a workspace child's MR/PR failed the same way.

Contract pinned here: an unstaged gitlink change of a child is not a parent
change, so --link goes on (the commit after --link adds only .gitmodules and
never picks it up). A real change to a parent file, or a staged change of any
path without --force, still stops --link.
"""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
WORKSPACE_SH = ROOT / "skills/team/workspace/scripts/bash/workspace.sh"

pytestmark = pytest.mark.skipif(
    shutil.which("bash") is None or shutil.which("git") is None or shutil.which("jq") is None,
    reason="needs bash, git and jq",
)

ERROR = "Parent repository has uncommitted changes outside child repos"


def git(cwd, *args):
    return subprocess.run(
        ["git", "-c", "user.name=t", "-c", "user.email=t@example.test",
         "-c", "protocol.file.allow=always", *args],
        cwd=cwd, capture_output=True, text=True, check=True,
    ).stdout.strip()


def link(cwd, *extra):
    return subprocess.run(
        ["bash", str(WORKSPACE_SH), "--json", "--link", *extra],
        cwd=cwd, capture_output=True, text=True,
    )


@pytest.fixture
def workspace(tmp_path):
    """A parent with one child submodule, the child moved to a newer commit
    (what `adlc-cli workspace sync-mr` leaves behind)."""
    child_src = tmp_path / "child-src"
    child_src.mkdir()
    git(child_src, "init", "-q", "-b", "main")
    (child_src / "README.md").write_text("one\n")
    git(child_src, "add", "README.md")
    git(child_src, "commit", "-q", "-m", "one")

    parent = tmp_path / "parent"
    parent.mkdir()
    git(parent, "init", "-q", "-b", "main")
    (parent / "README.md").write_text("parent\n")
    git(parent, "add", "README.md")
    git(parent, "commit", "-q", "-m", "parent")
    git(parent, "submodule", "add", "-q", str(child_src), "child")
    git(parent, "commit", "-q", "-m", "add child")

    # The MR head: a commit the parent does not point at.
    child = parent / "child"
    (child / "README.md").write_text("two\n")
    git(child, "commit", "-q", "-am", "two")
    assert git(parent, "diff", "--name-only") == "child"
    return parent


def test_a_moved_child_gitlink_does_not_stop_link(workspace):
    r = link(workspace)
    assert ERROR not in r.stdout + r.stderr
    out = json.loads(r.stdout)
    assert "error" not in out


def test_a_changed_parent_file_still_stops_link(workspace):
    (workspace / "README.md").write_text("edited\n")
    r = link(workspace)
    assert ERROR in r.stdout
    assert r.returncode != 0


def test_a_staged_child_gitlink_still_stops_link_without_force(workspace):
    git(workspace, "add", "child")
    r = link(workspace)
    assert ERROR in r.stdout
    assert r.returncode != 0
