"""factory-review reviews from the exact-head checkout pod startup created
(adlc-workspace#297): `adlc-cli workspace setup` puts the head in an isolated
worktree (own-repo MR) or in the submodule folder (child MR). §2 step 2 describes
that state and bars touching other worktrees; it no longer creates the checkout.
"""
import re
from pathlib import Path

SKILL = (Path(__file__).parent.parent.parent / "skills/factory/factory-review/SKILL.md").read_text()


def step2() -> str:
    m = re.search(r"\n2\. \*\*Exact-head checkout\*\*.*?\n\s*3\. Fetch the PR diff", SKILL, re.S)
    assert m, "§2 step 2 not found"
    return m.group(0)


def test_step_describes_what_startup_created_and_does_not_create_it():
    s = step2()
    assert "pod startup (`adlc-cli workspace setup`) has already created it" in s
    assert ".adlc/worktrees/factory-review-<sha7>/" in s
    assert "the submodule's folder" in s
    assert "a child repo carries no `REVIEW.md`" in s
    assert "git checkout --detach" not in s
    assert "git worktree add" not in s


def test_other_worktrees_are_off_limits_and_invariants_kept():
    s = step2()
    assert "Do not touch any other worktree" in s
    assert "Do not edit source code in this checkout" in s
    assert "head moves" not in s, "a checkout is a fixed commit; nothing to handle"
    assert "not the user's working tree, the base branch, or a rendered GitHub diff alone" in s


def test_local_session_derives_ref_and_head_then_runs_sync_mr():
    s = step2()
    assert "In a local session no startup ran" in s
    assert "from `--pr` or the MR/PR URL" in s
    assert "git ls-remote <repo-url> refs/merge-requests/<iid>/head" in s
    assert "refs/pull/<n>/head" in s
    assert "adlc-cli workspace sync-mr <ref> <head-sha>" in s
    assert "If the PR does not exist, stop and report it" in s
