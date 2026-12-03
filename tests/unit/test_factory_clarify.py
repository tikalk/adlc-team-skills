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
            (d / f"draft-{cls}-{i}.md").write_text("---\nstatus: proposed\n---\n", encoding="utf-8")
    for idx in INDEX_FILES:
        cls = idx[:-3]
        (drafts / cls / idx).write_text("# index\n", encoding="utf-8")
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
            (d / f"REC-{cls}-{i}.md").write_text("---\nstatus: proposed\n---\n", encoding="utf-8")
    r = run_script(sel, str(drafts), "REC-adr-0", "REC-cdr-2")
    assert r.returncode == 0, r.stderr
    assert "REC-adr-0" in r.stdout and "REC-cdr-2" in r.stdout
    assert "REC-adr-1" not in r.stdout and "REC-cdr-0" not in r.stdout, (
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
    (mem / "adr" / "ADR-new.md").write_text("newer", encoding="utf-8")
    (mem / "pdr" / "PDR-new.md").write_text("newer", encoding="utf-8")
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
    rec.write_text("old", encoding="utf-8")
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
    write_draft(drafts / "cdr" / "CDR-nostatus.md", "")
    _, data = run_inventory(drafts, tmp_path=tmp_path)
    assert data["adr"] == "1" and data["adr_ids"] == "ADR-pending", data
    assert data["cdr"] == "1", data
    assert data["total"] == "2", data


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
        lane = lanes.get(f"{cls}-lane")
        assert lane, f"missing {cls}-lane"
        assert f"steps.inventory.output.{cls} > 0" in lane["condition"], lane["condition"]
        kinds = [x.get("type") for x in lane["then"]]
        assert "command" in kinds and "gate" in kinds, kinds
        gate = next(x for x in lane["then"] if x.get("type") == "gate")
        assert gate["context"]["records"] == [f".adlc/drafts/{cls}/*.md"], gate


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
    lane = next(s for s in top_steps(doc) if s.get("id") == "chdr-lane")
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
