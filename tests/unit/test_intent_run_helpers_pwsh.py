"""PowerShell twins of the intent run helpers (CDR-022: bash + powershell
twin pairs, never python; the twin contract for adlc-team-skills #81).

Mirrors test_intent_run_helpers.py against scripts/powershell/*.ps1 so both
twins are pinned to the same contract (run-branch / commit-step / open-mr,
ADR-431-amendment, ADR-444; adlc-workspace#26). Shared helpers (repo fixture
logic, fake tracker CLI, STEP_ARGS) are imported from the bash module; only
the interpreter differs. Skipped when pwsh is not installed (CI runs it).
"""

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

from test_intent_run_helpers import (
    GH_FULL,
    GLAB,
    INTENT,
    INTENT_DRAFTS,
    MISSION,
    advance_origin_main,
    posted_body,
    RUN_ENV,
    STEP_ARGS,
    fake_cli,
    git,
    write,
)

ROOT = Path(__file__).parent.parent.parent
SCRIPTS = ROOT / "skills/factory/factory-runbook/scripts"
BASH = SCRIPTS / "bash"
PS = SCRIPTS / "powershell"

pytestmark = pytest.mark.skipif(
    shutil.which("pwsh") is None or shutil.which("git") is None or shutil.which("node") is None,
    reason="needs pwsh, git and node (bash twins are covered by test_intent_run_helpers)",
)


@pytest.fixture
def repo(tmp_path):
    """Same offline workspace clone as the bash module (origin rewritten to a
    local bare repo via insteadOf, so fetch/push never leave the machine)."""
    bare = tmp_path / "bare.git"
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(bare)], check=True)
    work = tmp_path / "work"
    work.mkdir()
    git(work, "init", "-q", "-b", "main")
    git(work, "config", "user.email", "bot@t.local")
    git(work, "config", "user.name", "bot")
    git(work, "config", "commit.gpgsign", "false")
    (work / "README.md").write_text("x\n")
    git(work, "add", "-A")
    git(work, "commit", "-q", "-m", "base")
    git(work, "remote", "add", "origin", "https://gl.test/g/adlc-workspace.git")
    git(work, "config", f"url.{bare}.insteadOf", "https://gl.test/g/adlc-workspace.git")
    git(work, "push", "-q", "origin", "main")
    return {"work": work, "bare": bare, "tmp": tmp_path}


def run(script, cwd, *args, env=None):
    # ADLC_* and the lane's WORKFLOW_INPUTS are the run context (run-context.sh):
    # a test run inside a runner pod must not inherit the pod's own context.
    full_env = {k: v for k, v in os.environ.items()
                if not k.startswith("ADLC_") and k != "WORKFLOW_INPUTS"}
    full_env.update(env or {})
    return subprocess.run(["pwsh", "-NoProfile", "-File", str(script), *args],
                          cwd=cwd, capture_output=True, text=True, env=full_env)


# ── twin inventory (CDR-022, scoped to factory-runbook) ────────────────────────

def test_every_bash_helper_has_a_powershell_twin_and_vice_versa():
    bash = {p.name[:-3] for p in BASH.glob("*.sh")}
    ps = {p.name[:-4] for p in PS.glob("*.ps1")}
    assert bash == ps, f"twin mismatch: bash-only={bash - ps} powershell-only={ps - bash}"


# ── run-branch ─────────────────────────────────────────────────────────────

def test_run_branch_noop_without_run_context(repo):
    r = run(PS / "run-branch.ps1", repo["work"])
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""
    assert git(repo["work"], "branch", "--show-current") == "main"


def test_run_branch_creates_issue_branch_in_project_root(repo):
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/intent/adlc-workspace-12"
    assert git(repo["work"], "branch", "--show-current") == "factory/intent/adlc-workspace-12"


def test_run_branch_without_issue_uses_run_id(repo):
    r = run(PS / "run-branch.ps1", repo["work"], env={"ADLC_RUN_ID": "r26"})
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/intent/run-r26"


def test_run_branch_reuses_local_branch(repo):
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    (repo["work"] / "x.txt").write_text("1\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "on branch")
    git(repo["work"], "switch", "-q", "main")
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "on branch"


def test_run_branch_continues_from_origin(repo, tmp_path):
    other = tmp_path / "other"
    subprocess.run(["git", "clone", "-q", str(repo["bare"]), str(other)], check=True)
    git(other, "config", "user.email", "o@t.local")
    git(other, "config", "user.name", "o")
    git(other, "switch", "-q", "-c", "factory/intent/adlc-workspace-12")
    (other / "y.txt").write_text("2\n")
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", "from another pod")
    git(other, "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "from another pod"


def _push_from_other_pod(repo, tmp_path, msg):
    other = tmp_path / "other"
    if not other.exists():
        subprocess.run(["git", "clone", "-q", str(repo["bare"]), str(other)], check=True)
        git(other, "config", "user.email", "o@t.local")
        git(other, "config", "user.name", "o")
        git(other, "switch", "-q", "factory/intent/adlc-workspace-12")
    (other / f"{msg}.txt").write_text("x\n")
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", msg)
    git(other, "push", "-q", "origin", "factory/intent/adlc-workspace-12")


def test_run_branch_fast_forwards_a_stale_local_branch_from_origin(repo, tmp_path):
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    git(repo["work"], "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    git(repo["work"], "switch", "-q", "main")
    _push_from_other_pod(repo, tmp_path, "newer on origin")
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "newer on origin"


def test_run_branch_halts_when_local_and_origin_diverged(repo, tmp_path):
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    git(repo["work"], "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    _push_from_other_pod(repo, tmp_path, "remote side")
    (repo["work"] / "local.txt").write_text("l\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "local side")
    git(repo["work"], "switch", "-q", "main")
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode != 0
    assert "diverged" in r.stderr
    assert git(repo["work"], "branch", "--show-current") == "main"


@pytest.mark.parametrize("ref", ["g/../evil#1", "g//x#1", "/g/x#1", "g/.x#1", "g/-x#1", "x#1", "g/x#1a"])
def test_run_branch_rejects_unsafe_issue_ref(repo, ref):
    r = run(PS / "run-branch.ps1", repo["work"], env={"ADLC_RUN_ID": "r26", "ADLC_ISSUE_REF": ref})
    assert r.returncode != 0, ref
    assert git(repo["work"], "branch", "--show-current") == "main"


# ── commit-step ────────────────────────────────────────────────────────────

def test_commit_step_commits_with_trailers(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-127.md", "a\n")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-127.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.startswith("sha: ") and r.stdout.strip() != "sha: none"
    body = git(w, "log", "-1", "--format=%B")
    assert "Run-Id: r26" in body
    assert "Step: specify" in body
    assert "Output-Type: draft" in body
    assert "Records: PDR-127,PDR-128" in body


def test_commit_step_only_commits_its_paths(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    write(w, "README.md", "changed\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "log", "-1", "--format=%B").startswith("docs(adlc): factory-intent specify")
    # README.md changed but was not in the step's paths: still uncommitted
    # (git() strips output, so the leading unstaged-space marker is gone —
    # "M README.md" here means worktree-modified, index-clean).
    assert git(w, "status", "--short") == "M README.md"
    assert git(w, "diff", "--cached", "--name-only") == ""
    assert head != git(w, "rev-parse", "HEAD")


def test_commit_step_sha_none_when_unchanged(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(PS / "commit-step.ps1", w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "sha: none"


def test_commit_step_noop_without_run_context_or_opt_in(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md")
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "sha: none"
    assert git(w, "rev-parse", "HEAD") == head


def test_commit_step_interactive_opt_in_flag(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    args = list(STEP_ARGS)
    args.insert(0, "--commit")
    r = run(PS / "commit-step.ps1", w, *args, ".adlc/drafts/pdr/PDR-1.md")
    assert r.returncode == 0, r.stderr
    assert r.stdout.startswith("sha: ") and r.stdout.strip() != "sha: none"
    assert "Run-Id: interactive" in git(w, "log", "-1", "--format=%B")


@pytest.mark.parametrize("path", [
    ".adlc/workflows/runs/r26/state.json",
    "src/app.js",
    "../outside.md",
    "docs/adlc/memory/../../src/app.js",
])
def test_commit_step_refuses_paths_outside_the_allowlist(repo, path):
    w = repo["work"]
    write(w, ".adlc/workflows/runs/r26/state.json", "{}\n")
    write(w, "src/app.js", "x\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, path, env=RUN_ENV)
    assert r.returncode != 0
    assert "allowlist" in r.stderr or "outside" in r.stderr
    assert git(w, "rev-parse", "HEAD") == head
    assert git(w, "diff", "--cached", "--name-only") == ""


@pytest.mark.parametrize("path", [
    ".adlc/Drafts/PDR/PDR-1.md",
    "Docs/ADLC/Product/PRD.md",
])
def test_commit_step_allowlist_is_case_sensitive(repo, path):
    """The bash twin's `case` is case-sensitive; a mixed-case path must not
    slip through the pwsh allowlist where its Linux twin would refuse it."""
    w = repo["work"]
    write(w, path, "x\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, path, env=RUN_ENV)
    assert r.returncode != 0
    assert "allowlist" in r.stderr
    assert git(w, "rev-parse", "HEAD") == head
    assert git(w, "diff", "--cached", "--name-only") == ""


def test_commit_step_rejects_a_multiline_summary_and_bad_output_type(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    bad = list(STEP_ARGS)
    bad[bad.index("draft")] = "anything"
    assert run(PS / "commit-step.ps1", w, *bad, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV).returncode != 0
    ml = list(STEP_ARGS)
    ml[ml.index("two PDR drafts")] = "line one\nSigned-off-by: someone"
    r = run(PS / "commit-step.ps1", w, *ml, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "log", "-1", "--format=%s") == "docs(adlc): factory-intent specify — line one Signed-off-by: someone"
    assert "Signed-off-by" not in git(w, "log", "-1", "--format=%(trailers:only)")


# ── open-mr ────────────────────────────────────────────────────────────────

def open_mr_env(repo, extra=None, glab=GLAB):
    bin_dir = fake_cli(repo["tmp"], "glab", glab)
    log = repo["tmp"] / "glab.log"
    out = repo["tmp"] / "steps" / "intent.output.json"
    env = dict(RUN_ENV, PATH=f"{bin_dir}:{os.environ['PATH']}", FAKE_LOG=str(log),
               ADLC_STEP_OUTPUT=str(out), GITLAB_HOST="gl.test")
    env.update(extra or {})
    return env, log, out


def on_run_branch(repo):
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(PS / "commit-step.ps1", repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)


def test_open_mr_noop_without_run_context(repo):
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], env={"PATH": env["PATH"]})
    assert r.returncode == 0, r.stderr
    assert not out.exists()


def test_open_mr_creates_a_draft_mr_with_issue_ownership(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/77"
    import json as _json
    assert _json.loads(out.read_text())["mr_url"] == "https://gl.test/g/adlc-workspace/-/merge_requests/77"
    body = posted_body(log)
    assert body["milestone_id"] == 407
    assert body["assignee_ids"] == [5]
    assert body["squash"] is False


def test_open_mr_reuses_an_open_mr_and_keeps_other_output_fields(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, extra={"FAKE_EXISTING": '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/9","source_project_id":1,"target_project_id":1}]'})
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text('{"conclusion": "two PDR drafts"}')
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/9"
    assert "-X POST" not in log.read_text()  # reused, not created
    import json as _json
    data = _json.loads(out.read_text())
    assert data["mr_url"] == "https://gl.test/g/adlc-workspace/-/merge_requests/9"
    assert data["conclusion"] == "two PDR drafts"


# A GitLab project's MR list also returns MRs opened from forks into it. A fork
# can name its branch after the predictable run branch, so only an MR whose
# source branch lives in this project is reused.
FORK_MR = '{"web_url":"https://gl.test/fork/adlc-workspace/-/merge_requests/66","source_project_id":2,"target_project_id":1}'
OWN_MR = '{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}'


def test_open_mr_never_reuses_an_mr_opened_from_a_fork(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": f"[{FORK_MR}]"})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/77"  # created, not the fork's
    assert any("-X POST" in l and "merge_requests" in l for l in log.read_text().splitlines())
    assert "merge_requests/66" not in out.read_text()


@pytest.mark.parametrize("listed", [f"[{FORK_MR},{OWN_MR}]", f"[{OWN_MR},{FORK_MR}]"])
def test_open_mr_reuses_the_projects_own_mr_whatever_the_list_order(repo, listed):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": listed})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/70"
    assert "-X POST" not in log.read_text()


@pytest.mark.parametrize("entry", [
    '{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70"}',
    '{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","target_project_id":1}',
])
def test_open_mr_does_not_reuse_an_mr_without_a_proven_source_project(repo, entry):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": f"[{entry}]"})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip().endswith("/merge_requests/77")


def test_open_mr_assignee_falls_back_to_the_runner(repo):
    on_run_branch(repo)
    glab = GLAB.replace('{"milestone":{"id":407},"assignees":[{"id":5}]}', '{"milestone":null,"assignees":[]}')
    env, log, out = open_mr_env(repo, glab=glab)
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert posted_body(log)["assignee_ids"] == [99]


def test_open_mr_blocks_when_the_tracker_token_lacks_the_api_scope(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, extra={"FAKE_SCOPES": '{"scopes":["read_api"]}'})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode != 0
    assert "scope" in r.stderr
    assert "merge_requests" not in log.read_text().split("personal_access_tokens/self")[0]


def test_open_mr_with_kind_code_creates_code_mr_for_mission_branch(repo):
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    (repo["work"] / "code.txt").write_text("code\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "code")
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/77"
    assert git(repo["bare"], "branch", "--list", "factory/mission/adlc-workspace-12") != ""
    post = next(l for l in log.read_text().splitlines() if "-X POST" in l)
    assert "--input" in post and "Content-Type: application/json" in post
    body = posted_body(log)
    assert body["source_branch"] == "factory/mission/adlc-workspace-12"
    assert body["title"] == "Draft: factory: adlc-workspace#12 (run r26)"
    assert "Factory mission run" in body["description"]
    assert body["squash"] is False


def test_open_mr_code_mr_closes_the_issue_only_in_the_issue_project(repo):
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    (repo["work"] / "code.txt").write_text("code\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "code")
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert posted_body(log)["description"].endswith("\n\nCloses #12")
    log.unlink()
    env, log, out = open_mr_env(repo, {"ADLC_ISSUE_REF": "g/other-workspace#12"})
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert "Closes #" not in posted_body(log)["description"]


def test_open_mr_intent_mr_carries_no_close_keyword(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert "Closes #" not in posted_body(log)["description"]


def test_open_mr_with_kind_code_refuses_intent_branch(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode != 0
    assert "code run branch" in r.stderr or "factory/mission/" in r.stderr


def test_open_mr_refuses_unknown_kind(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "bogus", env=env)
    assert r.returncode != 0
    assert "--kind" in r.stderr



# ── open-mr delegates to resolve-mr-ownership (factory-mission-issue-20, RED) ──

PS_RESOLVER = BASH / "resolve-mr-ownership.sh"


def ps_resolve_ownership(payload):
    import json as _json

    proc = subprocess.run(
        ["bash", str(PS_RESOLVER)],
        input=_json.dumps(payload),
        capture_output=True,
        text=True,
    )
    assert proc.returncode == 0, proc.stderr
    return _json.loads(proc.stdout)


def test_open_mr_delegates_to_the_resolver_script(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    src = (PS / "open-mr.ps1").read_text()
    assert "resolve-mr-ownership" in src
    ownership = ps_resolve_ownership(
        {
            "provider": "gitlab",
            "issue": {"milestone_id": 407, "assignees": [5]},
            "mr": {},
            "initiator": "",
            "runner": 99,
            "denied_scope": None,
        }
    )
    assert ownership["action"] == "set"
    assert ownership["assignee"] == 5
    body = posted_body(log)
    assert body["milestone_id"] == ownership["milestone"]
    assert body["assignee_ids"] == [ownership["assignee"]]


def test_open_mr_sends_only_resolver_fields(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    body = posted_body(log)
    assert set(body) == {
        "source_branch",
        "target_branch",
        "title",
        "description",
        "squash",
        "milestone_id",
        "assignee_ids",
    }
    preserved = ps_resolve_ownership(
        {
            "provider": "gitlab",
            "issue": {"milestone_id": 407, "assignees": [5]},
            "mr": {"milestone_id": 1},
            "initiator": "",
            "runner": 99,
            "denied_scope": None,
        }
    )
    assert preserved["milestone"] is None
    src = (PS / "open-mr.ps1").read_text()
    out_vals = [m for m in ("407", "[5]", '"assignees"') if m in src]
    assert not out_vals, f"inline ownership values leak in source: {out_vals}"


def test_open_mr_github_path_uses_the_resolver(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_run_branch(repo)
    src = (PS / "open-mr.ps1").read_text()
    assert "resolve-mr-ownership" in src and "github" in src
    ownership = ps_resolve_ownership(
        {
            "provider": "github",
            "issue": {"milestone": {"number": 3}, "assignees": [{"login": "octo"}]},
            "mr": {},
            "initiator": "",
            "runner": "runner-bot",
            "denied_scope": None,
        }
    )
    assert ownership["action"] == "set"
    assert ownership["milestone"] == 3
    assert ownership["milestone_field"] == "milestone"


def test_open_mr_block_names_the_scope_before_push(repo):
    on_run_branch(repo)
    blocked = ps_resolve_ownership(
        {
            "provider": "gitlab",
            "issue": {"milestone_id": None, "assignees": []},
            "mr": {},
            "initiator": "",
            "runner": 99,
            "denied_scope": "api",
        }
    )
    assert blocked["action"] == "block"
    assert "api" in blocked["reason"]
    src = (PS / "open-mr.ps1").read_text()
    assert "denied_scope" in src or '"block"' in src


# ── capture-time branch and MR reuse (adlc-workspace#111) ──────────────────

def ps_capture_branch_on_origin(repo):
    w = repo["work"]
    run(PS / "run-branch.ps1", w, env=RUN_ENV)
    write(w, "docs/adlc/intent/adlc-workspace-12.md", "captured\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "capture")
    git(w, "push", "-q", "origin", INTENT)
    git(w, "switch", "-q", "main")


EXISTING_70 = '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}]'


def test_open_mr_reuse_pushes_the_run_commits_fast_forward(repo):
    ps_capture_branch_on_origin(repo)
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(PS / "commit-step.ps1", repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    head = git(repo["work"], "rev-parse", "HEAD")
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": EXISTING_70})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/70"
    assert git(repo["bare"], "rev-parse", INTENT) == head
    calls = log.read_text()
    assert "-X POST" not in calls and "-X PUT" not in calls and "-X PATCH" not in calls
    assert "issues/12" not in calls


def test_open_mr_reuse_dies_on_a_non_fast_forward_push_and_never_forces(repo, tmp_path):
    ps_capture_branch_on_origin(repo)
    run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    _push_from_other_pod(repo, tmp_path, "moved on the remote")
    remote_head = git(repo["bare"], "rev-parse", INTENT)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(PS / "commit-step.ps1", repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": EXISTING_70})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode != 0
    assert "moved on the remote" in r.stderr and "re-run run-branch" in r.stderr
    assert git(repo["bare"], "rev-parse", INTENT) == remote_head
    assert not out.exists()


def test_run_branch_catches_up_a_stale_intent_branch_with_one_merge_commit(repo, tmp_path):
    ps_capture_branch_on_origin(repo)
    before = git(repo["bare"], "rev-parse", INTENT)
    main_head = advance_origin_main(repo, tmp_path)
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    w = repo["work"]
    assert git(w, "rev-list", "--count", f"{before}..HEAD") == "2"
    assert git(w, "rev-list", "--count", "--merges", f"{before}..HEAD") == "1"
    assert git(w, "rev-parse", "HEAD^1") == before and git(w, "rev-parse", "HEAD^2") == main_head
    assert git(repo["bare"], "rev-parse", INTENT) == before


def test_run_branch_leaves_an_up_to_date_intent_branch_unchanged(repo):
    ps_capture_branch_on_origin(repo)
    before = git(repo["bare"], "rev-parse", INTENT)
    r = run(PS / "run-branch.ps1", repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "rev-parse", "HEAD") == before


def test_run_branch_dies_naming_the_branch_on_a_catch_up_conflict(repo, tmp_path):
    w = repo["work"]
    run(PS / "run-branch.ps1", w, env=RUN_ENV)
    write(w, "README.md", "intent side\n")
    git(w, "commit", "-q", "-am", "intent edits README")
    git(w, "push", "-q", "origin", INTENT)
    before = git(w, "rev-parse", "HEAD")
    git(w, "switch", "-q", "main")
    advance_origin_main(repo, tmp_path, rel="README.md", text="main side\n", msg="main edits README")
    r = run(PS / "run-branch.ps1", w, env=RUN_ENV)
    assert r.returncode != 0
    assert INTENT in r.stderr and "conflict" in r.stderr
    assert git(w, "rev-parse", "HEAD") == before
    assert not (w / ".git" / "MERGE_HEAD").exists()


def test_run_branch_never_merges_main_into_a_code_branch(repo, tmp_path):
    w = repo["work"]
    run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    write(w, "src.txt", "c\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "code")
    git(w, "push", "-q", "origin", "factory/mission/adlc-workspace-12")
    before = git(w, "rev-parse", "HEAD")
    git(w, "switch", "-q", "main")
    advance_origin_main(repo, tmp_path)
    r = run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "rev-parse", "HEAD") == before


# ── a new code branch starts from origin's default branch (SF-SKILL-08) ────

def ps_on_intent_branch_with_drafts(repo):
    w = repo["work"]
    run(PS / "run-branch.ps1", w, env=RUN_ENV)
    for rel in INTENT_DRAFTS:
        write(w, rel, "draft\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "intent drafts")
    assert git(w, "branch", "--show-current") == INTENT


def test_a_new_code_branch_does_not_inherit_the_intent_drafts(repo):
    ps_on_intent_branch_with_drafts(repo)
    w = repo["work"]
    r = run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == MISSION
    assert git(w, "rev-parse", "HEAD") == git(repo["bare"], "rev-parse", "main")
    for rel in INTENT_DRAFTS:
        assert not (w / rel).exists(), rel


def test_a_new_code_branch_starts_from_the_latest_origin_default(repo, tmp_path):
    ps_on_intent_branch_with_drafts(repo)
    main_head = advance_origin_main(repo, tmp_path)
    r = run(PS / "run-branch.ps1", repo["work"], "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "rev-parse", "HEAD") == main_head


def test_a_new_code_branch_keeps_the_missions_uncommitted_files(repo):
    ps_on_intent_branch_with_drafts(repo)
    w = repo["work"]
    write(w, ".adlc/drafts/adr/ADR-7-cache.md", "proposed\n")
    r = run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert (w / ".adlc/drafts/adr/ADR-7-cache.md").read_text() == "proposed\n"


def test_a_new_code_branch_uses_the_known_default_when_origin_is_silent(repo, tmp_path):
    ps_on_intent_branch_with_drafts(repo)
    w = repo["work"]
    git(w, "remote", "set-url", "origin", str(tmp_path / "unreachable.git"))
    r = run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "rev-parse", "HEAD") == git(w, "rev-parse", "refs/remotes/origin/main")


def test_a_new_code_branch_warns_when_no_default_branch_is_known(repo, tmp_path):
    ps_on_intent_branch_with_drafts(repo)
    w = repo["work"]
    head = git(w, "rev-parse", "HEAD")
    git(w, "remote", "set-url", "origin", str(tmp_path / "unreachable.git"))
    git(w, "update-ref", "-d", "refs/remotes/origin/main")
    r = run(PS / "run-branch.ps1", w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert "no origin default branch found" in r.stderr and MISSION in r.stderr
    assert git(w, "rev-parse", "HEAD") == head


def test_commit_step_accepts_the_capture_file(repo):
    w = repo["work"]
    write(w, "docs/adlc/intent/adlc-workspace-12.md", "captured\n")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, "docs/adlc/intent/adlc-workspace-12.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "show", "--name-only", "--format=", "HEAD") == "docs/adlc/intent/adlc-workspace-12.md"


@pytest.mark.parametrize("path", ["docs/adlc/intentx/a.md", "docs/adlc/other.md", "docs/adlc/intent"])
def test_commit_step_still_refuses_neighbours_of_the_capture_path(repo, path):
    w = repo["work"]
    write(w, "docs/adlc/intentx/a.md", "x\n")
    write(w, "docs/adlc/other.md", "x\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(PS / "commit-step.ps1", w, *STEP_ARGS, path, env=RUN_ENV)
    assert r.returncode != 0
    assert "allowlist" in r.stderr
    assert git(w, "rev-parse", "HEAD") == head


# ── the code host picks the provider (cross-host code MR) ───────────────────

def ps_on_github_origin(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_run_branch(repo)


def ps_github_env(repo, extra):
    gh_bin = fake_cli(repo["tmp"], "gh", GH_FULL)
    env, glab_log, out = open_mr_env(repo)
    gh_log = repo["tmp"] / "gh.log"
    env.update(PATH=f"{gh_bin}:{env['PATH']}", FAKE_LOG=str(gh_log))
    env.update(extra)
    return env, gh_log, out


def test_open_mr_cross_host_opens_a_github_pr_for_a_gitlab_issue(repo):
    ps_on_github_origin(repo)
    env, log, out = ps_github_env(repo, {"ISSUE_PROVIDER": "gitlab", "ADLC_INITIATOR": "U123"})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://github.com/g/adlc-workspace/pull/9"
    calls = log.read_text()
    create = next(l for l in calls.splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Issue: https://gl.test/g/adlc-workspace/-/issues/12" in create
    assert "issues/12" not in calls.replace("-/issues/12", "")
    assert "-X PATCH" not in calls
    assigned = [l for l in calls.splitlines() if "/assignees" in l]
    assert len(assigned) == 1 and "assignees[]=runner-bot" in assigned[0]
    assert not (repo["tmp"] / "glab.log").exists()
    assert json.loads(out.read_text())["mr_url"].endswith("/pull/9")


def ps_on_code_branch_on_github(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    (repo["work"] / "code.txt").write_text("code\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "code")


def test_open_mr_cross_host_code_pr_carries_no_close_keyword(repo):
    # GitHub cannot close a GitLab issue: the keyword would be noise.
    ps_on_code_branch_on_github(repo)
    env, log, out = ps_github_env(repo, {"ISSUE_PROVIDER": "gitlab"})
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    create = next(l for l in log.read_text().splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Closes #" not in log.read_text()  # the body spans log lines


def test_open_mr_same_host_github_code_pr_closes_the_issue(repo):
    ps_on_code_branch_on_github(repo)
    env, log, out = ps_github_env(repo, {"ISSUE_PROVIDER": "github"})
    r = run(PS / "open-mr.ps1", repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    create = next(l for l in log.read_text().splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Closes #12" in log.read_text()  # the body spans log lines


def test_open_mr_same_host_github_still_propagates_the_issue_milestone(repo):
    ps_on_github_origin(repo)
    env, log, out = ps_github_env(repo, {"ISSUE_PROVIDER": "github"})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    calls = log.read_text()
    assert "repos/g/adlc-workspace/issues/12" in calls
    assert any("-X PATCH" in l and "milestone=3" in l for l in calls.splitlines())
    assert any("assignees[]=octo" in l for l in calls.splitlines())


@pytest.mark.parametrize("issue_provider", ["gitlab", "github"])
def test_open_mr_refuses_an_unknown_origin_host_before_any_api_call(repo, issue_provider):
    git(repo["work"], "remote", "set-url", "origin", "https://bitbucket.org/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://bitbucket.org/g/adlc-workspace.git")
    on_run_branch(repo)
    env, log, out = ps_github_env(repo, {"ISSUE_PROVIDER": issue_provider})
    r = run(PS / "open-mr.ps1", repo["work"], env=env)
    assert r.returncode != 0
    assert "bitbucket.org" in r.stderr and "no token is sent" in r.stderr
    assert not log.exists() and not (repo["tmp"] / "glab.log").exists()
    assert not out.exists()
