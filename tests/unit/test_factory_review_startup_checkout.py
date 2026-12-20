"""factory-review reviews from the exact-head checkout pod startup created
(adlc-workspace#297): `adlc-cli workspace setup` puts the head in an isolated
worktree (own-repo MR) or in the code repo's folder (child MR). §2 step 2 describes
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
    # #128 finds code repos in workspace.yml; #345 layers the child REVIEW.md.
    assert "the code repo's folder" in s
    assert "the child's layered on top" in s
    # The factory-run path does not instruct the agent to run git commands;
    # the local-session fallback does.
    assert "git worktree add" not in s


def test_local_session_fallback_present():
    s = step2()
    assert "Local-session fallback" in s
    assert "no `ADLC_RUN_ID`" in s
    assert "git checkout --detach" in s
    assert ".adlc/worktrees/factory-review-<sha7>/" in s


def test_other_worktrees_are_off_limits_and_invariants_kept():
    s = step2()
    assert "Do not touch any other worktree" in s
    assert "Do not edit source code in this checkout" in s
    assert "head moves" not in s, "a checkout is a fixed commit; nothing to handle"
    assert "not the user's working tree, the base branch, or a rendered GitHub diff alone" in s


def test_project_outside_the_workspace_stops():
    assert "startup made no checkout: stop and report it" in step2()


def test_loop_and_rereview_text_matches_startup_checkouts():
    loop = (Path(__file__).parent.parent.parent / "skills/factory/factory-review/references/review-loop.md").read_text()
    assert "Never reuse a checkout left by another run or head" in loop
    assert "pod startup creates the checkout for the new head" in SKILL
