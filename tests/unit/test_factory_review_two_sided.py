"""Two-sided check validation (AC1-AC3): witness + breakage records exist and the meta-check names gaps.

TDD RED step: nothing in `mutants/`, no two-sided report script, and no
witness/breakage wiring exists yet, so every assertion below FAILS until the
harness lands. The observed checks are frozen by the verdict contract (the
harness observes, it never alters marker grammar) and the report names the
non-retrofitted rest as unverified (the ADR's "rest reported as unverified"
clause), never claims them.
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).parent.parent.parent
REVIEW = ROOT / "skills/factory/factory-review"
MUTANTS_DIR = REVIEW / "mutants"
REPORT_BASH = REVIEW / "scripts/bash/two-sided-report.sh"
REPORT_PWSH = REVIEW / "scripts/powershell/two-sided-report.ps1"
WORKFLOW = ROOT / ".github/workflows/two-sided-report.yml"

GOLDSET = ROOT / "evals/promptfoo/goldset.json"

FIRST_SET = [
    "check-verdict-head",
    "merge-risk",
    "merge-risk-twin",
    "verdict-schema",
    "verdict-schema-twin",
    "merge-risk-band-line",
]


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def test_mutants_dir_exists_with_breakage_records():
    """AC1: one breakage record per check in the first retrofitted set."""
    assert MUTANTS_DIR.is_dir(), f"missing mutants dir: {MUTANTS_DIR}"
    text = "\n".join(p.read_text(encoding="utf-8") for p in MUTANTS_DIR.iterdir() if p.is_file())
    for check in FIRST_SET:
        assert check in text, f"no breakage record names check {check!r}"


def test_mutant_records_carry_path_line_old_new_and_trigger():
    """AC1: each breakage record pins path-from-root, line, old->new, triggering input."""
    assert MUTANTS_DIR.is_dir(), f"missing mutants dir: {MUTANTS_DIR}"
    files = [p for p in MUTANTS_DIR.iterdir() if p.is_file()]
    assert files, "mutants dir holds no records"
    needed = ("path", "line", "old", "new", "trigger")
    for path in files:
        text = path.read_text(encoding="utf-8").lower()
        for token in needed:
            assert token in text, f"{path.name}: breakage record missing {token!r}"


def test_witness_scenarios_exist_in_goldset():
    """AC1: every check in the set has a named firing scenario in the goldset."""
    goldset_text = GOLDSET.read_text(encoding="utf-8").lower()
    import json
    scenarios = " ".join(c.get("scenario", "") for c in json.loads(GOLDSET.read_text(encoding="utf-8")).get("cases", [])).lower()
    witness_aliases = {
        "check-verdict-head": ("check-verdict-head",),
        "merge-risk": ("merge-risk witness",),
        "merge-risk-twin": ("merge-risk-twin",),
        "verdict-schema": ("verdict-schema witness",),
        "verdict-schema-twin": ("verdict-schema-twin",),
        "merge-risk-band-line": ("merge-risk-band-line",),
    }
    for check in FIRST_SET:
        aliases = witness_aliases.get(check, (check,))
        assert any(a in scenarios for a in aliases), f"no witness scenario names {check!r}"


def test_two_sided_report_script_exists_with_twins():
    """AC6 support: the meta-check report script exists as bash + powershell twins."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    assert REPORT_PWSH.exists(), f"missing report twin: {REPORT_PWSH}"


def test_two_sided_report_names_unreached_checks_and_unfired_mutants():
    """AC2/AC3: seeded vacuous and witness-less drills surface in the report output."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--drill", "vacuous-seed"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "vacuous" in result.stdout.lower(), "report never names the seeded vacuous check"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--drill", "unreached-check"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "unreached" in result.stdout.lower() or "no witness" in result.stdout.lower(), \
        "report never names the witness-less check"


def test_two_sided_report_names_rest_as_unverified():
    """ADR clause: checks outside the set are named as unverified, never claimed."""
    assert REPORT_BASH.exists(), f"missing report script: {REPORT_BASH}"
    result = subprocess.run(
        ["bash", str(REPORT_BASH), "--report"],
        capture_output=True, text=True, timeout=60,
    )
    assert result.returncode == 0, result.stderr
    assert "unverified" in result.stdout.lower(), "report never names the non-retrofitted rest"


def test_two_sided_workflow_exists_and_is_advisory():
    """AC6: per-policy-PR trigger exists; advisory only (never a required check)."""
    assert WORKFLOW.exists(), f"missing workflow: {WORKFLOW}"
    text = _read(WORKFLOW)
    assert "pull_request" in text, "workflow never triggers per policy PR"
    assert "advisory" in text.lower(), "workflow must declare its advisory posture"


def test_two_sided_workflow_posts_one_comment():
    """AC6 one-comment rule: the workflow carries one advisory marker, updated not duplicated."""
    assert WORKFLOW.exists(), f"missing workflow: {WORKFLOW}"
    text = _read(WORKFLOW)
    assert "factory-review:two-sided-report" in text, "workflow carries no one-comment marker"


# --- The posting step (adlc-workspace#393) ---------------------------------
#
# These tests run the workflow's own shell, taken from the YAML, against a fake
# `gh` that keeps the PR's comments in a file. Searching the YAML for words
# would pass on a step that posts nothing.

MARKER = "<!-- factory-review:two-sided-report -->"
BOT = "github-actions[bot]"
REPO = "tikalk/adlc-team-skills"

FAKE_GH = '''#!{python}
import json, os, subprocess, sys
from pathlib import Path

state = Path(os.environ["FAKE_GH_STATE"])
db = json.loads(state.read_text())
args = sys.argv[1:]
db["calls"].append(args)
state.write_text(json.dumps(db))
assert args.pop(0) == "api", "only `gh api` is faked"
method, jq, body, path, paginate = "GET", None, None, None, False
while args:
    a = args.pop(0)
    if a in ("-X", "--method"):
        method = args.pop(0)
    elif a == "--jq":
        jq = args.pop(0)
    elif a in ("-F", "--field"):
        key, value = args.pop(0).split("=", 1)
        assert key == "body" and value.startswith("@"), (key, value)
        body = Path(value[1:]).read_text()
    elif a == "--paginate":
        paginate = True
    elif a == "--silent":
        pass
    else:
        assert path is None and not a.startswith("-"), a
        path = a
if method != "GET" and db["write_error"]:
    sys.exit(print(db["write_error"], file=sys.stderr) or 1)
base = "repos/{repo}/issues"
if method == "GET":
    assert path.split("?")[0] == base + "/7/comments", path
    rows = db["comments"]
    pages = [rows[i:i + 100] for i in range(0, len(rows), 100)] or [[]]
    for page in pages if paginate else pages[:1]:
        subprocess.run(["jq", "-r", jq], input=json.dumps(page), text=True, check=True)
elif method == "POST":
    assert path == base + "/7/comments", path
    new = 1 + max([c["id"] for c in db["comments"]] or [0])
    db["comments"].append(dict(id=new, user=dict(login="{bot}"), body=body))
else:
    assert method == "PATCH", method
    hit = [c for c in db["comments"] if path == base + "/comments/%d" % c["id"]]
    assert hit, path
    hit[0]["body"] = body
state.write_text(json.dumps(db))
'''


def _workflow() -> dict:
    return yaml.safe_load(_read(WORKFLOW))


def _posting_step() -> dict:
    steps = _workflow()["jobs"]["two-sided"]["steps"]
    found = [s for s in steps if "gh api" in s.get("run", "")]
    assert len(found) == 1, "expected exactly one step that talks to the GitHub API"
    return found[0]


class _Pr:
    """A PR (number 7) whose comments the posting step reads and writes."""

    def __init__(self, tmp_path: Path):
        self.tmp = tmp_path
        self.state = tmp_path / "gh.json"
        self.report = tmp_path / "report.md"
        self.report.write_text("## Two-sided check-validation report\n\nfirst\n", encoding="utf-8")
        bin_dir = tmp_path / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        source = FAKE_GH.replace("{python}", sys.executable)
        gh.write_text(source.replace("{repo}", REPO).replace("{bot}", BOT), encoding="utf-8")
        gh.chmod(0o755)
        self.save([])

    def save(self, comments, write_error=None):
        self.state.write_text(
            json.dumps({"comments": comments, "calls": [], "write_error": write_error}),
            encoding="utf-8",
        )

    @property
    def db(self) -> dict:
        return json.loads(self.state.read_text(encoding="utf-8"))

    def bodies(self) -> list:
        return [c["body"] for c in self.db["comments"]]

    def run(self, event="pull_request", head_repo=REPO, sha="a" * 40):
        env = {
            "PATH": f"{self.tmp / 'bin'}{os.pathsep}{os.environ['PATH']}",
            "FAKE_GH_STATE": str(self.state),
            "RUNNER_TEMP": str(self.tmp),
            "GITHUB_REPOSITORY": REPO,
            "GITHUB_EVENT_NAME": event,
            "GH_TOKEN": "unused",
            "PR_NUMBER": "7",
            "HEAD_REPO": head_repo,
            "HEAD_SHA": sha,
        }
        # The same options Actions uses for `shell: bash`.
        return subprocess.run(
            ["bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", _posting_step()["run"]],
            capture_output=True, text=True, timeout=60, env=env,
        )


@pytest.fixture
def pr(tmp_path):
    if not (shutil.which("bash") and shutil.which("jq")):
        pytest.skip("needs bash and jq")
    return _Pr(tmp_path)


def test_posting_creates_one_marked_comment_with_the_report(pr):
    result = pr.run()
    assert result.returncode == 0, result.stderr
    assert len(pr.bodies()) == 1
    body = pr.bodies()[0]
    assert body.startswith(MARKER)
    assert pr.report.read_text(encoding="utf-8").strip() in body
    assert "a" * 40 in body, "the comment never says which commit it reports on"


def test_second_run_updates_the_same_comment(pr):
    assert pr.run().returncode == 0
    pr.report.write_text("## Two-sided check-validation report\n\nsecond\n", encoding="utf-8")
    result = pr.run(sha="b" * 40)
    assert result.returncode == 0, result.stderr
    assert len(pr.bodies()) == 1, "a second run added another comment"
    assert "second" in pr.bodies()[0] and "first" not in pr.bodies()[0]


def test_own_comment_is_found_past_the_first_page(pr):
    chat = [{"id": i, "user": {"login": "someone"}, "body": "hi"} for i in range(1, 131)]
    pr.save(chat + [{"id": 131, "user": {"login": BOT}, "body": f"{MARKER}\nold"}])
    assert pr.run().returncode == 0
    assert len(pr.bodies()) == 131
    assert "first" in pr.bodies()[130]


def test_comments_that_only_mention_the_marker_are_left_alone(pr):
    others = [
        {"id": 1, "user": {"login": "someone"}, "body": f"{MARKER}\npasted by a person"},
        {"id": 2, "user": {"login": BOT}, "body": f"another job quoting {MARKER}"},
    ]
    pr.save(others)
    assert pr.run().returncode == 0
    assert pr.db["comments"][:2] == others
    assert len(pr.bodies()) == 3


@pytest.mark.parametrize("head_repo", ["someone/adlc-team-skills", ""])
def test_fork_pr_is_skipped_and_logged(pr, head_repo):
    """An empty head repo is a fork that was deleted while its PR stayed open."""
    result = pr.run(head_repo=head_repo)
    assert result.returncode == 0, result.stderr
    assert "skipped" in result.stdout and "fork" in result.stdout
    assert pr.db["calls"] == [], "a fork PR must not reach the API"


def test_comment_event_never_posts(pr):
    """It checks out the default branch, so its report isn't the PR's."""
    result = pr.run(event="issue_comment", head_repo="")
    assert result.returncode == 0, result.stderr
    assert "skipped" in result.stdout and "default branch" in result.stdout
    assert pr.db["calls"] == []


def test_read_only_token_is_skipped_and_logged(pr):
    pr.save([], write_error="gh: Resource not accessible by integration (HTTP 403)")
    result = pr.run()
    assert result.returncode == 0, result.stderr
    assert "skipped" in result.stdout and "read-only" in result.stdout


def test_other_api_errors_are_not_hidden(pr):
    pr.save([], write_error="gh: Server Error (HTTP 502)")
    result = pr.run()
    assert result.returncode != 0, "a comment that was not posted looks like a success"
    assert "HTTP 502" in result.stderr


def test_write_scope_is_the_smallest_and_on_the_job_only():
    workflow = _workflow()
    assert "write" not in workflow["permissions"].values()
    assert workflow["jobs"]["two-sided"]["permissions"] == {
        "contents": "read",
        "pull-requests": "write",
    }


def test_repo_scripts_never_see_the_write_token():
    steps = _workflow()["jobs"]["two-sided"]["steps"]
    checkout = [s for s in steps if s.get("uses", "").startswith("actions/checkout@")]
    assert [s["with"]["persist-credentials"] for s in checkout] == [False]
    assert "GH_TOKEN" in _posting_step()["env"]
    for step in steps:
        if step != _posting_step():
            assert "token" not in json.dumps(step).lower(), step


def test_pr_code_never_runs_under_pull_request_target():
    # PyYAML reads the bare key `on` as True.
    assert set(_workflow()[True]) == {"pull_request", "pull_request_review", "issue_comment"}


def test_a_comment_cannot_cancel_a_run_that_posts():
    group = _workflow()["concurrency"]["group"]
    assert "github.event_name == 'issue_comment'" in group
