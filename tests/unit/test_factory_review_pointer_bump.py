"""The workspace pointer-bump MR gets a mechanical review check (adlc-workspace#346).

ADR-pointer-bump-mr-gets-a-mechanical-review-check: once every child MR of a
workspace mission has merged, the workspace MR that moves the submodule
pointers is checked by a script, not reviewed again by an LLM. Five checks,
each failure an Important finding:

  1 reachable and merged  - each new SHA is on the child's default/target branch
  2 matches the mission   - moved paths == child entries of mr_urls, SHA == merged_sha
  3 fast-forward only     - old pointer is an ancestor of the new one
  4 no riders             - nothing but gitlinks (.gitmodules only when allowed)
  5 child verdicts exist  - merge-ready verdict on the last head or the merged commit

The ADR's Confirmation cases are the tests below. The fixtures are real git
repositories: a bare child "origin" and a workspace whose commits move a
gitlink. Both twins run every case (pwsh rows skip where pwsh is absent; CI
runs them).
"""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
REVIEW = ROOT / "skills/factory/factory-review/scripts"
BASH = REVIEW / "bash/check-pointer-bump.sh"
PWSH = REVIEW / "powershell/check-pointer-bump.ps1"
LINT = REVIEW / "bash/verdict-schema.sh"

TWINS = [
    pytest.param(["bash", str(BASH)], id="bash", marks=pytest.mark.requires_bash),
    pytest.param(["pwsh", "-NoProfile", "-File", str(PWSH)], id="pwsh",
                 marks=pytest.mark.skipif(shutil.which("pwsh") is None, reason="needs pwsh (CI runs it)")),
]

pytestmark = pytest.mark.skipif(
    shutil.which("node") is None or shutil.which("git") is None, reason="needs node and git")

CHILD_MR = "https://github.com/o/child/pull/7"
OTHER_MR = "https://gitlab.example.test/g/other/-/merge_requests/3"

GIT_ENV = {
    "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.test",
    "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.test",
    "GIT_CONFIG_NOSYSTEM": "1", "HOME": "/nonexistent",
    "GIT_ALLOW_PROTOCOL": "file",
}


def git(cwd, *args):
    import os
    env = dict(os.environ, **GIT_ENV)
    r = subprocess.run(["git", "-c", "init.defaultBranch=main", "-c", "protocol.file.allow=always",
                        *args], cwd=cwd, capture_output=True, text=True, env=env)
    assert r.returncode == 0, f"git {' '.join(args)} exited {r.returncode}\nstdout: {r.stdout}\nstderr: {r.stderr}"
    return r.stdout.strip()


def make_child(root, name):
    """A bare origin with main = c0 -> c1, plus a PR-only commit off c0."""
    work = root / f"{name}-work"
    work.mkdir()
    git(work, "init", "-q")
    (work / "f").write_text("0")
    git(work, "add", "f")
    git(work, "commit", "-qm", "c0")
    c0 = git(work, "rev-parse", "HEAD")
    git(work, "checkout", "-qb", "pr")
    (work / "f").write_text("pr")
    git(work, "commit", "-qam", "pr head")
    pr = git(work, "rev-parse", "HEAD")
    git(work, "checkout", "-q", "main")
    (work / "f").write_text("1")
    git(work, "commit", "-qam", "c1 (squash of pr)")
    c1 = git(work, "rev-parse", "HEAD")
    bare = root / f"{name}.git"
    git(root, "clone", "-q", "--bare", str(work), str(bare))
    # the PR head lives only on the pr branch of origin, never on main
    local = root / f"{name}-clone"
    git(root, "clone", "-q", str(bare), str(local))
    return {"url": str(bare), "dir": str(local), "c0": c0, "c1": c1, "pr": pr}


class Workspace:
    def __init__(self, root, children):
        self.dir = root / "workspace"
        self.dir.mkdir()
        git(self.dir, "init", "-q")
        self.children = children
        mods = "".join(f'[submodule "{p}"]\n\tpath = {p}\n\turl = {c["url"]}\n' for p, c in children.items())
        (self.dir / ".gitmodules").write_text(mods)
        (self.dir / "README.md").write_text("ws\n")
        git(self.dir, "add", ".gitmodules", "README.md")

    def point(self, path, sha):
        git(self.dir, "update-index", "--add", "--cacheinfo", f"160000,{sha},{path}")

    def commit(self, msg):
        git(self.dir, "commit", "-qm", msg)
        return git(self.dir, "rev-parse", "HEAD")


def marker(head, outcome="merge-ready", trusted=True, prefix=""):
    important = 0 if outcome == "merge-ready" else 1
    body = (f"{prefix}<!-- factory-review:step=review run=r1 iter=1 status=completed outcome={outcome} "
            f"findings={important} important={important} nits=0 head={head} -->\n\n## Verdict\n")
    return {"body": body, "trusted": trusted}


def entry(path, merged_sha, last_head, verdicts, url=CHILD_MR, repo_dir=None):
    e = {"url": url, "submodule_path": path, "state": "merged", "merged_sha": merged_sha,
         "last_head": last_head, "verdicts": verdicts}
    if repo_dir:
        e["repo_dir"] = repo_dir
    return e


@pytest.fixture
def one(tmp_path):
    """Workspace with one child at c0 (base); the test decides the head."""
    child = make_child(tmp_path, "child")
    ws = Workspace(tmp_path, {"child": child})
    ws.point("child", child["c0"])
    base = ws.commit("base")
    return ws, child, base


def run(cmd, payload, tmp_path, *extra):
    p = tmp_path / "payload.json"
    p.write_text(json.dumps(payload))
    r = subprocess.run(cmd + [str(p), *extra], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


def payload(ws, base, head, children, **kw):
    mission = {"children": children}
    mission.update(kw)
    return {"workspace_dir": str(ws.dir), "base": base, "head": head, "mission": mission}


def failed_checks(out):
    return sorted({f["check"] for f in out["findings"]})


# Confirmation: merged SHA passes
@pytest.mark.parametrize("cmd", TWINS)
def test_merged_sha_passes(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])], repo_dir=c["dir"])]), tmp_path)
    assert out["mode"] == "mechanical"
    assert out["outcome"] == "merge-ready", out["findings"]
    assert out["findings"] == []
    assert out["merge_risk"] == "low"
    assert out["rows"] == [{"path": "child", "old": c["c0"], "new": c["c1"], "mr": CHILD_MR,
                            "verdict": "merge-ready @ " + c["pr"][:12], "result": "pass"}]


# Confirmation: PR-head SHA after squash fails (check 1, and check 2: not the merged_sha)
@pytest.mark.parametrize("cmd", TWINS)
def test_pr_head_after_squash_fails(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["pr"])
    head = ws.commit("bump to pr head")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])], repo_dir=c["dir"])]), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    assert 1 in failed_checks(out) and 2 in failed_checks(out)
    assert out["merge_risk"] == "high"


# Confirmation: extra moved path fails
@pytest.mark.parametrize("cmd", TWINS)
def test_extra_moved_path_fails(cmd, tmp_path):
    a, b = make_child(tmp_path, "a"), make_child(tmp_path, "b")
    ws = Workspace(tmp_path, {"a": a, "b": b})
    ws.point("a", a["c0"]); ws.point("b", b["c0"])
    base = ws.commit("base")
    ws.point("a", a["c1"]); ws.point("b", b["c1"])
    head = ws.commit("bump both")
    out = run(cmd, payload(ws, base, head, [entry("a", a["c1"], a["pr"], [marker(a["pr"])], repo_dir=a["dir"])]), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    assert failed_checks(out) == [2]
    assert any(f["path"] == "b" for f in out["findings"])


# Confirmation: missing moved path fails
@pytest.mark.parametrize("cmd", TWINS)
def test_missing_moved_path_fails(cmd, tmp_path):
    a, b = make_child(tmp_path, "a"), make_child(tmp_path, "b")
    ws = Workspace(tmp_path, {"a": a, "b": b})
    ws.point("a", a["c0"]); ws.point("b", b["c0"])
    base = ws.commit("base")
    ws.point("a", a["c1"])
    head = ws.commit("bump a only")
    children = [entry("a", a["c1"], a["pr"], [marker(a["pr"])], repo_dir=a["dir"]),
                entry("b", b["c1"], b["pr"], [marker(b["pr"])], url=OTHER_MR, repo_dir=b["dir"])]
    out = run(cmd, payload(ws, base, head, children), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    assert failed_checks(out) == [2]
    assert any(f["path"] == "b" for f in out["findings"])


# Confirmation: backwards move fails
@pytest.mark.parametrize("cmd", TWINS)
def test_backwards_move_fails(cmd, tmp_path):
    c = make_child(tmp_path, "child")
    ws = Workspace(tmp_path, {"child": c})
    ws.point("child", c["c1"])
    base = ws.commit("base at c1")
    ws.point("child", c["c0"])
    head = ws.commit("move back")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c0"], c["c0"], [marker(c["c0"])], repo_dir=c["dir"])]), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    assert failed_checks(out) == [3]


# Confirmation: a non-gitlink file → not a pointer bump, full review
@pytest.mark.parametrize("cmd", TWINS)
def test_non_gitlink_file_routes_to_full_review(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    (ws.dir / "README.md").write_text("rider\n")
    git(ws.dir, "add", "README.md")
    head = ws.commit("bump + rider")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])], repo_dir=c["dir"])]), tmp_path)
    assert out["mode"] == "full-review"
    assert "README.md" in out["reason"]
    assert out["outcome"] is None


# Rule 4: .gitmodules changes only when the issue allows it, then flagged for human eyes
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("allowed", [False, True])
def test_gitmodules_change(cmd, one, tmp_path, allowed):
    ws, c, base = one
    ws.point("child", c["c1"])
    (ws.dir / ".gitmodules").write_text((ws.dir / ".gitmodules").read_text() + "\tbranch = main\n")
    git(ws.dir, "add", ".gitmodules")
    head = ws.commit("bump + branch")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])], repo_dir=c["dir"])],
                           gitmodules_change_allowed=allowed), tmp_path)
    assert out["mode"] == "mechanical"
    if allowed:
        assert out["outcome"] == "merge-ready"
        assert any(".gitmodules" in n for n in out["notes"])
    else:
        assert failed_checks(out) == [4]


# Confirmation: missing child verdict fails, and the finding names the fix
@pytest.mark.parametrize("cmd", TWINS)
def test_missing_child_verdict_fails(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [], repo_dir=c["dir"])]), tmp_path)
    assert failed_checks(out) == [5]
    assert f"/factory-review --pr {CHILD_MR} --head {c['c1']}" in out["findings"][0]["fix"]


# Confirmation: merge-ready audit verdict on the merged commit passes
@pytest.mark.parametrize("cmd", TWINS)
def test_merge_ready_audit_verdict_passes(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["c1"])], repo_dir=c["dir"])]), tmp_path)
    assert out["outcome"] == "merge-ready", out["findings"]


# Confirmation: not-merge-ready audit verdict fails (the newest verdict for the child wins)
@pytest.mark.parametrize("cmd", TWINS)
def test_not_merge_ready_audit_verdict_fails(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    verdicts = [marker(c["pr"]), marker(c["c1"], outcome="not-merge-ready")]
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], verdicts, repo_dir=c["dir"])]), tmp_path)
    assert failed_checks(out) == [5]


# A verdict on some other head does not count
@pytest.mark.parametrize("cmd", TWINS)
def test_verdict_on_another_head_does_not_count(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["c0"])], repo_dir=c["dir"])]), tmp_path)
    assert failed_checks(out) == [5]


# Hand-opened bump with no mr_urls marker (adlc-workspace#36, !187): full review plus a note
@pytest.mark.parametrize("cmd", TWINS)
def test_no_mission_record_falls_back_to_full_review(cmd, one, tmp_path):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump by hand")
    p = {"workspace_dir": str(ws.dir), "base": base, "head": head, "mission": None}
    out = run(cmd, p, tmp_path)
    assert out["mode"] == "full-review"
    assert "mr_urls" in out["reason"]


# The --body-file verdict is ready for post-verdict.sh: it passes the schema lint
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("good", [True, False])
def test_body_file_passes_verdict_lint(cmd, one, tmp_path, good):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    verdicts = [marker(c["pr"])] if good else []
    body = tmp_path / "verdict.md"
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], verdicts, repo_dir=c["dir"])]), tmp_path,
              "--body-file", str(body), "--iter", "1")
    text = body.read_text()
    first = text.lstrip().splitlines()[0]
    assert first.startswith("<!-- factory-review:step=review ") and f"head={head}" in first
    assert f"outcome={out['outcome']}" in first
    assert "| child |" in text
    assert ("**Merge risk: low**" in text) == good
    r = subprocess.run(["bash", str(LINT), "lint", str(body)], capture_output=True, text=True,
                       env={"PATH": __import__("os").environ["PATH"], "ADLC_RUN_ID": ""})
    assert r.returncode == 0, r.stdout + r.stderr


# Security: a marker anyone typed into a comment does not count (fail closed)
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("spoof", ["untrusted", "not-first-line", "short-head", "plain-string"])
def test_spoofed_child_verdict_does_not_count(cmd, one, tmp_path, spoof):
    ws, c, base = one
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    v = {"untrusted": marker(c["pr"], trusted=False),
         "not-first-line": marker(c["pr"], prefix="looks good\n"),
         "short-head": marker(c["pr"][:12]),
         "plain-string": marker(c["pr"])["body"]}[spoof]
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [v], repo_dir=c["dir"])]), tmp_path)
    assert failed_checks(out) == [5]


# Security: .gitmodules "ignore = all" (or diff.ignoreSubmodules) cannot hide a moved pointer
@pytest.mark.parametrize("cmd", TWINS)
def test_ignore_all_submodule_is_still_seen(cmd, tmp_path):
    a, b = make_child(tmp_path, "a"), make_child(tmp_path, "b")
    ws = Workspace(tmp_path, {"a": a, "b": b})
    (ws.dir / ".gitmodules").write_text((ws.dir / ".gitmodules").read_text() + '[submodule "b"]\n\tignore = all\n')
    git(ws.dir, "add", ".gitmodules")
    ws.point("a", a["c0"]); ws.point("b", b["c0"])
    base = ws.commit("base")
    git(ws.dir, "config", "diff.ignoreSubmodules", "all")
    ws.point("a", a["c1"]); ws.point("b", b["c1"])
    # Under diff.ignoreSubmodules=all some git versions count the staged gitlink moves
    # as ignored, so `git commit` exits 1 with "nothing to commit" (message on stdout,
    # stderr empty). Commit with a one-shot override; the hostile repo config stays in
    # place for the script run below, and diff-tree --ignore-submodules=none still sees b.
    git(ws.dir, "-c", "diff.ignoreSubmodules=none", "commit", "-qm", "bump a, sneak b")
    head = git(ws.dir, "rev-parse", "HEAD")
    out = run(cmd, payload(ws, base, head, [entry("a", a["c1"], a["pr"], [marker(a["pr"])], repo_dir=a["dir"])]), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    assert any(f["check"] == 2 and f["path"] == "b" for f in out["findings"])


# Security: the child is never cloned from a URL that is not the child MR's project
@pytest.mark.parametrize("cmd", TWINS)
def test_clone_url_must_match_the_child_mr(cmd, one, tmp_path):
    ws, c, base = one          # .gitmodules names a local path, the MR is on github.com
    ws.point("child", c["c1"])
    head = ws.commit("bump")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])])]), tmp_path)
    assert out["outcome"] == "not-merge-ready"
    f1 = [f for f in out["findings"] if f["check"] == 1]
    assert f1 and "not a plain https or ssh" in f1[0]["message"]


def set_child_url(ws, url):
    (ws.dir / ".gitmodules").write_text(f'[submodule "child"]\n\tpath = child\n\turl = {url}\n')
    git(ws.dir, "add", ".gitmodules")


@pytest.fixture
def remote_url(tmp_path):
    """A one-child workspace whose base .gitmodules is set by the test; head moves the pointer."""
    def make(url, origin=None):
        c = make_child(tmp_path, "child")
        ws = Workspace(tmp_path, {"child": c})
        set_child_url(ws, url)
        if origin:
            git(ws.dir, "remote", "add", "origin", origin)
        ws.point("child", c["c0"])
        base = ws.commit("base")
        ws.point("child", c["c1"])
        head = ws.commit("bump")
        return ws, c, base, head
    return make


# Security: credentials in a submodule URL never reach a finding (the raw URL is never printed)
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("url", ["https://bot:s3cr3t-token@evil.example/o/child.git",
                                 "https://bot:p@ss-s3cr3t@evil.example/o/child.git",
                                 "https:bot:s3cr3t@evil.example/o/child.git"])
def test_url_credentials_are_not_printed(cmd, remote_url, tmp_path, url):
    ws, c, base, head = remote_url(url)
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])])]), tmp_path)
    assert failed_checks(out)[0] == 1
    assert "s3cr3t" not in json.dumps(out)


# Security: a clone URL that a second parser could read differently is refused
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("url", ["https://github.com/o/child/../evil.git", "https://github.com/o/%2e%2e/evil.git",
                                 "https://github.com/o/child.git?x=1", "https://github.com/o/child/-/x.git",
                                 "file:///tmp/o/child.git", "https://github.com:8443/o/child.git",
                                 "ssh://git@github.com:2222/o/child.git", "https://github.com/o//child.git",
                                 "https://github.com/o/child.git\tx"])
def test_ambiguous_clone_url_is_refused(cmd, remote_url, tmp_path, url):
    ws, c, base, head = remote_url(url)
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])])]), tmp_path)
    assert 1 in failed_checks(out)


# A relative submodule URL resolves against the workspace origin the way git does
@pytest.mark.parametrize("cmd", TWINS)
def test_relative_url_resolves_against_origin(cmd, remote_url, tmp_path):
    ws, c, base, head = remote_url("../other.git", origin="https://github.com/o/ws.git")
    out = run(cmd, payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])])]), tmp_path)
    msg = [f for f in out["findings"] if f["check"] == 1][0]["message"]
    assert "names github.com/o/other, not the child MR project (github.com/o/child)" in msg


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("bad", ["not json", "[]", '{"workspace_dir": "/nope", "base": "x", "head": "y"}'])
def test_invalid_payload_exits_2(cmd, tmp_path, bad):
    p = tmp_path / "bad.json"
    p.write_text(bad)
    r = subprocess.run(cmd + [str(p)], capture_output=True, text=True)
    assert r.returncode == 2
    assert r.stderr.startswith("check-pointer-bump:")


def test_twins_run_the_same_check_text():
    js_sh = BASH.read_text().split("CHECK_JS='\n", 1)[1].split("\n'\n", 1)[0]
    js_ps = PWSH.read_text().split("$checkJs = @'\n", 1)[1].split("\n'@", 1)[0]
    assert js_sh == js_ps


# A matching https or scp URL passes validation and reaches the clone, which uses the
# rebuilt canonical URL. A dead proxy keeps the test offline: the clone fails fast.
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("url", ["https://github.com/o/child.git", "https://github.com/O/child",
                                 "git@github.com:o/child.git"])
def test_matching_url_reaches_the_clone(cmd, remote_url, tmp_path, url):
    import os
    ws, c, base, head = remote_url(url)
    p = tmp_path / "payload.json"
    p.write_text(json.dumps(payload(ws, base, head, [entry("child", c["c1"], c["pr"], [marker(c["pr"])])])))
    env = dict(os.environ, https_proxy="http://127.0.0.1:9", HTTPS_PROXY="http://127.0.0.1:9",
               GIT_SSH_COMMAND="false", GIT_TERMINAL_PROMPT="0")
    r = subprocess.run(cmd + [str(p)], capture_output=True, text=True, env=env, timeout=60)
    assert r.returncode == 0, r.stderr
    msg = [f for f in json.loads(r.stdout)["findings"] if f["check"] == 1][0]["message"]
    assert "cannot clone github.com/o/child" in msg
