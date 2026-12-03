"""factory-clarify cross-class decision-ledger reconciler (adlc-workspace#33).

Covers: pending-by-class inventory with ages (index files excluded),
record-id selection, empty-drafts no-op, alignment staleness report,
every class step is `type: command` naming the real leaf skill, no file
writes AD.md or PRD.md, factory-mission hand-off names factory-clarify,
and the #210 gate-neutrality contract on the new workflow.yml.

RED gate: FAILS on the pre-implementation tree, PASSES once the skill lands.
"""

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


def steps_by_id(doc):
    steps = doc.get("steps") or doc.get("workflow", {}).get("steps", [])
    return {s.get("id"): s for s in steps}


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
    (tmp_path / "AD.md").write_text("# AD\n", encoding="utf-8")
    (tmp_path / "PRD.md").write_text("# PRD\n", encoding="utf-8")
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
