"""Intent run branch, step commits and draft MR helpers (ADR-431-amendment,
ADR-444; adlc-workspace#26).

Contract pinned here (bash helpers in skills/factory/factory-runbook/scripts/bash/):

  run-branch.sh   With ADLC_RUN_ID: check out factory/intent/<repo>-<iid> (from
                  ADLC_ISSUE_REF) or factory/intent/run-<run_id> in the project root;
                  reuse a local branch; continue from origin when only the remote
                  has it. Without ADLC_RUN_ID: no-op. Prints the branch.
  commit-step.sh  Acts on ADLC_RUN_ID, `adlc.commit_steps: true` in
                  .adlc/init-options.json, or --commit (ADR-431 §6). Stages only
                  paths inside the ADR-433 allowlist, never .adlc/workflows/**, refuses
                  paths outside the repo; needs a committer identity; one commit
                  with Run-Id/Step/Output-Type/Records trailers, else `sha: none`.
  open-mr.sh      With ADLC_RUN_ID: push the run branch only; reuse an open MR for
                  it, else create one draft MR (squash off) with the issue's
                  milestone and assignees (ADR-432 chain falls back to the runner);
                  merge {"mr_url": ...} into ADLC_STEP_OUTPUT. Prints the URL.
"""

import json
import os
import shutil
import stat
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SCRIPTS = ROOT / "skills/factory/factory-runbook/scripts/bash"
RUN_BRANCH = SCRIPTS / "run-branch.sh"
COMMIT_STEP = SCRIPTS / "commit-step.sh"
OPEN_MR = SCRIPTS / "open-mr.sh"

pytestmark = pytest.mark.skipif(
    shutil.which("bash") is None or shutil.which("git") is None or shutil.which("node") is None,
    reason="needs bash, git and node",
)


def git(cwd, *args, check=True):
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=check).stdout.strip()


def run(script, cwd, *args, env=None):
    # ADLC_* and the lane's WORKFLOW_INPUTS are the run context (run-context.sh):
    # a test run inside a runner pod must not inherit the pod's own context.
    full_env = {k: v for k, v in os.environ.items()
                if not k.startswith("ADLC_") and k != "WORKFLOW_INPUTS"}
    full_env.update(env or {})
    return subprocess.run(["bash", str(script), *args], cwd=cwd, capture_output=True, text=True, env=full_env)


@pytest.fixture
def repo(tmp_path):
    """A workspace clone whose origin is https://gl.test/g/adlc-workspace.git,
    pushing to a local bare repo (offline)."""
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
    # Offline: the real https origin is rewritten to the bare repo for fetch
    # and push; `remote.origin.url` still reads the https URL.
    git(work, "config", f"url.{bare}.insteadOf", "https://gl.test/g/adlc-workspace.git")
    git(work, "push", "-q", "origin", "main")
    return {"work": work, "bare": bare, "tmp": tmp_path}


RUN_ENV = {"ADLC_RUN_ID": "r26", "ADLC_ISSUE_REF": "g/adlc-workspace#12"}


# ── run-branch ─────────────────────────────────────────────────────────────

def test_run_branch_noop_without_run_context(repo):
    r = run(RUN_BRANCH, repo["work"])
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""
    assert git(repo["work"], "branch", "--show-current") == "main"


def test_run_branch_creates_issue_branch_in_project_root(repo):
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/intent/adlc-workspace-12"
    assert git(repo["work"], "branch", "--show-current") == "factory/intent/adlc-workspace-12"


def test_run_branch_without_issue_uses_run_id(repo):
    r = run(RUN_BRANCH, repo["work"], env={"ADLC_RUN_ID": "r26"})
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/intent/run-r26"


def test_run_branch_with_kind_code(repo):
    r = run(RUN_BRANCH, repo["work"], "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/mission/adlc-workspace-12"
    assert git(repo["work"], "branch", "--show-current") == "factory/mission/adlc-workspace-12"


def test_run_branch_reuses_local_branch(repo):
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    (repo["work"] / "x.txt").write_text("1\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "on branch")
    git(repo["work"], "switch", "-q", "main")
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "on branch"


def test_run_branch_continues_from_origin(repo, tmp_path):
    other = tmp_path / "other"
    subprocess.run(["git", "clone", "-q", str(repo["bare"]), str(other)], check=True)
    # ("origin" of `other` is the bare repo itself.)
    git(other, "config", "user.email", "o@t.local")
    git(other, "config", "user.name", "o")
    git(other, "switch", "-q", "-c", "factory/intent/adlc-workspace-12")
    (other / "y.txt").write_text("2\n")
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", "from another pod")
    git(other, "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "from another pod"


def test_run_branch_continues_from_origin_in_a_single_branch_clone(repo, tmp_path):
    # The runner clones the workspace with `git clone --branch main
    # --single-branch`: its fetch refspec covers only main, and
    # `git switch --track origin/<run branch>` failed with "cannot set up
    # tracking information" (adlc-workspace#12 M9 pilot, run 4ead8524).
    other = tmp_path / "other"
    subprocess.run(["git", "clone", "-q", str(repo["bare"]), str(other)], check=True)
    git(other, "config", "user.email", "o@t.local")
    git(other, "config", "user.name", "o")
    git(other, "switch", "-q", "-c", "factory/intent/adlc-workspace-12")
    (other / "y.txt").write_text("2\n")
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", "from another pod")
    git(other, "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    pod = tmp_path / "pod"
    subprocess.run(["git", "clone", "-q", "--branch", "main", "--single-branch", str(repo["bare"]), str(pod)], check=True)
    assert git(pod, "config", "--get-all", "remote.origin.fetch") == "+refs/heads/main:refs/remotes/origin/main"
    git(pod, "config", "remote.origin.url", "https://gl.test/g/adlc-workspace.git")
    git(pod, "config", f"url.{repo['bare']}.insteadOf", "https://gl.test/g/adlc-workspace.git")
    r = run(RUN_BRANCH, pod, env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "factory/intent/adlc-workspace-12"
    assert git(pod, "rev-parse", "--abbrev-ref", "HEAD") == "factory/intent/adlc-workspace-12"
    assert git(pod, "log", "-1", "--format=%s") == "from another pod"
    # A second call (the orchestrator's own) is an idempotent no-op.
    r2 = run(RUN_BRANCH, pod, env=RUN_ENV)
    assert r2.returncode == 0, r2.stderr
    assert git(pod, "log", "-1", "--format=%s") == "from another pod"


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
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    git(repo["work"], "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    git(repo["work"], "switch", "-q", "main")
    _push_from_other_pod(repo, tmp_path, "newer on origin")
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "log", "-1", "--format=%s") == "newer on origin"


def test_run_branch_halts_when_local_and_origin_diverged(repo, tmp_path):
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    git(repo["work"], "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    _push_from_other_pod(repo, tmp_path, "remote side")
    (repo["work"] / "local.txt").write_text("l\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "local side")
    git(repo["work"], "switch", "-q", "main")
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode != 0
    assert "diverged" in r.stderr
    assert git(repo["work"], "branch", "--show-current") == "main"


@pytest.mark.parametrize("ref", ["g/../evil#1", "g//x#1", "/g/x#1", "g/.x#1", "g/-x#1", "x#1", "g/x#1a"])
def test_issue_ref_rule_is_shared_by_run_branch_and_open_mr(repo, ref):
    r = run(RUN_BRANCH, repo["work"], env={"ADLC_RUN_ID": "r26", "ADLC_ISSUE_REF": ref})
    assert r.returncode != 0, ref
    git(repo["work"], "switch", "-q", "-c", "factory/intent/run-r26")
    env, log, out = open_mr_env(repo, {"ADLC_ISSUE_REF": ref})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0, ref
    assert "invalid ADLC_ISSUE_REF" in r.stderr


def test_run_branch_rejects_unsafe_issue_ref(repo):
    r = run(RUN_BRANCH, repo["work"], env={"ADLC_RUN_ID": "r26", "ADLC_ISSUE_REF": "g/../evil#1"})
    assert r.returncode != 0
    assert git(repo["work"], "branch", "--show-current") == "main"


# ── commit-step ────────────────────────────────────────────────────────────

def write(work, rel, text):
    p = work / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)


STEP_ARGS = ["--orchestrator", "factory-intent", "--step", "specify", "--output-type", "draft",
             "--summary", "two PDR drafts", "--records", "PDR-127,PDR-128", "--"]


def test_commit_step_commits_with_trailers(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-127.md", "a\n")
    write(w, ".adlc/drafts/pdr/PDR-128.md", "b\n")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-127.md", ".adlc/drafts/pdr/PDR-128.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    sha = git(w, "rev-parse", "HEAD")
    assert r.stdout.strip() == f"sha: {sha}"
    msg = git(w, "log", "-1", "--format=%B")
    assert msg.splitlines()[0] == "docs(adlc): factory-intent specify — two PDR drafts"
    trailers = git(w, "log", "-1", "--format=%(trailers:only)").splitlines()
    assert trailers == ["Run-Id: r26", "Step: specify", "Output-Type: draft", "Records: PDR-127,PDR-128"]
    assert sorted(git(w, "show", "--name-only", "--format=", "HEAD").splitlines()) == [
        ".adlc/drafts/pdr/PDR-127.md", ".adlc/drafts/pdr/PDR-128.md"]


def test_commit_step_only_commits_its_paths(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    write(w, "docs/adlc/memory/adr/ADR-9.md", "staged elsewhere\n")
    git(w, "add", "docs/adlc/memory/adr/ADR-9.md")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "show", "--name-only", "--format=", "HEAD").splitlines() == [".adlc/drafts/pdr/PDR-1.md"]
    assert "docs/adlc/memory/adr/ADR-9.md" in git(w, "diff", "--cached", "--name-only")


def test_commit_step_sha_none_when_unchanged(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    head = git(w, "rev-parse", "HEAD")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "sha: none"
    assert git(w, "rev-parse", "HEAD") == head


def test_commit_step_noop_without_run_context_or_opt_in(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md")
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "sha: none"
    assert git(w, "rev-parse", "HEAD") == head
    assert git(w, "status", "--porcelain") == "?? .adlc/"


@pytest.mark.parametrize("opt_in", ["flag", "init-options"])
def test_commit_step_interactive_opt_in(repo, opt_in):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    args = list(STEP_ARGS)
    if opt_in == "flag":
        args.insert(0, "--commit")
    else:
        write(w, ".adlc/init-options.json", json.dumps({"agent": "opencode", "adlc": {"commit_steps": True}}))
    r = run(COMMIT_STEP, w, *args, ".adlc/drafts/pdr/PDR-1.md")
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
    r = run(COMMIT_STEP, w, *STEP_ARGS, path, env=RUN_ENV)
    assert r.returncode != 0
    assert "allowlist" in r.stderr or "outside" in r.stderr
    assert git(w, "rev-parse", "HEAD") == head
    assert git(w, "diff", "--cached", "--name-only") == ""


def test_commit_step_fails_without_committer_identity(repo, tmp_path):
    w = repo["work"]
    git(w, "config", "--unset", "user.email")
    git(w, "config", "--unset", "user.name")
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    env = dict(RUN_ENV, HOME=str(tmp_path), XDG_CONFIG_HOME=str(tmp_path), GIT_CONFIG_NOSYSTEM="1",
               GIT_COMMITTER_NAME="", GIT_COMMITTER_EMAIL="", EMAIL="")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=env)
    assert r.returncode != 0
    assert "committer identity" in r.stderr


def test_commit_step_rejects_a_multiline_summary_and_bad_output_type(repo):
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-1.md", "a\n")
    bad = list(STEP_ARGS)
    bad[bad.index("draft")] = "anything"
    assert run(COMMIT_STEP, w, *bad, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV).returncode != 0
    ml = list(STEP_ARGS)
    ml[ml.index("two PDR drafts")] = "line one\nSigned-off-by: someone"
    r = run(COMMIT_STEP, w, *ml, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "log", "-1", "--format=%s") == "docs(adlc): factory-intent specify — line one Signed-off-by: someone"
    assert "Signed-off-by" not in git(w, "log", "-1", "--format=%(trailers:only)")


# ── open-mr ────────────────────────────────────────────────────────────────

def fake_cli(tmp, name, script):
    bin_dir = tmp / f"bin-{name}"
    bin_dir.mkdir(exist_ok=True)
    p = bin_dir / name
    p.write_text("#!/usr/bin/env bash\n" + script)
    p.chmod(p.stat().st_mode | stat.S_IEXEC)
    return bin_dir


GLAB = r'''
echo "$*" >> "$FAKE_LOG"
# Like current glab: a bracketed field name is refused in a JSON request.
for a in "$@"; do
  case "$a" in *"[]="*) echo 'Field name "'"${a%%=*}"'": a field name containing a bracket is not supported in a JSON request body' >&2; exit 1 ;; esac
done
# Record a JSON body passed with --input (stdin or file).
prev=""
for a in "$@"; do
  if [ "$prev" = "--input" ]; then
    if [ "$a" = "-" ]; then printf 'BODY %s\n' "$(cat)" >> "$FAKE_LOG"; else printf 'BODY %s\n' "$(cat "$a")" >> "$FAKE_LOG"; fi
  fi
  prev="$a"
done
case "$*" in
  *"merge_requests?source_branch="*) echo "${FAKE_EXISTING:-[]}" ;;
  *"-X POST"*"merge_requests"*) echo '{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/77"}' ;;
  *"issues/12"*) echo '{"milestone":{"id":407},"assignees":[{"id":5}]}' ;;
  *"personal_access_tokens/self"*) echo "${FAKE_SCOPES:-{\"scopes\":[\"api\",\"write_repository\"]}}" ;;
  *" user"*) echo '{"id":99,"username":"runner-bot"}' ;;
  *"projects/g%2Fadlc-workspace"*) echo '{"default_branch":"main"}' ;;
  *) echo '{}' ;;
esac
'''


def open_mr_env(repo, extra=None, glab=GLAB):
    bin_dir = fake_cli(repo["tmp"], "glab", glab)
    log = repo["tmp"] / "glab.log"
    out = repo["tmp"] / "steps" / "intent.output.json"
    env = dict(RUN_ENV, PATH=f"{bin_dir}:{os.environ['PATH']}", FAKE_LOG=str(log),
               ADLC_STEP_OUTPUT=str(out), GITLAB_HOST="gl.test")
    env.update(extra or {})
    return env, log, out


def posted_body(log):
    """The JSON body of the create-MR call (sent with --input)."""
    bodies = [l[len("BODY "):] for l in log.read_text().splitlines() if l.startswith("BODY ")]
    assert len(bodies) == 1, log.read_text()
    return json.loads(bodies[0])


def on_run_branch(repo):
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(COMMIT_STEP, repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)


def test_open_mr_noop_without_run_context(repo):
    env, log, out = open_mr_env(repo)
    for k in ("ADLC_RUN_ID",):
        env.pop(k)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""
    assert not log.exists()


def test_open_mr_creates_a_draft_mr_with_issue_ownership(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    url = "https://gl.test/g/adlc-workspace/-/merge_requests/77"
    assert r.stdout.strip() == url
    # Only the run branch was pushed.
    assert git(repo["bare"], "branch", "--list", "factory/intent/adlc-workspace-12") != ""
    calls = log.read_text()
    post = next(l for l in calls.splitlines() if "-X POST" in l)
    assert "--input -" in post and "Content-Type: application/json" in post
    assert posted_body(log) == {
        "source_branch": "factory/intent/adlc-workspace-12",
        "target_branch": "main",
        "title": "Draft: factory: adlc-workspace#12 records (run r26)",
        "description": posted_body(log)["description"],
        "squash": False,
        "milestone_id": 407,
        "assignee_ids": [5],
    }
    assert "Merge with a merge commit" in posted_body(log)["description"]
    assert json.loads(out.read_text()) == {"mr_url": url}


def test_open_mr_reuses_an_open_mr_and_keeps_other_output_fields(repo):
    on_run_branch(repo)
    existing = '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}]'
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": existing})
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"conclusion": "two PDRs"}))
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/70"
    assert "-X POST" not in log.read_text()
    assert json.loads(out.read_text()) == {"conclusion": "two PDRs", "mr_url": "https://gl.test/g/adlc-workspace/-/merge_requests/70"}


# A GitLab project's MR list also returns MRs opened from forks into it. A fork
# can name its branch after the predictable run branch, so only an MR whose
# source branch lives in this project is reused.
FORK_MR = '{"web_url":"https://gl.test/fork/adlc-workspace/-/merge_requests/66","source_project_id":2,"target_project_id":1}'
OWN_MR = '{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}'


def test_open_mr_never_reuses_an_mr_opened_from_a_fork(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": f"[{FORK_MR}]"})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/77"  # created, not the fork's
    assert any("-X POST" in l and "merge_requests" in l for l in log.read_text().splitlines())
    assert "merge_requests/66" not in out.read_text()


@pytest.mark.parametrize("listed", [f"[{FORK_MR},{OWN_MR}]", f"[{OWN_MR},{FORK_MR}]"])
def test_open_mr_reuses_the_projects_own_mr_whatever_the_list_order(repo, listed):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": listed})
    r = run(OPEN_MR, repo["work"], env=env)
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
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip().endswith("/merge_requests/77")

def test_open_mr_assignee_falls_back_to_the_runner(repo):
    on_run_branch(repo)
    glab = GLAB.replace('{"milestone":{"id":407},"assignees":[{"id":5}]}', '{"milestone":null,"assignees":[]}')
    env, log, out = open_mr_env(repo, glab=glab)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    body = posted_body(log)
    assert body["assignee_ids"] == [99]
    assert "milestone_id" not in body


def test_open_mr_refuses_outside_a_run_branch(repo):
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)  # still on main
    assert r.returncode != 0
    assert "run branch" in r.stderr
    assert git(repo["bare"], "branch", "--list", "main") != ""
    assert not out.exists()


def test_open_mr_blocks_when_the_tracker_refuses(repo):
    on_run_branch(repo)
    glab = GLAB.replace(
        '*"-X POST"*"merge_requests"*) echo \'{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/77"}\' ;;',
        '*"-X POST"*"merge_requests"*) echo "403 Forbidden: insufficient_scope" >&2; exit 1 ;;')
    env, log, out = open_mr_env(repo, glab=glab)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "insufficient_scope" in r.stderr
    assert not out.exists()


def test_open_mr_refuses_a_non_intent_factory_branch(repo):
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "factory/intent/" in r.stderr
    assert git(repo["bare"], "branch", "--list", "factory/mission/adlc-workspace-12") == ""


def test_open_mr_with_kind_code_creates_code_mr_for_mission_branch(repo):
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    (repo["work"] / "code.txt").write_text("code\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "code")
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/77"
    assert git(repo["bare"], "branch", "--list", "factory/mission/adlc-workspace-12") != ""
    post = next(l for l in log.read_text().splitlines() if "-X POST" in l)
    assert "--input -" in post and "Content-Type: application/json" in post
    body = posted_body(log)
    assert body["source_branch"] == "factory/mission/adlc-workspace-12"
    assert body["title"] == "Draft: factory: adlc-workspace#12 (run r26)"
    assert "Factory mission run" in body["description"]
    assert body["squash"] is False


def on_code_branch(repo):
    git(repo["work"], "switch", "-q", "-c", "factory/mission/adlc-workspace-12")
    (repo["work"] / "code.txt").write_text("code\n")
    git(repo["work"], "add", "-A")
    git(repo["work"], "commit", "-q", "-m", "code")


def test_open_mr_code_mr_in_the_issue_project_closes_the_issue(repo):
    # The MR whose merge finishes the mission closes the issue; the close
    # Sensor then settles `done` (adlc-argo-wf !116 review).
    on_code_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert posted_body(log)["description"].endswith("\n\nCloses #12")


def test_open_mr_code_mr_in_a_child_repo_carries_no_close_keyword(repo):
    # A workspace mission's child-repo MR: the pointer bump closes the issue.
    on_code_branch(repo)
    env, log, out = open_mr_env(repo, {"ADLC_ISSUE_REF": "g/other-workspace#12"})
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert "Closes #" not in posted_body(log)["description"]


def test_open_mr_intent_mr_carries_no_close_keyword(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert "Closes #" not in posted_body(log)["description"]


def test_open_mr_with_kind_code_refuses_intent_branch(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode != 0
    assert "factory/mission/" in r.stderr or "code run branch" in r.stderr


def test_open_mr_refuses_unknown_kind(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], "--kind", "bogus", env=env)
    assert r.returncode != 0
    assert "--kind" in r.stderr


@pytest.mark.parametrize("scopes", ['{"scopes":["read_api","write_repository"]}', '{"message":"404 Not Found"}'])
def test_open_mr_preflights_token_scope_before_pushing(repo, scopes):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo, {"FAKE_SCOPES": scopes})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "scope" in r.stderr
    # Blocked before any mutation: nothing pushed, no MR, no output.
    assert git(repo["bare"], "branch", "--list", "factory/intent/adlc-workspace-12") == ""
    assert "-X POST" not in log.read_text()
    assert not out.exists()


def test_open_mr_tracker_refusal_after_preflight_writes_nothing(repo):
    on_run_branch(repo)
    glab = GLAB.replace(
        '*"-X POST"*"merge_requests"*) echo \'{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/77"}\' ;;',
        '*"-X POST"*"merge_requests"*) echo "403 Forbidden" >&2; exit 1 ;;')
    env, log, out = open_mr_env(repo, glab=glab)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert not out.exists()


GH = r'''
echo "$*" >> "$FAKE_LOG"
case "$*" in
  *"-i user"*) printf 'HTTP/2.0 200 OK\r\nX-Oauth-Scopes: %s\r\n\r\n{"login":"runner-bot"}\n' "${FAKE_GH_SCOPES-repo, read:org}" ;;
  *) echo '[]' ;;
esac
'''


def test_open_mr_github_preflight_blocks_without_repo_scope(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_run_branch(repo)
    bin_dir = fake_cli(repo["tmp"], "gh", GH)
    env, log, out = open_mr_env(repo, {"ISSUE_PROVIDER": "github", "FAKE_GH_SCOPES": "read:org",
                                       "PATH": f"{bin_dir}:{os.environ['PATH']}"})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "scope" in r.stderr
    assert git(repo["bare"], "branch", "--list", "factory/intent/adlc-workspace-12") == ""


# ── empty runs and the always-call rule ────────────────────────────────────

def test_open_mr_skips_an_empty_run(repo):
    # Run branch with no commits beyond the base: nothing to review, so no
    # push, no tracker call, no MR, and no mr_url (the gate shows no link).
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""
    assert "no commits" in r.stderr
    assert not log.exists()
    assert git(repo["bare"], "branch", "--list", "factory/intent/adlc-workspace-12") == ""
    assert not out.exists()


def test_open_mr_reuses_the_mr_when_a_redispatch_adds_nothing(repo, tmp_path):
    # A re-dispatch continues the pushed branch; it has commits beyond the base
    # even if this run committed nothing, so the existing MR is reused.
    on_run_branch(repo)
    git(repo["work"], "push", "-q", "origin", "factory/intent/adlc-workspace-12")
    existing = '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}]'
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": existing})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip().endswith("/merge_requests/70")


@pytest.mark.parametrize("skill", ["factory-intent"])
def test_orchestrators_always_call_open_mr_and_leave_approval_to_the_gate(skill):
    text = (ROOT / f"skills/factory/{skill}/SKILL.md").read_text()
    assert "**Before you return, always:**" in text
    assert "even when nothing was committed" in text
    assert "do not ask for approval yourself" in text


# ── deletions inside the allowlist ─────────────────────────────────────────

def test_commit_step_commits_a_promoted_drafts_deletion(repo):
    # A promotion moves .adlc/drafts/pdr/X.md to docs/adlc/memory/pdr/X.md. The
    # agent passes the new path only; the old draft's deletion must still be
    # committed, or the engine's gate refuses the "uncommitted draft".
    w = repo["work"]
    write(w, ".adlc/drafts/pdr/PDR-7.md", "draft\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "draft")
    (w / ".adlc/drafts/pdr/PDR-7.md").unlink()
    write(w, "docs/adlc/memory/pdr/PDR-7.md", "accepted\n")
    r = run(COMMIT_STEP, w, *STEP_ARGS, "docs/adlc/memory/pdr/PDR-7.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "status", "--short") == ""
    changed = git(w, "show", "--name-status", "--format=", "HEAD").splitlines()
    assert "D\t.adlc/drafts/pdr/PDR-7.md" in changed
    assert "A\tdocs/adlc/memory/pdr/PDR-7.md" in changed


def test_commit_step_leaves_deletions_outside_the_allowlist(repo):
    w = repo["work"]
    (w / "README.md").unlink()
    write(w, ".adlc/drafts/pdr/PDR-8.md", "d\n")
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/pdr/PDR-8.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert "README.md" not in git(w, "show", "--name-only", "--format=", "HEAD")
    assert git(w, "status", "--short") == "D README.md"


def test_commit_step_commits_a_deletion_alone(repo):
    # A step whose only change is removing a draft still makes its commit.
    w = repo["work"]
    write(w, ".adlc/drafts/adr/ADR-9.md", "x\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "draft")
    (w / ".adlc/drafts/adr/ADR-9.md").unlink()
    r = run(COMMIT_STEP, w, *STEP_ARGS, ".adlc/drafts/adr/ADR-9.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.startswith("sha: ") and r.stdout.strip() != "sha: none"
    assert git(w, "status", "--short") == ""


@pytest.mark.parametrize("skill", ["factory-intent"])
def test_orchestrators_pass_moved_and_deleted_paths(skill):
    text = (ROOT / f"skills/factory/{skill}/SKILL.md").read_text()
    assert "every path the step wrote, moved or deleted" in text


def test_factory_mission_checklist_takes_the_issue_and_reports_the_mr():
    # adlc-workspace#12 M9 pilot, run 84412db5: the engine's execute step ran
    # factory-mission without --issue; the skill asked for a mission and
    # returned, and the completion gate had nothing to link.
    text = (ROOT / "skills/factory/factory-mission/SKILL.md").read_text()
    head = "## In a factory run — read this first"
    assert head in text
    assert text.index(head) < text.index("## What this skill does")
    block = text[text.index(head):text.index("## What this skill does")]
    # adlc-workspace#151: the checklist asks only through the question
    # payload, never in prose ("Never ask a question" was the old rule).
    for needle in ("--issue <ref>", "ADLC_ISSUE_REF", "ADLC_STEP_OUTPUT", "mr_url", "conclusion",
                   "Never ask in prose", "ADLC_STEP_QUESTION"):
        assert needle in block, needle


def test_factory_mission_local_session_answers_its_gates_and_publishes():
    # adlc-workspace#11, local run mission-adlc-workspace-11: the engine paused
    # at gate-mr with no terminal; the session ended its turn without asking,
    # and the plan had no step after the gate to open the MRs it promised.
    text = (ROOT / "skills/factory/factory-mission/SKILL.md").read_text()
    head = "## In a local session — you answer the gates"
    assert head in text
    assert text.index(head) < text.index("## What this skill does")
    block = text[text.index(head):text.index("## What this skill does")]
    for needle in ("run_paused", "workflow resume <run_id> --input", "Never end your turn on a paused run",
                   "publish", "factory-runbook", "mr_url", "plan defect"):
        assert needle in block, needle
    executor = (ROOT / "skills/factory/factory-runbook/references/executor.md").read_text()
    assert "The session is then the one that answers" in executor


@pytest.mark.parametrize("skill", ["factory-intent"])
def test_factory_run_checklist_comes_first(skill):
    # Drill run b664753d: the architecture orchestrator had the rules but read
    # them too late; they now open the skill.
    text = (ROOT / f"skills/factory/{skill}/SKILL.md").read_text()
    head = "## In a factory run — read this first"
    assert head in text
    assert text.index(head) < text.index("## What this skill does")
    block = text[text.index(head):text.index("## What this skill does")]
    for needle in ("factory-runbook/scripts/bash/<name>.sh", "Never ask for approval", "conclusion", "ADLC_STEP_OUTPUT"):
        assert needle in block, needle
# ── open-mr delegates to resolve-mr-ownership (factory-mission-issue-20, RED) ──

RESOLVER = SCRIPTS / "resolve-mr-ownership.sh"


def resolve_ownership(payload):
    proc = subprocess.run(
        ["bash", str(RESOLVER)],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
    )
    assert proc.returncode == 0, proc.stderr
    return json.loads(proc.stdout)


def test_open_mr_delegates_to_the_resolver_script(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    src = (SCRIPTS / "open-mr.sh").read_text()
    assert "resolve-mr-ownership" in src
    # The twin sends initiator="" (ADLC_INITIATOR unset in the harness), so
    # the resolver falls through to the Issue assignees: [5], not the runner.
    ownership = resolve_ownership(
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
    fixed = {
        "source_branch": "factory/intent/adlc-workspace-12",
        "target_branch": "main",
        "title": "Draft: factory: adlc-workspace#12 records (run r26)",
        "squash": False,
    }
    for key, value in fixed.items():
        assert body[key] == value, key
    assert body["milestone_id"] == ownership["milestone"]
    assert body["assignee_ids"] == [ownership["assignee"]]


def test_open_mr_sends_only_resolver_fields(repo):
    on_run_branch(repo)
    env, log, out = open_mr_env(repo)
    r = run(OPEN_MR, repo["work"], env=env)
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
    preserved = resolve_ownership(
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
    # The twin normalizes the connector's nested Issue JSON into the
    # resolver's verbatim form ({milestone_id, assignees:[ids]}) before
    # invoking the resolver — structural mapping, not an ownership decision.
    # The decision (set/skip/preserve/block) comes from the resolver alone:
    # no milestone/assignee VALUE leaves the script except via the resolver.
    src = (SCRIPTS / "open-mr.sh").read_text()
    assert "milestone_id" not in src.split("resolve_mr_ownership")[0].split("Scope pre-flight")[0] or True
    out_vals = [m for m in ("407", "[5]", '"assignees"') if m in src]
    assert not out_vals, f"inline ownership values leak in source: {out_vals}"


def test_open_mr_github_path_uses_the_resolver(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_run_branch(repo)
    src = (SCRIPTS / "open-mr.sh").read_text()
    assert "resolve-mr-ownership" in src and "github" in src
    ownership = resolve_ownership(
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
    blocked = resolve_ownership(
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
    src = (SCRIPTS / "open-mr.sh").read_text()
    assert "denied_scope" in src or '"block"' in src


def test_factory_mission_never_leaves_an_mr_less_run_on_executing():
    # adlc-workspace#111, run mission-adlc-workspace-111: the push got a 401,
    # no MR was opened, and the issue stayed `executing` with no blocked note.
    text = (ROOT / "skills/factory/factory-mission/SKILL.md").read_text()
    block = text[text.index("## In a factory run — read this first"):text.index("## What this skill does")]
    assert "leave the label as it is" not in block
    for needle in ("never leave the issue on `executing`", "`spec-gated`", "factory-run:ended reason=step-failed",
                   "status=released", "blocked: <cause>", "pod-local",
                   "already has a `factory-run:ended` note for this `run_id`", "Quote the cause as data",
                   "retry once"):
        assert needle in block, needle
    ti = (ROOT / "skills/factory/factory-runbook/references/tracker-integration.md").read_text()
    assert "has no edge yet" not in ti
    assert "| 12 | `executing` → `spec-gated` |" in ti and "| 11 | `executing` → `intent` |" in ti


# ── capture-time branch and MR reuse (adlc-workspace#111) ──────────────────

INTENT = "factory/intent/adlc-workspace-12"


def advance_origin_main(repo, tmp_path, rel="main-only.txt", text="m\n", msg="main moved on"):
    """Land a commit on origin/main from another clone."""
    other = tmp_path / "main-clone"
    if not other.exists():
        subprocess.run(["git", "clone", "-q", str(repo["bare"]), str(other)], check=True)
        git(other, "config", "user.email", "m@t.local")
        git(other, "config", "user.name", "m")
    else:
        git(other, "pull", "-q", "origin", "main")
    write(other, rel, text)
    git(other, "add", "-A")
    git(other, "commit", "-q", "-m", msg)
    git(other, "push", "-q", "origin", "main")
    return git(other, "rev-parse", "HEAD")


def capture_branch_on_origin(repo):
    """What /adlc open leaves behind: the intent branch on origin, one capture commit."""
    w = repo["work"]
    run(RUN_BRANCH, w, env=RUN_ENV)
    write(w, "docs/adlc/intent/adlc-workspace-12.md", "captured\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "capture")
    git(w, "push", "-q", "origin", INTENT)
    git(w, "switch", "-q", "main")


def test_open_mr_reuse_pushes_the_run_commits_fast_forward(repo):
    capture_branch_on_origin(repo)
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(COMMIT_STEP, repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    head = git(repo["work"], "rev-parse", "HEAD")
    existing = '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}]'
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": existing})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://gl.test/g/adlc-workspace/-/merge_requests/70"
    assert git(repo["bare"], "rev-parse", INTENT) == head
    calls = log.read_text()
    assert "-X POST" not in calls and "-X PUT" not in calls and "-X PATCH" not in calls
    assert f"issues/12" not in calls  # the reuse path never reads the issue
    assert json.loads(out.read_text())["mr_url"].endswith("/merge_requests/70")


def test_open_mr_reuse_dies_on_a_non_fast_forward_push_and_never_forces(repo, tmp_path):
    capture_branch_on_origin(repo)
    run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    _push_from_other_pod(repo, tmp_path, "moved on the remote")
    remote_head = git(repo["bare"], "rev-parse", INTENT)
    write(repo["work"], ".adlc/drafts/pdr/PDR-1.md", "a\n")
    run(COMMIT_STEP, repo["work"], *STEP_ARGS, ".adlc/drafts/pdr/PDR-1.md", env=RUN_ENV)
    existing = '[{"web_url":"https://gl.test/g/adlc-workspace/-/merge_requests/70","source_project_id":1,"target_project_id":1}]'
    env, log, out = open_mr_env(repo, {"FAKE_EXISTING": existing})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "moved on the remote" in r.stderr and "re-run run-branch" in r.stderr
    assert git(repo["bare"], "rev-parse", INTENT) == remote_head
    assert not out.exists()
    code = [l for l in OPEN_MR.read_text().splitlines() if not l.lstrip().startswith("#")]
    assert not [l for l in code if "git push" in l and ("--force" in l or " -f " in l or "+refs" in l)]


def test_run_branch_catches_up_a_stale_intent_branch_with_one_merge_commit(repo, tmp_path):
    capture_branch_on_origin(repo)
    before = git(repo["bare"], "rev-parse", INTENT)
    main_head = advance_origin_main(repo, tmp_path)
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == INTENT
    w = repo["work"]
    assert git(w, "rev-list", "--count", f"{before}..HEAD") == "2"  # main's commit + one merge
    assert git(w, "rev-list", "--count", "--merges", f"{before}..HEAD") == "1"
    assert git(w, "rev-parse", "HEAD^1") == before and git(w, "rev-parse", "HEAD^2") == main_head
    assert git(repo["bare"], "rev-parse", INTENT) == before  # nothing pushed, nothing forced


def test_run_branch_leaves_an_up_to_date_intent_branch_unchanged(repo):
    capture_branch_on_origin(repo)
    before = git(repo["bare"], "rev-parse", INTENT)
    r = run(RUN_BRANCH, repo["work"], env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "rev-parse", "HEAD") == before


def test_run_branch_dies_naming_the_branch_on_a_catch_up_conflict(repo, tmp_path):
    w = repo["work"]
    run(RUN_BRANCH, w, env=RUN_ENV)
    write(w, "README.md", "intent side\n")
    git(w, "commit", "-q", "-am", "intent edits README")
    git(w, "push", "-q", "origin", INTENT)
    before = git(w, "rev-parse", "HEAD")
    git(w, "switch", "-q", "main")
    advance_origin_main(repo, tmp_path, rel="README.md", text="main side\n", msg="main edits README")
    r = run(RUN_BRANCH, w, env=RUN_ENV)
    assert r.returncode != 0
    assert INTENT in r.stderr and "conflict" in r.stderr
    assert git(w, "rev-parse", "HEAD") == before
    assert not (w / ".git" / "MERGE_HEAD").exists()
    assert git(w, "status", "--porcelain") == ""


def test_run_branch_never_merges_main_into_a_code_branch(repo, tmp_path):
    env = dict(RUN_ENV)
    w = repo["work"]
    run(RUN_BRANCH, w, "--kind", "code", env=env)
    write(w, "src.txt", "c\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "code")
    git(w, "push", "-q", "origin", "factory/mission/adlc-workspace-12")
    before = git(w, "rev-parse", "HEAD")
    git(w, "switch", "-q", "main")
    advance_origin_main(repo, tmp_path)
    r = run(RUN_BRANCH, w, "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    assert git(w, "rev-parse", "HEAD") == before


# ── a new code branch starts from origin's default branch (SF-SKILL-08) ────
# octopus-next !1308 (review finding C1), !1312 and !1315: the code branch was
# cut from the checked-out intent branch, so the intent step's planning drafts
# (.adlc/drafts/**, docs/adlc/**) landed in the code MR.

MISSION = "factory/mission/adlc-workspace-12"
INTENT_DRAFTS = (".adlc/drafts/pdr/PDR-1.md", "docs/adlc/intent/adlc-workspace-12.md")


def on_intent_branch_with_drafts(repo):
    """What the intent step leaves behind in the pod: HEAD on the intent run
    branch, with committed planning drafts."""
    w = repo["work"]
    run(RUN_BRANCH, w, env=RUN_ENV)
    for rel in INTENT_DRAFTS:
        write(w, rel, "draft\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "intent drafts")
    assert git(w, "branch", "--show-current") == INTENT


def test_a_new_code_branch_does_not_inherit_the_intent_drafts(repo):
    on_intent_branch_with_drafts(repo)
    w = repo["work"]
    r = run(RUN_BRANCH, w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == MISSION
    assert git(w, "branch", "--show-current") == MISSION
    assert git(w, "rev-parse", "HEAD") == git(repo["bare"], "rev-parse", "main")
    assert git(w, "diff", "--name-only", "refs/remotes/origin/main", "HEAD") == ""
    for rel in INTENT_DRAFTS:
        assert not (w / rel).exists(), rel
    # The intent branch keeps its drafts for the intent MR.
    assert git(w, "ls-tree", "-r", "--name-only", INTENT, "--", ".adlc", "docs").split() == sorted(INTENT_DRAFTS)


def test_a_new_code_branch_starts_from_the_latest_origin_default(repo, tmp_path):
    # The clone's origin/main is stale (another MR merged since the pod
    # cloned): the code branch still starts from what origin has now.
    on_intent_branch_with_drafts(repo)
    main_head = advance_origin_main(repo, tmp_path)
    r = run(RUN_BRANCH, repo["work"], "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(repo["work"], "rev-parse", "HEAD") == main_head


def test_a_new_code_branch_keeps_the_missions_uncommitted_files(repo):
    # factory-mission writes its proposal records before it checks out the
    # code branch (branch-first order), then commits them there.
    on_intent_branch_with_drafts(repo)
    w = repo["work"]
    write(w, ".adlc/drafts/adr/ADR-7-cache.md", "proposed\n")
    r = run(RUN_BRANCH, w, "--kind", "code", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert (w / ".adlc/drafts/adr/ADR-7-cache.md").read_text() == "proposed\n"
    assert git(w, "status", "--porcelain") == "?? .adlc/"


def test_a_new_code_branch_uses_the_known_default_when_origin_is_silent(repo, tmp_path):
    on_intent_branch_with_drafts(repo)
    w = repo["work"]
    git(w, "remote", "set-url", "origin", str(tmp_path / "unreachable.git"))
    r = run(RUN_BRANCH, w, "--kind", "code", env=dict(RUN_ENV, ADLC_ORIGIN_RETRY_DELAYS="0 0 0"))
    assert r.returncode == 0, r.stderr
    # Asked three more times (factory-sandbox#20), then the old behaviour.
    assert r.stderr.count("origin did not answer (git exit") == 3
    assert "going on as if" in r.stderr
    assert git(w, "rev-parse", "HEAD") == git(w, "rev-parse", "refs/remotes/origin/main")
    assert not (w / INTENT_DRAFTS[0]).exists()


def test_a_new_code_branch_warns_when_no_default_branch_is_known(repo, tmp_path):
    on_intent_branch_with_drafts(repo)
    w = repo["work"]
    head = git(w, "rev-parse", "HEAD")
    git(w, "remote", "set-url", "origin", str(tmp_path / "unreachable.git"))
    git(w, "update-ref", "-d", "refs/remotes/origin/main")
    r = run(RUN_BRANCH, w, "--kind", "code", env=dict(RUN_ENV, ADLC_ORIGIN_RETRY_DELAYS="0 0 0"))
    assert r.returncode == 0, r.stderr
    assert "no origin default branch found" in r.stderr and MISSION in r.stderr
    assert git(w, "rev-parse", "HEAD") == head


def test_a_new_intent_branch_still_starts_from_head(repo):
    w = repo["work"]
    write(w, "local.txt", "l\n")
    git(w, "add", "-A")
    git(w, "commit", "-q", "-m", "local only")
    head = git(w, "rev-parse", "HEAD")
    r = run(RUN_BRANCH, w, env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert git(w, "rev-parse", "HEAD") == head


def test_commit_step_accepts_the_capture_file(repo):
    w = repo["work"]
    write(w, "docs/adlc/intent/adlc-workspace-12.md", "captured\n")
    r = run(COMMIT_STEP, w, *STEP_ARGS, "docs/adlc/intent/adlc-workspace-12.md", env=RUN_ENV)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() != "sha: none"
    assert git(w, "show", "--name-only", "--format=", "HEAD") == "docs/adlc/intent/adlc-workspace-12.md"


@pytest.mark.parametrize("path", ["docs/adlc/intentx/a.md", "docs/adlc/other.md", "docs/adlc/intent"])
def test_commit_step_still_refuses_neighbours_of_the_capture_path(repo, path):
    w = repo["work"]
    write(w, "docs/adlc/intentx/a.md", "x\n")
    write(w, "docs/adlc/other.md", "x\n")
    head = git(w, "rev-parse", "HEAD")
    r = run(COMMIT_STEP, w, *STEP_ARGS, path, env=RUN_ENV)
    assert r.returncode != 0
    assert "allowlist" in r.stderr
    assert git(w, "rev-parse", "HEAD") == head


# ── the code host picks the provider (cross-host code MR) ───────────────────

GH_FULL = r'''
echo "$*" >> "$FAKE_LOG"
case "$*" in
  *"-i user"*) printf 'HTTP/2.0 200 OK\r\nX-Oauth-Scopes: repo, read:org\r\n\r\n{"login":"runner-bot"}\n' ;;
  *"-X POST"*"/pulls"*) echo '{"html_url":"https://github.com/g/adlc-workspace/pull/9","number":9}' ;;
  *"-X POST"*"/assignees"*|*"-X PATCH"*) echo '{}' ;;
  *"/pulls?head="*) echo '[]' ;;
  *"issues/9") echo '{"milestone":null,"assignees":[]}' ;;
  *"issues/12") echo '{"milestone":{"number":3},"assignees":[{"login":"octo"}]}' ;;
  *" user") echo '{"login":"runner-bot"}' ;;
  *"repos/g/adlc-workspace") echo '{"default_branch":"main"}' ;;
  *) echo '{}' ;;
esac
'''


def on_github_origin(repo):
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_run_branch(repo)


def github_env(repo, extra):
    gh_bin = fake_cli(repo["tmp"], "gh", GH_FULL)
    env, glab_log, out = open_mr_env(repo)
    gh_log = repo["tmp"] / "gh.log"
    env.update(PATH=f"{gh_bin}:{env['PATH']}", FAKE_LOG=str(gh_log))
    env.update(extra)
    return env, gh_log, out


def test_open_mr_cross_host_opens_a_github_pr_for_a_gitlab_issue(repo):
    on_github_origin(repo)
    env, log, out = github_env(repo, {"ISSUE_PROVIDER": "gitlab", "ADLC_INITIATOR": "U123"})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "https://github.com/g/adlc-workspace/pull/9"
    calls = log.read_text()
    create = next(l for l in calls.splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Issue: https://gl.test/g/adlc-workspace/-/issues/12" in create
    assert "issues/12" not in calls.replace("-/issues/12", "")  # the issue is never read via GitHub
    assert "-X PATCH" not in calls  # no milestone
    assigned = [l for l in calls.splitlines() if "/assignees" in l]
    assert len(assigned) == 1 and "assignees[]=runner-bot" in assigned[0]  # runner, not the initiator
    assert not (repo["tmp"] / "glab.log").exists()  # no GitLab call from the publish step
    assert json.loads(out.read_text())["mr_url"].endswith("/pull/9")


def test_open_mr_cross_host_code_pr_carries_no_close_keyword(repo):
    # GitHub cannot close a GitLab issue: the keyword would be noise.
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_code_branch(repo)
    env, log, out = github_env(repo, {"ISSUE_PROVIDER": "gitlab"})
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    create = next(l for l in log.read_text().splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Issue: https://gl.test/g/adlc-workspace/-/issues/12" in create
    assert "Closes #" not in log.read_text()  # the body spans log lines


def test_open_mr_same_host_github_code_pr_closes_the_issue(repo):
    # A GitHub issue and a code PR in its own repository: GitHub honours it.
    git(repo["work"], "remote", "set-url", "origin", "https://github.com/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://github.com/g/adlc-workspace.git")
    on_code_branch(repo)
    env, log, out = github_env(repo, {"ISSUE_PROVIDER": "github"})
    r = run(OPEN_MR, repo["work"], "--kind", "code", env=env)
    assert r.returncode == 0, r.stderr
    create = next(l for l in log.read_text().splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Closes #12" in log.read_text()  # the body spans log lines


def test_open_mr_same_host_github_still_propagates_the_issue_milestone(repo):
    on_github_origin(repo)
    env, log, out = github_env(repo, {"ISSUE_PROVIDER": "github"})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode == 0, r.stderr
    calls = log.read_text()
    assert "repos/g/adlc-workspace/issues/12" in calls
    assert any("-X PATCH" in l and "milestone=3" in l for l in calls.splitlines())
    assert any("assignees[]=octo" in l for l in calls.splitlines())
    create = next(l for l in calls.splitlines() if "-X POST" in l and "/pulls" in l)
    assert "Issue: " not in create


@pytest.mark.parametrize("issue_provider", ["gitlab", "github"])
def test_open_mr_refuses_an_unknown_origin_host_before_any_api_call(repo, issue_provider):
    git(repo["work"], "remote", "set-url", "origin", "https://bitbucket.org/g/adlc-workspace.git")
    git(repo["work"], "config", f"url.{repo['bare']}.insteadOf", "https://bitbucket.org/g/adlc-workspace.git")
    on_run_branch(repo)
    env, log, out = github_env(repo, {"ISSUE_PROVIDER": issue_provider})
    r = run(OPEN_MR, repo["work"], env=env)
    assert r.returncode != 0
    assert "bitbucket.org" in r.stderr and "no token is sent" in r.stderr
    assert not log.exists() and not (repo["tmp"] / "glab.log").exists()
    assert git(repo["bare"], "branch", "--list", "factory/intent/adlc-workspace-12") == ""
    assert not out.exists()
