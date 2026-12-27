"""factory-clarify cross-class decision-ledger reconciler (adlc-workspace#33).

Covers: pending-by-class inventory with ages (index files excluded),
record-id selection, empty-drafts no-op, alignment staleness report,
every class step is `type: command` naming the real leaf skill, no file
writes AD.md or PRD.md, factory-mission hand-off names factory-clarify,
and the #210 gate-neutrality contract on the new workflow.yml.

RED gate: FAILS on the pre-implementation tree, PASSES once the skill lands.
"""

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).parent.parent.parent
SKILL = ROOT / "skills/factory/factory-clarify"
SKILL_MD = SKILL / "SKILL.md"
WORKFLOW = SKILL / "workflow.yml"
MISSION_MD = ROOT / "skills/factory/factory-mission/SKILL.md"

INTENT_WORKFLOWS = [
    ROOT / "skills/factory/factory-intent/workflow.yml",
    ROOT / "skills/factory/factory-intent/workflow-product.yml",
    ROOT / "skills/factory/factory-intent/workflow-architecture.yml",
]

LEAF_COMMANDS = {
    "architect-clarify",
    "product-clarify",
    "change-clarify",
    "evals-clarify",
    "team-levelup",
}

CLASS_DIRS = ["adr", "pdr", "cdr", "chdr", "evals"]
# ledger-lib.sh record naming: what each owning leaf skill writes.
PREFIX = {"adr": "ADR-", "pdr": "PDR-", "cdr": "CDR-", "chdr": "ChDR-", "evals": "EVAL-"}
INDEX_FILES = {"adr.md", "cdr.md", "chdr.md", "pdr.md"}


def load_workflow():
    return yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))


def flatten_steps(steps):
    """Yield every step, descending into `if` branches (then/else)."""
    for s in steps or []:
        yield s
        for branch in ("then", "else", "steps"):
            yield from flatten_steps(s.get(branch))


def steps_by_id(doc):
    steps = doc.get("steps") or doc.get("workflow", {}).get("steps", [])
    return {s.get("id"): s for s in flatten_steps(steps)}


def top_steps(doc):
    return doc.get("steps") or doc.get("workflow", {}).get("steps", [])


def write_draft(path, status="proposed", date=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    fm = f"---\nstatus: {status}\n" + (f"date: {date}\n" if date else "") + "---\n"
    path.write_text(fm + "# draft\n", encoding="utf-8")


def run_script(script, *args, cwd=None):
    return subprocess.run(
        ["bash", str(script), *args],
        cwd=str(cwd or ROOT),
        capture_output=True,
        text=True,
    )


# ── AC1: inventory counts pending-by-class, index files excluded ──────────

def test_inventory_script_counts_pending_by_class(tmp_path):
    """inventory.sh on a fixture drafts tree reports known per-class counts
    with per-class age, ignoring index files (adr.md, cdr.md, ...)."""
    inv = SKILL / "scripts/bash/inventory.sh"
    assert inv.exists(), "skills/factory/factory-clarify/scripts/bash/inventory.sh must exist"
    drafts = tmp_path / ".adlc" / "drafts"
    fixture = {"adr": 2, "pdr": 1, "cdr": 3, "chdr": 2, "evals": 1}
    for cls, n in fixture.items():
        d = drafts / cls
        d.mkdir(parents=True)
        for i in range(n):
            (d / f"{PREFIX[cls]}draft-{i}.md").write_text("---\nstatus: proposed\n---\n", encoding="utf-8")
        # Not records: a stray note with no class prefix.
        (d / "notes.md").write_text("---\nstatus: proposed\n---\n", encoding="utf-8")
    for idx in INDEX_FILES:
        cls = idx[:-3]
        (drafts / cls / idx).write_text("---\nstatus: proposed\n---\n# index\n", encoding="utf-8")
    r = run_script(inv, str(drafts))
    assert r.returncode == 0, r.stderr
    for cls, n in fixture.items():
        assert re.search(rf"{cls}[:\s]+{n}\b", r.stdout, re.I), (
            f"{cls} count {n} missing in:\n{r.stdout}"
        )
    assert "age" in r.stdout.lower(), f"inventory must report age:\n{r.stdout}"


# ── AC2: record-id selection ───────────────────────────────────────────────

def test_select_records_filters_to_requested_ids(tmp_path):
    """select-records.sh with explicit IDs emits exactly those records."""
    sel = SKILL / "scripts/bash/select-records.sh"
    assert sel.exists(), "skills/factory/factory-clarify/scripts/bash/select-records.sh must exist"
    drafts = tmp_path / ".adlc" / "drafts"
    for cls in ("adr", "cdr"):
        d = drafts / cls
        d.mkdir(parents=True)
        for i in range(3):
            (d / f"{PREFIX[cls]}{i}.md").write_text("---\nstatus: proposed\n---\n", encoding="utf-8")
    r = run_script(sel, str(drafts), "ADR-0", "CDR-2")
    assert r.returncode == 0, r.stderr
    assert "ADR-0" in r.stdout and "CDR-2" in r.stdout
    assert "ADR-1" not in r.stdout and "CDR-0" not in r.stdout, (
        f"unselected records leaked:\n{r.stdout}"
    )


# ── AC3: empty drafts → no-op ──────────────────────────────────────────────

def test_empty_drafts_is_noop(tmp_path):
    """Empty drafts dir → exit 0, no gate opened (no records emitted)."""
    inv = SKILL / "scripts/bash/inventory.sh"
    assert inv.exists(), "inventory.sh must exist"
    drafts = tmp_path / ".adlc" / "drafts"
    drafts.mkdir(parents=True)
    r = run_script(inv, str(drafts))
    assert r.returncode == 0, r.stderr
    assert "0" in r.stdout, f"empty inventory must report zero:\n{r.stdout}"
    assert "gate" not in r.stdout.lower().replace("no gate", "NOGATE"), (
        f"empty inventory must open no gate:\n{r.stdout}"
    )


# ── AC4: alignment report names the refresh ────────────────────────────────

def test_alignment_report_names_refresh(tmp_path):
    """An accepted ADR newer than AD.md → report names the factory-intent
    architecture-lane refresh; same for PDR → PRD."""
    rep = SKILL / "scripts/bash/alignment-report.sh"
    assert rep.exists(), "skills/factory/factory-clarify/scripts/bash/alignment-report.sh must exist"
    # The compiled documents live where factory-intent writes them.
    ad = tmp_path / "docs" / "adlc" / "architect" / "AD.md"
    prd = tmp_path / "docs" / "adlc" / "product" / "PRD.md"
    ad.parent.mkdir(parents=True)
    prd.parent.mkdir(parents=True)
    ad.write_text("# AD\n", encoding="utf-8")
    prd.write_text("# PRD\n", encoding="utf-8")
    old = 1_700_000_000
    os.utime(ad, (old, old))
    os.utime(prd, (old, old))
    mem = tmp_path / "docs" / "adlc" / "memory"
    (mem / "adr").mkdir(parents=True)
    (mem / "pdr").mkdir(parents=True)
    write_draft(mem / "adr" / "ADR-new.md", "accepted")
    write_draft(mem / "pdr" / "PDR-new.md", "accepted")
    r = run_script(rep, str(tmp_path))
    assert r.returncode == 0, r.stderr
    assert "factory-intent" in r.stdout, f"must name factory-intent:\n{r.stdout}"
    assert "workflow-architecture.yml" in r.stdout, f"ADR→AD lane missing:\n{r.stdout}"
    assert "workflow-product.yml" in r.stdout, f"PDR→PRD lane missing:\n{r.stdout}"
    assert "AD.md stale" in r.stdout and "PRD.md stale" in r.stdout, (
        f"newer accepted records must mark both documents stale:\n{r.stdout}"
    )
    assert "missing" not in r.stdout, f"compiled docs exist; none is missing:\n{r.stdout}"


def test_alignment_report_fresh_when_docs_newer(tmp_path):
    """Compiled docs newer than every accepted record → reported fresh."""
    rep = SKILL / "scripts/bash/alignment-report.sh"
    mem = tmp_path / "docs" / "adlc" / "memory"
    (mem / "adr").mkdir(parents=True)
    rec = mem / "adr" / "ADR-old.md"
    write_draft(rec, "accepted")
    os.utime(rec, (1_700_000_000, 1_700_000_000))
    ad = tmp_path / "docs" / "adlc" / "architect" / "AD.md"
    ad.parent.mkdir(parents=True)
    ad.write_text("# AD\n", encoding="utf-8")
    r = run_script(rep, str(tmp_path))
    assert r.returncode == 0, r.stderr
    assert "adr: AD.md fresh" in r.stdout, r.stdout


# ── AC5: every class step is type: command naming the real leaf ────────────

def test_every_class_step_is_command_naming_leaf_skill():
    """Each of the five leaf skills appears as a `type: command` step."""
    assert WORKFLOW.exists(), "skills/factory/factory-clarify/workflow.yml must exist"
    doc = load_workflow()
    steps = steps_by_id(doc)
    commands = {str(s.get("command", "")) for s in steps.values()
                if s.get("type") == "command"}
    for leaf in LEAF_COMMANDS:
        assert leaf in commands, (
            f"{leaf} must be a type: command step; have {sorted(commands)}"
        )


# ── AC6: no writes to AD.md or PRD.md ─────────────────────────────────────

def test_no_skill_file_writes_ad_or_prd():
    """No file under the skill writes AD.md or PRD.md (report only)."""
    assert SKILL.exists(), "skills/factory/factory-clarify/ must exist"
    offenders = []
    for p in SKILL.rglob("*"):
        if not p.is_file():
            continue
        try:
            text = p.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        for target in ("AD.md", "PRD.md"):
            for m in re.finditer(rf"\b{re.escape(target)}\b", text):
                line_start = text.rfind("\n", 0, m.start()) + 1
                line = text[line_start:text.find("\n", m.end())]
                if re.search(r"\bnever\b", line, re.I):
                    continue
                if re.search(r"(>|tee\b|\bcat\s*>|\bwrites?\b|\bgenerat\w*\b|\bcreat\w*\b|\bsav\w*\b|\bupdat\w*\b|\brecompil\w*\b|\bpublish\w*\b)", line, re.I):
                    offenders.append(f"{p.relative_to(ROOT)}: ...{line.strip()}...")
    assert not offenders, "files that write AD.md/PRD.md:\n" + "\n".join(offenders)


# ── AC7: factory-mission hand-off names factory-clarify ────────────────────

def test_mission_handoff_names_factory_clarify_for_supervised():
    """factory-mission local-session DECISION_RECORDS_CAPTURE_NEEDED hand-off
    names factory-clarify for interactive/supervised dispatch."""
    assert MISSION_MD.exists(), "factory-mission SKILL.md must exist"
    text = MISSION_MD.read_text(encoding="utf-8")
    assert "factory-clarify" in text, "mission hand-off must name factory-clarify"
    idx = text.find("factory-clarify")
    window = text[max(0, idx - 1500):idx + 500]
    assert "interactive" in window or "supervised" in window, (
        "factory-clarify mention must be scoped to interactive/supervised dispatch"
    )


# ── AC8: #210 gate-neutrality on the new workflow ─────────────────────────

def test_context_gate_messages_are_neutral():
    """Same contract as factory-intent (adlc-team-skills#210): gate messages
    ask a question and state no facts."""
    assert WORKFLOW.exists(), "skills/factory/factory-clarify/workflow.yml must exist"
    doc = load_workflow()
    gates = [s for s in steps_by_id(doc).values()
             if s.get("type") == "gate" and s.get("context")]
    assert gates, "factory-clarify workflow.yml must have a context gate"
    for g in gates:
        msg = str(g.get("message", ""))
        first = next((l for l in msg.splitlines() if l.strip()), "")
        assert not re.search(r"\b(drafted|clarified|changed|new)\b", msg, re.I), (
            f"{g.get('id')}: message claims a change: {msg!r}"
        )
        assert first.rstrip().endswith("?"), (
            f"{g.get('id')}: Slack title line must be the question: {first!r}"
        )


def test_gate_globs_are_scope_pinned():
    """One context gate per class, each pinned to its own drafts glob."""
    assert WORKFLOW.exists(), "skills/factory/factory-clarify/workflow.yml must exist"
    doc = load_workflow()
    gates = [s for s in steps_by_id(doc).values()
             if s.get("type") == "gate" and s.get("context")]
    assert len(gates) >= 5, f"need >=5 class gates, found {len(gates)}"
    joined = " ".join(" ".join(g.get("context", {}).get("records", [])) for g in gates)
    for cls in CLASS_DIRS:
        assert cls in joined.lower(), f"no gate covers class {cls}"


# ── Review findings on PR #218 ─────────────────────────────────────────────

def run_inventory(drafts, *ids, env_ids=None, tmp_path=None):
    out = tmp_path / "step-output.json"
    env = dict(os.environ, ADLC_STEP_OUTPUT=str(out))
    env.pop("RECORD_IDS", None)
    if env_ids is not None:
        env["RECORD_IDS"] = env_ids
    r = subprocess.run(
        ["bash", str(SKILL / "scripts/bash/inventory.sh"), str(drafts), *ids],
        capture_output=True, text=True, env=env,
    )
    assert r.returncode == 0, r.stderr
    data = json.loads(out.read_text(encoding="utf-8"))
    assert all(isinstance(v, str) for v in data.values()), (
        f"the engine drops step output with non-string values: {data}"
    )
    return r, data


def test_inventory_counts_only_unruled_drafts(tmp_path):
    """Accepted drafts wait for promotion, not clarify: not pending."""
    drafts = tmp_path / ".adlc" / "drafts"
    write_draft(drafts / "adr" / "ADR-pending.md", "proposed")
    write_draft(drafts / "adr" / "ADR-done.md", "accepted")
    write_draft(drafts / "adr" / "ADR-nostatus.md", "")
    write_draft(drafts / "cdr" / "CDR-draft.md", "draft")
    write_draft(drafts / "cdr" / "CDR-done.md", "accepted")
    # CDR: team-boot's pending-unless-decided rule — no status still owes
    # /team-levelup. ADR/PDR/ChDR/Eval: no status is not pending.
    write_draft(drafts / "cdr" / "CDR-nostatus.md", "")
    _, data = run_inventory(drafts, tmp_path=tmp_path)
    assert data["adr"] == "1" and data["adr_ids"] == "ADR-pending", data
    assert data["cdr"] == "2" and data["cdr_ids"] == "CDR-draft CDR-nostatus", data
    assert data["total"] == "3", data


def test_inventory_record_ids_select_exactly(tmp_path):
    """`record_ids` (via RECORD_IDS, as the workflow passes it) narrows the
    per-class counts and ids to exactly the requested records."""
    drafts = tmp_path / ".adlc" / "drafts"
    for i in range(3):
        write_draft(drafts / "adr" / f"ADR-{i}.md")
        write_draft(drafts / "cdr" / f"CDR-{i}.md")
    write_draft(drafts / "pdr" / "PDR-0.md")
    _, data = run_inventory(drafts, env_ids="ADR-1, CDR-2", tmp_path=tmp_path)
    assert data["adr"] == "1" and data["adr_ids"] == "ADR-1", data
    assert data["cdr"] == "1" and data["cdr_ids"] == "CDR-2", data
    assert data["pdr"] == "0" and data["total"] == "2", data


def test_inventory_age_uses_frontmatter_date(tmp_path):
    """Age comes from the draft's `date:` (a checkout resets mtimes)."""
    drafts = tmp_path / ".adlc" / "drafts"
    write_draft(drafts / "adr" / "ADR-old.md", date="2020-01-01")
    r, _ = run_inventory(drafts, tmp_path=tmp_path)
    m = re.search(r"adr: 1 \(oldest pending age: (\d+)d", r.stdout)
    assert m and int(m.group(1)) > 365, r.stdout


def test_empty_drafts_write_zero_counts(tmp_path):
    """Empty drafts → every class count is "0", so no lane opens."""
    drafts = tmp_path / ".adlc" / "drafts"
    drafts.mkdir(parents=True)
    _, data = run_inventory(drafts, tmp_path=tmp_path)
    for cls in CLASS_DIRS:
        assert data[cls] == "0", data


def test_every_class_lane_is_guarded_by_its_inventory_count():
    """No clarify step or gate runs unconditionally: each sits in an `if`
    lane whose condition reads that class's inventory count."""
    doc = load_workflow()
    lanes = {}
    for s in top_steps(doc):
        if s.get("type") in ("command", "gate"):
            pytest.fail(f"top-level {s.get('type')} step {s.get('id')} runs unconditionally")
        if s.get("type") == "if":
            lanes[s["id"]] = s
    for cls in CLASS_DIRS:
        lane, gate_step = lanes.get(f"{cls}-lane"), lanes.get(f"{cls}-gate")
        assert lane and gate_step, f"missing {cls}-lane or {cls}-gate"
        for s in (lane, gate_step):
            assert f"steps.inventory.output.{cls} > 0" in s["condition"], s["condition"]
        assert "command" in [x.get("type") for x in lane["then"]], lane
        gate = next(x for x in gate_step["then"] if x.get("type") == "gate")
        # Record files only: a `*.md` glob would also match the class index.
        assert gate["context"]["records"] == [f".adlc/drafts/{cls}/{PREFIX[cls]}*.md"], gate


def test_each_gate_has_its_own_verdict_input():
    """One verdict never approves two classes."""
    doc = load_workflow()
    gates = [s for s in steps_by_id(doc).values() if s.get("type") == "gate"]
    names = [g["verdict_input"] for g in gates]
    assert len(names) == len(set(names)) == 5, names
    for n in names:
        assert n in doc["inputs"], f"verdict input {n} not declared"


def test_record_ids_reach_inventory_and_leaf_commands():
    doc = load_workflow()
    steps = steps_by_id(doc)
    inv = steps["inventory"]
    assert inv.get("env", {}).get("RECORD_IDS") == "{{ inputs.record_ids }}", inv
    assert "{{" not in inv["run"], "never template inputs into run: (shell source)"
    for cls, step in (("adr", "clarify-adr"), ("pdr", "clarify-pdr"),
                      ("chdr", "clarify-chdr"), ("evals", "clarify-evals")):
        args = steps[step].get("input", {}).get("args", "")
        assert f"steps.inventory.output.{cls}_ids" in args, (step, args)


def test_chdr_publishes_after_its_gate_and_nothing_implements():
    doc = load_workflow()
    lane = next(s for s in top_steps(doc) if s.get("id") == "chdr-gate")
    ids = [x["id"] for x in lane["then"]]
    assert ids.index("publish-chdr") > ids.index("gate-chdr"), ids
    publish = next(x for x in lane["then"] if x["id"] == "publish-chdr")
    assert publish["type"] == "command" and publish["command"] == "change-publish"
    commands = [s.get("command", "") for s in steps_by_id(doc).values()]
    assert not [c for c in commands if c.endswith("-implement")], commands


def test_shell_steps_resolve_scripts_from_the_workflow_dir():
    """Shell steps run from the project root; the skill is installed
    elsewhere, so scripts resolve from $ADLC_WORKFLOW_DIR."""
    doc = load_workflow()
    shells = [s for s in steps_by_id(doc).values() if s.get("type") == "shell"]
    assert shells
    for s in shells:
        assert s["run"].startswith('bash "$ADLC_WORKFLOW_DIR/scripts/bash/'), s["run"]
        assert "skills/factory/" not in s["run"], s["run"]


# ── Iteration-3 review findings on PR #218 ─────────────────────────────────

needs_pwsh = pytest.mark.skipif(shutil.which("pwsh") is None, reason="needs pwsh (CI installs it)")
INTERPRETERS = [pytest.param("bash"), pytest.param("pwsh", marks=needs_pwsh)]


def run_twin(name, interpreter, *args, cwd=None, env=None):
    """Run the bash script or its PowerShell twin with the same arguments."""
    if interpreter == "bash":
        cmd = ["bash", str(SKILL / "scripts/bash" / f"{name}.sh")]
    else:
        cmd = ["pwsh", "-NoProfile", "-File", str(SKILL / "scripts/powershell" / f"{name}.ps1")]
    full_env = dict(os.environ)
    full_env.pop("RECORD_IDS", None)
    full_env.update(env or {})
    r = subprocess.run([*cmd, *args], cwd=str(cwd or ROOT), capture_output=True, text=True, env=full_env)
    assert r.returncode == 0, f"{name} ({interpreter}) failed:\n{r.stdout}\n{r.stderr}"
    return r


def git(repo, *args, date=None):
    env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")
    if date:
        env.update(GIT_AUTHOR_DATE=date, GIT_COMMITTER_DATE=date)
    r = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, env=env)
    assert r.returncode == 0, r.stderr
    return r.stdout


def init_repo(path):
    git(path, "init", "-q", "-b", "main")
    git(path, "config", "user.name", "t")
    git(path, "config", "user.email", "t@example.com")
    git(path, "config", "commit.gpgsign", "false")


def compiled_docs(root, when=1_700_000_000):
    ad = root / "docs/adlc/architect/AD.md"
    prd = root / "docs/adlc/product/PRD.md"
    for f in (ad, prd):
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text("# compiled\n", encoding="utf-8")
        os.utime(f, (when, when))
    return ad, prd


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_sees_records_accepted_in_drafts(tmp_path, interpreter):
    """Iter-3 Important 1: the gates accept ADR/PDR in place in
    .adlc/drafts/; with no memory copy yet, the report must still name the
    compiled documents stale."""
    compiled_docs(tmp_path)
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-new.md", "accepted")
    write_draft(tmp_path / ".adlc/drafts/pdr/PDR-new.md", "accepted")
    r = run_twin("alignment-report", interpreter, str(tmp_path))
    assert "adr: ADR-new.md accepted newer than AD.md → AD.md stale" in r.stdout, r.stdout
    assert "pdr: PDR-new.md accepted newer than PRD.md → PRD.md stale" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_ignores_unaccepted_and_index_files(tmp_path, interpreter):
    """Iter-3 nit 3: superseded, pending and index files never mark a
    compiled document stale, however new they are."""
    compiled_docs(tmp_path)
    mem = tmp_path / "docs/adlc/memory"
    old = mem / "adr/ADR-old.md"
    write_draft(old, "Accepted (merged into ADR-x)")
    os.utime(old, (1_600_000_000, 1_600_000_000))
    write_draft(mem / "adr/ADR-gone.md", "superseded")
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-open.md", "proposed")
    write_draft(mem / "adr/adr.md", "accepted")
    write_draft(mem / "pdr/PDR-gone.md", "superseded")
    r = run_twin("alignment-report", interpreter, str(tmp_path))
    assert "adr: AD.md fresh (newest accepted: ADR-old.md)" in r.stdout, r.stdout
    assert "pdr: no accepted records — PRD.md fresh" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_uses_commit_time_not_checkout_mtime(tmp_path, interpreter):
    """Iter-3 nit 3: a fresh clone resets mtimes. Tracked, unmodified files
    compare by last commit time, so the answer does not change on checkout."""
    init_repo(tmp_path)
    rec = tmp_path / "docs/adlc/memory/adr/ADR-a.md"
    write_draft(rec, "accepted")
    git(tmp_path, "add", "-A")
    git(tmp_path, "commit", "-qm", "record", date="2024-01-01T00:00:00Z")
    compiled_docs(tmp_path)
    git(tmp_path, "add", "-A")
    git(tmp_path, "commit", "-qm", "compile", date="2024-02-01T00:00:00Z")
    # Simulate a checkout: the record's mtime is now, AD.md's is old.
    os.utime(rec, None)
    r = run_twin("alignment-report", interpreter, str(tmp_path))
    assert "adr: AD.md fresh (newest accepted: ADR-a.md)" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_commit_drafts_commits_exactly_the_gate_glob(tmp_path, interpreter):
    """Iter-3 Important 2: the clarify leaves do not commit and the context
    gate halts on uncommitted records. The commit step commits the class's
    record files only, leaves every other path alone, and is idempotent."""
    init_repo(tmp_path)
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-a.md", "proposed")
    (tmp_path / ".adlc/drafts/adr/adr.md").write_text("# index\n", encoding="utf-8")
    write_draft(tmp_path / ".adlc/drafts/pdr/PDR-a.md", "proposed")
    (tmp_path / "other.txt").write_text("x\n", encoding="utf-8")
    git(tmp_path, "add", "-A")
    git(tmp_path, "commit", "-qm", "base")
    head0 = git(tmp_path, "rev-parse", "HEAD").strip()

    # A ruling, a new record, an index edit, another class, an unrelated file.
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-a.md", "accepted")
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-b.md", "proposed")
    (tmp_path / ".adlc/drafts/adr/adr.md").write_text("# index v2\n", encoding="utf-8")
    write_draft(tmp_path / ".adlc/drafts/pdr/PDR-a.md", "accepted")
    (tmp_path / "other.txt").write_text("y\n", encoding="utf-8")

    r = run_twin("commit-drafts", interpreter, "adr", cwd=tmp_path)
    assert "adr: committed" in r.stdout, r.stdout
    changed = git(tmp_path, "diff", "--name-only", f"{head0}..HEAD").split()
    assert changed == [".adlc/drafts/adr/ADR-a.md", ".adlc/drafts/adr/ADR-b.md"], changed
    dirty = git(tmp_path, "status", "--porcelain").splitlines()
    assert {line[3:] for line in dirty} == {
        ".adlc/drafts/adr/adr.md", ".adlc/drafts/pdr/PDR-a.md", "other.txt"}, dirty
    # The gate's own dirty check (adlc-cli gate-context.mjs) now passes.
    left = git(tmp_path, "ls-files", "--modified", "--others", "--exclude-standard",
               "--", ":(glob).adlc/drafts/adr/ADR-*.md")
    assert left == "", left

    head1 = git(tmp_path, "rev-parse", "HEAD").strip()
    r = run_twin("commit-drafts", interpreter, "adr", cwd=tmp_path)
    assert "adr: no draft changes to commit" in r.stdout, r.stdout
    assert git(tmp_path, "rev-parse", "HEAD").strip() == head1, "re-run must not commit"


def test_every_lane_commits_its_drafts_between_clarify_and_gate():
    """Iter-3 Important 2: clarify → commit-<class> → gate for every class,
    and the commit step commits that class (the same glob as the gate)."""
    doc = load_workflow()
    top = top_steps(doc)
    lanes = {s["id"]: s for s in top if s.get("type") == "if"}
    order = [s["id"] for s in top]
    for cls in CLASS_DIRS:
        ids = [x["id"] for x in lanes[f"{cls}-lane"]["then"]]
        assert ids == [f"clarify-{cls}", f"commit-{cls}"], ids
        assert order.index(f"{cls}-gate") == order.index(f"{cls}-lane") + 1, order
        assert lanes[f"{cls}-gate"]["then"][0]["id"] == f"gate-{cls}", lanes[f"{cls}-gate"]
        step = next(x for x in lanes[f"{cls}-lane"]["then"] if x["id"] == f"commit-{cls}")
        assert step["type"] == "shell", step
        assert step["run"] == f'bash "$ADLC_WORKFLOW_DIR/scripts/bash/commit-drafts.sh" {cls}', step


def test_publish_chdr_is_scoped_to_the_selected_records():
    """Iter-3 nit 5: a scoped run publishes the selected ChDRs only."""
    steps = steps_by_id(load_workflow())
    args = steps["publish-chdr"].get("input", {}).get("args", "")
    assert args == "{{ steps.inventory.output.chdr_slugs }}", args


@pytest.mark.parametrize("cls,leaf", [("adr", "architect-clarify"), ("pdr", "product-clarify")])
def test_adr_pdr_promote_after_their_gate_scoped_to_selection(cls, leaf):
    """#219 contract: factory-clarify present -> the gate-triggered
    move_adr / move_pdr promotion runs as a post-gate command step re-invoking
    the leaf with --promote on the selected ids, after (never before) the gate."""
    doc = load_workflow()
    gate = next(s for s in top_steps(doc) if s.get("id") == f"{cls}-gate")
    ids = [x["id"] for x in gate["then"]]
    assert ids.index(f"promote-{cls}") > ids.index(f"gate-{cls}"), ids
    step = next(x for x in gate["then"] if x["id"] == f"promote-{cls}")
    assert step["type"] == "command" and step["command"] == leaf
    assert step["input"]["args"] == f"--promote {{{{ steps.inventory.output.{cls}_ids }}}}"
    lane = next(s for s in top_steps(doc) if s.get("id") == f"{cls}-lane")
    assert f"promote-{cls}" not in [x["id"] for x in lane["then"]]
    leaf_md = (ROOT / f"skills/{'architect' if cls == 'adr' else 'product'}/{leaf}/SKILL.md").read_text()
    assert "--promote" in leaf_md and f"move_{cls}" in leaf_md


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_inventory_vocabulary_and_naming(tmp_path, interpreter):
    """Iter-3 nit 2: one pending vocabulary (proposed, draft, discovered;
    no status is not pending) and one naming convention (class prefix)."""
    drafts = tmp_path / ".adlc/drafts"
    write_draft(drafts / "chdr/ChDR-proposed.md", "proposed")
    write_draft(drafts / "chdr/ChDR-draft.md", "draft")
    write_draft(drafts / "chdr/ChDR-discovered.md", "Discovered  # mined")
    write_draft(drafts / "chdr/ChDR-published.md", "published")
    write_draft(drafts / "chdr/CHDR-wrong-prefix.md", "proposed")
    write_draft(drafts / "chdr/chdr.md", "proposed")
    write_draft(drafts / "chdr/ChDR-nostatus.md", "")
    write_draft(drafts / "adr/ADR-merged.md", "Accepted (merged into ADR-x)")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert data["chdr"] == "3", data
    assert sorted(data["chdr_ids"].split()) == ["ChDR-discovered", "ChDR-draft", "ChDR-proposed"], data
    assert data["adr"] == "0" and data["total"] == "3", data


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_change_clarify_and_inventory_agree_on_pending_chdrs(tmp_path, interpreter):
    """Re-review Important 2: run change-clarify's loader and the inventory
    on the same drafts, both record forms (frontmatter and the
    `### Status: **X**` heading change-init writes), and compare counts."""
    drafts = tmp_path / ".adlc/drafts/chdr"
    write_draft(drafts / "ChDR-fm-proposed.md", "proposed")
    write_draft(drafts / "ChDR-fm-accepted.md", "accepted")
    write_draft(drafts / "ChDR-nostatus.md", "")
    drafts.joinpath("ChDR-heading-discovered.md").write_text(
        "# ChDR: mined\n\n### Status: **Discovered**\n", encoding="utf-8")
    # The heading wins over the template frontmatter the accept flow leaves.
    drafts.joinpath("ChDR-heading-accepted.md").write_text(
        "---\nstatus: discovered\n---\n# ChDR: done\n\n### Status: **Accepted**\n",
        encoding="utf-8")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(tmp_path / ".adlc/drafts"),
             env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert sorted(data["chdr_ids"].split()) == ["ChDR-fm-proposed", "ChDR-heading-discovered"], data
    assert sorted(data["chdr_slugs"].split()) == ["fm-proposed", "heading-discovered"], data

    leaf = ROOT / "skills/change/change-clarify/scripts"
    if interpreter == "bash":
        cmd = ["bash", str(leaf / "bash/setup-change-clarify.sh")]
    else:
        cmd = ["pwsh", "-NoProfile", "-File", str(leaf / "powershell/setup-change-clarify.ps1")]
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=tmp_path)
    assert r.returncode == 0, r.stderr
    leaf_count = json.loads(r.stdout[r.stdout.index("{"):])["PENDING_CHDRS"]
    assert str(leaf_count) == data["chdr"], (leaf_count, data)


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_adr_pdr_frontmatter_status_wins_over_heading(tmp_path, interpreter):
    """Re-review I-2: heading-first is ChDR-only. For ADR/PDR the frontmatter
    `status:` wins; a `### Status:` heading is only a fallback."""
    drafts = tmp_path / ".adlc/drafts"
    for cls, pre in (("adr", "ADR"), ("pdr", "PDR")):
        d = drafts / cls
        d.mkdir(parents=True)
        # Frontmatter proposed, stray accepted heading → still pending.
        d.joinpath(f"{pre}-fm-wins.md").write_text(
            "---\nstatus: proposed\n---\n# x\n\n### Status: **Accepted**\n", encoding="utf-8")
        # Frontmatter accepted, stray proposed heading → not pending.
        d.joinpath(f"{pre}-fm-accepted.md").write_text(
            "---\nstatus: accepted\n---\n# x\n\n### Status: **Proposed**\n", encoding="utf-8")
        # No frontmatter → the heading is the fallback.
        d.joinpath(f"{pre}-heading-only.md").write_text(
            "# x\n\n### Status: **Proposed**\n", encoding="utf-8")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert sorted(data["adr_ids"].split()) == ["ADR-fm-wins", "ADR-heading-only"], data
    assert sorted(data["pdr_ids"].split()) == ["PDR-fm-wins", "PDR-heading-only"], data


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_cdr_pending_matches_team_boot_rule(tmp_path, interpreter):
    """Re-review Important 2: team-boot counts a CDR draft as owed unless it
    is accepted or rejected (PENDING_DECISION_CLOSE); the inventory agrees."""
    drafts = tmp_path / ".adlc/drafts"
    for st in ("proposed", "captured", "clarified", "", "accepted", "rejected"):
        write_draft(drafts / "cdr" / f"CDR-{st or 'none'}.md", st)
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert sorted(data["cdr_ids"].split()) == [
        "CDR-captured", "CDR-clarified", "CDR-none", "CDR-proposed"], data


def test_gates_sit_outside_the_clarify_lane():
    """Re-review Important 1: the engine re-runs a paused step's whole parent
    body on resume. A gate sharing a body with a command or commit step
    would re-run the clarify agent on every resume, move the head and
    refuse the approval (adlc-cli gate.mjs caveat S4). Every gate's parent
    body holds no command or shell step before it."""
    def walk(steps):
        for s in steps or []:
            body = s.get("then") or []
            for k, x in enumerate(body):
                if x.get("type") == "gate":
                    before = [y["id"] for y in body[:k] if y.get("type") in ("command", "shell", "agent")]
                    assert before == [], (s["id"], x["id"], before)
            walk(body)
            walk(s.get("else"))
    walk(top_steps(load_workflow()))
    for x in flatten_steps(top_steps(load_workflow())):
        if x.get("type") == "gate":
            # retry would re-pause without re-running clarify: a reject aborts.
            assert x.get("on_reject") == "abort", x


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_commit_drafts_commits_on_a_moved_head(tmp_path, interpreter):
    """Re-review Important 1: when the head moved between runs (another
    commit landed), the commit step commits on the current HEAD, never a
    stale one, and commits only the class glob."""
    init_repo(tmp_path)
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-a.md", "proposed")
    run_twin("commit-drafts", interpreter, "adr", cwd=tmp_path)
    (tmp_path / "elsewhere.txt").write_text("x\n", encoding="utf-8")
    git(tmp_path, "add", "elsewhere.txt")
    git(tmp_path, "commit", "-qm", "moved")
    moved = git(tmp_path, "rev-parse", "HEAD").strip()
    write_draft(tmp_path / ".adlc/drafts/adr/ADR-a.md", "accepted")
    r = run_twin("commit-drafts", interpreter, "adr", cwd=tmp_path)
    assert "adr: committed" in r.stdout, r.stdout
    assert git(tmp_path, "rev-parse", "HEAD~1").strip() == moved
    assert git(tmp_path, "diff", "--name-only", "HEAD~1..HEAD").split() == [".adlc/drafts/adr/ADR-a.md"]


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_relative_root_uses_commit_time(tmp_path, interpreter):
    """Re-review nit 1: a relative repo-root still compares commit times
    (it used to miss every `git -C` lookup and fall back to mtimes)."""
    init_repo(tmp_path)
    rec = tmp_path / "docs/adlc/memory/adr/ADR-a.md"
    write_draft(rec, "accepted")
    git(tmp_path, "add", "-A")
    git(tmp_path, "commit", "-qm", "record", date="2024-01-01T00:00:00Z")
    compiled_docs(tmp_path)
    git(tmp_path, "add", "-A")
    git(tmp_path, "commit", "-qm", "compile", date="2024-02-01T00:00:00Z")
    os.utime(rec, None)
    r = run_twin("alignment-report", interpreter, os.path.relpath(tmp_path, ROOT), cwd=ROOT)
    assert "adr: AD.md fresh (newest accepted: ADR-a.md)" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_shallow_clone_tie_is_unknown(tmp_path, interpreter):
    """Re-review nit 1: a shallow clone stamps every file with its boundary
    commit's time; a tie is reported as unknown, never as fresh."""
    src = tmp_path / "src"
    src.mkdir()
    init_repo(src)
    write_draft(src / "docs/adlc/memory/adr/ADR-a.md", "accepted")
    git(src, "add", "-A")
    git(src, "commit", "-qm", "record", date="2024-01-01T00:00:00Z")
    compiled_docs(src)
    git(src, "add", "-A")
    git(src, "commit", "-qm", "compile", date="2024-01-02T00:00:00Z")
    write_draft(src / "docs/adlc/memory/adr/ADR-b.md", "accepted")
    git(src, "add", "-A")
    git(src, "commit", "-qm", "later record", date="2024-03-01T00:00:00Z")
    clone = tmp_path / "clone"
    subprocess.run(["git", "clone", "-q", "--depth", "1", f"file://{src}", str(clone)], check=True)
    r = run_twin("alignment-report", interpreter, str(clone))
    assert "adr: cannot tell whether AD.md is stale" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_inventory_reads_long_frontmatter(tmp_path, interpreter):
    """Iter-3 nit 6: a status after line 40 of the frontmatter still counts."""
    f = tmp_path / ".adlc/drafts/adr/ADR-long.md"
    f.parent.mkdir(parents=True)
    pad = "".join(f"field{i}: x\n" for i in range(60))
    f.write_text(f"---\n{pad}status: accepted\n---\n# long\n", encoding="utf-8")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(tmp_path / ".adlc/drafts"), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert data["adr"] == "0", f"status: accepted after line 40 was missed: {data}"


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_inventory_and_select_records_twins_agree(tmp_path, interpreter):
    """Iter-3 nit 4: the PowerShell twins produce the bash twins' results."""
    drafts = tmp_path / ".adlc/drafts"
    for cls in CLASS_DIRS:
        write_draft(drafts / cls / f"{PREFIX[cls]}one.md", "proposed")
        write_draft(drafts / cls / f"{PREFIX[cls]}two.md", "accepted")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out),
                                                         "RECORD_IDS": "ADR-one,CDR-one ChDR-two"})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert data == {"adr": "1", "adr_ids": "ADR-one", "pdr": "0", "pdr_ids": "",
                    "cdr": "1", "cdr_ids": "CDR-one", "chdr": "0", "chdr_ids": "",
                    "chdr_slugs": "", "evals": "0", "evals_ids": "", "total": "2"}, data
    r = run_twin("select-records", interpreter, str(drafts), "ADR-two", "EVAL-one")
    got = sorted(Path(p).name for p in r.stdout.split())
    assert got == ["ADR-two.md", "EVAL-one.md"], r.stdout


# ── Workspace guard: child repo must not report a silent zero (#218 review) ─

def _inventory_cmd(interpreter):
    if interpreter == "bash":
        return ["bash", str(SKILL / "scripts/bash/inventory.sh")]
    return ["pwsh", "-NoProfile", "-File", str(SKILL / "scripts/powershell/inventory.ps1")]


@pytest.mark.parametrize("interpreter", INTERPRETERS)
@pytest.mark.parametrize("marker", [".gitmodules", ".adlc/workspace.yml"])
def test_inventory_refuses_child_repo_of_a_workspace(tmp_path, interpreter, marker):
    """Default dir, no .adlc/drafts, workspace marker above cwd → exit 1
    naming the workspace root, not a silent 'total pending: 0'."""
    ws = tmp_path / "ws"
    (ws / marker).parent.mkdir(parents=True, exist_ok=True)
    (ws / marker).write_text("", encoding="utf-8")
    child = ws / "child"
    child.mkdir()
    r = subprocess.run(_inventory_cmd(interpreter), cwd=str(child), capture_output=True, text=True)
    assert r.returncode == 1, f"child repo must fail:\n{r.stdout}\n{r.stderr}"
    assert "workspace root" in r.stderr and str(ws.resolve()) in r.stderr, r.stderr
    assert "total pending" not in r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_inventory_without_drafts_outside_workspace_is_zero(tmp_path, interpreter):
    """Workspace root or standalone repo with no drafts yet → zeros, exit 0."""
    ws = tmp_path / "ws"
    ws.mkdir()
    (ws / ".gitmodules").write_text("", encoding="utf-8")
    for cwd in (ws, tmp_path / "solo"):
        cwd.mkdir(exist_ok=True)
        r = subprocess.run(_inventory_cmd(interpreter), cwd=str(cwd), capture_output=True, text=True)
        assert r.returncode == 0, f"{cwd}: {r.stdout}\n{r.stderr}"
        assert "total pending: 0" in r.stdout


# ── OKF v0.3 alignment: docs/adlc/memory root, x-adlc-status, nested sub-systems ──

def write_okf_record(path, *, status="stable", x_status="accepted", superseded_by=""):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "---",
        "type: ADR" if path.name.startswith("ADR-") else "type: PDR",
        f"title: {path.stem}",
        f"status: {status}",
        f"x-adlc-status: {x_status}",
        "x-adlc-sub-system: control-plane",
        "date: 2026-12-01",
    ]
    if superseded_by:
        lines.append(f"superseded_by: {superseded_by}")
    lines += ["---", "# record", ""]
    path.write_text("\n".join(lines), encoding="utf-8")


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_reads_canonical_okf_v03_nested_records(tmp_path, interpreter):
    """Canonical docs/adlc/memory/<class>/<sub-system>/ records count by their
    x-adlc-status decision status; a deprecated/superseded record carrying a
    legacy `Accepted (merged into …)` x-adlc-status never marks docs stale."""
    compiled_docs(tmp_path, when=1_750_000_000)
    mem = tmp_path / "docs/adlc/memory"
    mem.mkdir(parents=True, exist_ok=True)
    (mem / "index.md").write_text('---\nokf_version: "0.3"\n---\n', encoding="utf-8")
    (mem / "subsystems.yml").write_text("subsystems:\n  - control-plane\n", encoding="utf-8")
    rec = mem / "adr/control-plane/ADR-okf-accepted.md"
    write_okf_record(rec, status="stable", x_status="accepted")
    os.utime(rec, (1_800_000_000, 1_800_000_000))
    merged = mem / "adr/control-plane/ADR-okf-merged.md"
    write_okf_record(
        merged, status="deprecated",
        x_status="Accepted (merged into ADR-okf-accepted)",
        superseded_by="/adr/control-plane/ADR-okf-accepted.md",
    )
    os.utime(merged, (1_900_000_000, 1_900_000_000))
    r = run_twin("alignment-report", interpreter, str(tmp_path))
    assert "adr: ADR-okf-accepted.md accepted newer than AD.md → AD.md stale" in r.stdout, r.stdout
    assert "ADR-okf-merged.md" not in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_alignment_report_canonical_root_beats_legacy_fallback(tmp_path, interpreter):
    """Root precedence: canonical docs/adlc/memory wins over legacy docs/memory
    fallback — a newer legacy-root record must not win."""
    compiled_docs(tmp_path, when=1_750_000_000)
    canonical = tmp_path / "docs/adlc/memory/adr/control-plane/ADR-canonical.md"
    write_okf_record(canonical, status="stable", x_status="accepted")
    os.utime(canonical, (1_700_000_000, 1_700_000_000))
    legacy = tmp_path / "docs/memory/adr/ADR-legacy.md"
    write_draft(legacy, "accepted")
    os.utime(legacy, (1_900_000_000, 1_900_000_000))
    r = run_twin("alignment-report", interpreter, str(tmp_path))
    assert "adr: AD.md fresh (newest accepted: ADR-canonical.md)" in r.stdout, r.stdout


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_inventory_reads_okf_x_adlc_status(tmp_path, interpreter):
    """x-adlc-status is the decision status; lifecycle status: stable alone
    does not decide whether an OKF draft is pending."""
    drafts = tmp_path / ".adlc/drafts"
    write_okf_record(drafts / "adr/ADR-okf-proposed.md", status="stable", x_status="proposed")
    write_okf_record(drafts / "adr/ADR-okf-accepted.md", status="stable", x_status="accepted")
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert data["adr_ids"] == "ADR-okf-proposed", data


@pytest.mark.parametrize("interpreter", INTERPRETERS)
def test_cdr_pending_uses_open_status_whitelist(tmp_path, interpreter):
    """CDR pending matches team-boot/memory-stats open-only statuses:
    status-less or open values count; withdrawn/superseded/accepted/rejected
    never count."""
    drafts = tmp_path / ".adlc/drafts"
    statuses = {
        "CDR-proposed": "proposed",
        "CDR-raw": "raw",
        "CDR-clarified": "clarified",
        "CDR-pending": "pending",
        "CDR-handed": "handed off",
        "CDR-none": "",
        "CDR-withdrawn": "withdrawn",
        "CDR-superseded": "superseded",
        "CDR-accepted": "accepted",
        "CDR-rejected": "rejected",
    }
    for stem, st in statuses.items():
        write_draft(drafts / "cdr" / f"{stem}.md", st)
    out = tmp_path / "out.json"
    run_twin("inventory", interpreter, str(drafts), env={"ADLC_STEP_OUTPUT": str(out)})
    data = json.loads(out.read_text(encoding="utf-8-sig"))
    assert sorted(data["cdr_ids"].split()) == [
        "CDR-clarified", "CDR-handed", "CDR-none", "CDR-pending", "CDR-proposed", "CDR-raw",
    ], data
