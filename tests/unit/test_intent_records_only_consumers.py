"""Change 2 RED: consumers read records, not generated documents.

Covers spec AC4/AC5/AC6/AC7/AC12 (run factory-mission-intent-records-only):
(a) AC4: zero product-implement / architect-implement / build-and-verify
    references under skills/factory/factory-intent/.
(b) AC5: factory-review compliance pass reads accepted PDRs/ADRs, never
    PRD.md/AD.md as authority; factory-queue plan mode + Load Artifacts
    read accepted records as source of truth; factory-init per-layer skip +
    sweep decide on implement-document existence independently of record
    state. Each pins BOTH the desired new wording AND the absence of the
    old authoritative-document wording (stale strings verified at RED
    time — see module docstring tail for the exact pre-change strings).
(c) AC6: wherever a PRD/AD staleness report remains, it names the explicit
    implement call that refreshes the document
    (product-implement / architect-implement / factory-init --refresh)
    and never implies record promotion regenerates the documents.
(d) AC7: product-clarify / architect-clarify quality checks name the
    eval-evidence obligation on agent-mediated decisions about records
    (Change 1's new Phase 8.5 / Phase 5.6 promotion sections currently do
    not — pre-change grep for "eval" near those phases returns zero).
(e) AC12: factory-mission SKILL.md no longer pairs promotion as
    "clarify + implement" (clarify owns move_*; the contract test
    tests/unit/test_record_capture_contract.py is updated in this change to
    pin the clarify-owned wording).

RED gate: this suite FAILS on the pre-Change-2 tree and PASSES once the
consumer repointing + eval-evidence relocation + AC12 wording land.

Pre-change stale strings (verified at RED time):
- review: "compliance against design documents (`docs/adlc/product/PRD.md`/
  `docs/adlc/architect/AD.md`)" (factory-review/SKILL.md:50)
- queue plan mode: "Reads accepted product/architecture decisions and the
  PRD/AD" + Load Artifacts: "Read the accepted product and architecture
  decisions and the generated `docs/adlc/product/PRD.md` /
  `docs/adlc/architect/AD.md`" (factory-queue/SKILL.md:16,56)
- init: "a layer whose memory AND compiled artifact both exist skips its
  init/implement" + skip-when "`docs/adlc/memory/pdr/` ... AND
  `docs/adlc/product/PRD.md` exists" (factory-init/SKILL.md:47,51-52)
- mission: "promotes the proposals to `docs/adlc/memory/` via
  `/architect-clarify` + `/architect-implement` (or `/product-clarify` +
  `/product-implement`)" (factory-mission/SKILL.md:21,127-128) and
  mission-brief SKILL.md:174,200 ("`/architect-clarify` +
  `/architect-implement`" / "`/product-clarify` + `/product-implement`"
  promotion pairings + "move Accepted records into docs/adlc/memory" by
  implement skills)
"""

import re
from pathlib import Path

ROOT = Path(__file__).parent.parent.parent
INTENT = ROOT / "skills/factory/factory-intent"
REVIEW = ROOT / "skills/factory/factory-review/SKILL.md"
QUEUE = ROOT / "skills/factory/factory-queue/SKILL.md"
INIT = ROOT / "skills/factory/factory-init/SKILL.md"
MISSION = ROOT / "skills/factory/factory-mission/SKILL.md"
BRIEF = ROOT / "skills/mission/mission-brief/SKILL.md"
PRODUCT_CLARIFY = ROOT / "skills/product/product-clarify/SKILL.md"
ARCHITECT_CLARIFY = ROOT / "skills/architect/architect-clarify/SKILL.md"


def read(path):
    assert path.exists(), f"{path.relative_to(ROOT)} must exist"
    return path.read_text(encoding="utf-8")


def intent_blob():
    assert INTENT.is_dir(), "skills/factory/factory-intent/ must exist"
    return "\n".join(
        p.read_text(encoding="utf-8") for p in sorted(INTENT.rglob("*"))
        if p.is_file()
    )


# ── (a) AC4: no implement / build-and-verify under factory-intent/ ──────────

def test_intent_has_no_implement_or_build_and_verify_refs():
    """AC4: no product-implement / architect-implement / build-and-verify
    references remain under skills/factory/factory-intent/."""
    blob = intent_blob()
    for token in ("product-implement", "architect-implement", "build-and-verify"):
        assert token not in blob, (
            f"factory-intent/ must not reference {token!r} (records-only: "
            "intent ends at gate approval)"
        )


def test_intent_workflows_have_no_build_step():
    """AC4: none of the three factory-intent workflow files routes through
    a build-and-verify step."""
    import yaml

    for name in ("workflow.yml", "workflow-product.yml", "workflow-architecture.yml"):
        path = INTENT / name
        assert path.exists(), f"factory-intent/{name} must exist"
        doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        steps = doc.get("steps") or doc.get("workflow", {}).get("steps", [])
        ids = [s.get("id", "") for s in steps]
        assert not any("build" in i and "verify" in i for i in ids), (
            f"factory-intent/{name} must not route through build-and-verify "
            f"(steps: {ids})"
        )


def test_intent_gate_messages_do_not_promise_generation():
    """AC12: intent gate messages ask about the records, not a following
    PRD/AD generation stage (the DAG ends at the gate)."""
    import yaml

    for name in ("workflow.yml", "workflow-product.yml", "workflow-architecture.yml"):
        path = INTENT / name
        doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        steps = doc.get("steps") or doc.get("workflow", {}).get("steps", [])
        gates = [s for s in steps if s.get("type") == "gate"]
        assert gates, f"factory-intent/{name} must carry at least one gate"
        for gate in gates:
            msg = str(gate.get("message", ""))
            assert not re.search(r"before\s+(PRD|AD)(\.md)?\s+generation", msg, re.I), (
                f"factory-intent/{name} {gate.get('id')}: gate message still "
                f"promises generation: {msg!r}"
            )


# ── (b) AC5: consumers read records, not generated documents ────────────────

def test_review_compliance_reads_accepted_records():
    """AC5: factory-review compliance pass reads accepted PDRs/ADRs as
    authority — the desired records wording must be present AND the old
    PRD.md/AD.md-as-authority wording must be gone."""
    text = read(REVIEW)
    # Desired end state: compliance grounded in accepted records.
    assert re.search(r"accepted\s+(PDRs?|ADRs?|records|decisions)", text, re.I), (
        "factory-review must name accepted PDRs/ADRs (records) as the "
        "compliance read source"
    )
    # Stale wording (verified at RED time): compliance against PRD.md/AD.md.
    assert "compliance against design documents" not in text, (
        "factory-review must not frame compliance as against design "
        "documents (PRD.md/AD.md)"
    )
    assert not re.search(
        r"compliance[^\n]*PRD\.md|compliance[^\n]*AD\.md", text
    ), "factory-review compliance pass must not cite PRD.md/AD.md"


def test_queue_plan_mode_reads_accepted_records():
    """AC5: factory-queue plan mode + Load Artifacts read accepted records
    as source of truth — desired wording present, generated-doc wording
    gone."""
    text = read(QUEUE)
    assert re.search(r"accepted\s+(product|architecture|PDR|ADR|records|decisions)",
                     text, re.I), (
        "factory-queue plan mode must name accepted records as the read source"
    )
    assert re.search(r"source of truth", text, re.I), (
        "factory-queue plan mode must frame accepted records as source of truth"
    )
    # Stale wordings (verified at RED time, SKILL.md:16,56).
    assert "Reads accepted product/architecture decisions and the PRD/AD" not in text, (
        "factory-queue plan-mode stale wording must be gone"
    )
    assert "decisions and the generated `docs/adlc/product/PRD.md`" not in text, (
        "factory-queue Load Artifacts must not read generated PRD.md/AD.md "
        "alongside records"
    )


def test_init_skip_decides_independently_of_record_state():
    """AC5: factory-init per-layer skip + sweep decide on implement-document
    existence independently of record state."""
    text = read(INIT)
    # Desired: skip/sweep keyed on implement documents, independent of records.
    assert re.search(r"independent", text, re.I), (
        "factory-init must state the implement-document check is independent "
        "of record state"
    )
    # Stale wording (verified at RED time, SKILL.md:47): a layer whose
    # memory AND compiled artifact both exist skips — coupling skip to
    # record state.
    assert "memory AND compiled artifact both exist" not in text, (
        "factory-init per-layer skip must not couple skipping to memory "
        "record existence"
    )
    assert not re.search(
        r"Skip init/implement when[^\n]*memory[^\n]*AND[^\n]*PRD\.md", text
    ), "factory-init skip-when rows must not AND record state with PRD.md/AD.md"


def test_init_change_skip_checks_the_index_change_publish_writes():
    """adlc-workspace#527: the change skip row names the publisher's index path."""
    publish = read(ROOT / "skills/change/change-publish/scripts/bash/setup-change-publish.sh")
    index = re.search(r'^MEMORY_INDEX="\$\{MEMORY_ROOT\}/([^"]+)"', publish, re.M).group(1)
    row = next(l for l in read(INIT).splitlines() if l.startswith("| change |"))
    assert f"`{index}`" in row, f"factory-init must check {index}"
    # Older locations that change-boot or team-boot still read count too.
    for older in ("docs/adlc/memory/chdr.md", ".adlc/memory/chdr.md", ".adlc/memory/chdr/chdr.md"):
        assert f"`{older}`" in row, f"factory-init must still count {older}"


# ── (c) AC6: staleness report names explicit implement calls ────────────────

def test_staleness_report_names_explicit_implement_calls():
    """AC6: wherever a PRD/AD staleness report remains, it names the
    explicit implement call refreshing the document (product-implement /
    architect-implement / factory-init --refresh) and never implies record
    promotion regenerates the documents."""
    stale_sites = []
    for path, label in ((REVIEW, "factory-review"), (QUEUE, "factory-queue"),
                        (INIT, "factory-init")):
        text = read(path)
        for m in re.finditer(r"[^\n]*PRD\.md[^\n]*|[^\n]*AD\.md[^\n]*", text):
            line = m.group(0)
            if re.search(r"stale|refresh|regenerat|out.of.date|out of date",
                         line, re.I):
                stale_sites.append((label, line.strip()))
    assert stale_sites, (
        "expected at least one PRD/AD staleness-report site across "
        "review/queue/init"
    )
    for label, line in stale_sites:
        assert re.search(r"product-implement|architect-implement|--refresh",
                         line, re.I), (
            f"{label} staleness report must name the explicit implement call: "
            f"{line!r}"
        )
    # No consumer may imply record promotion regenerates the documents.
    for path, label in ((REVIEW, "factory-review"), (QUEUE, "factory-queue"),
                        (INIT, "factory-init")):
        text = read(path)
        assert not re.search(
            r"promotion[^\n]*regenerat[^\n]*PRD|promotion[^\n]*regenerat[^\n]*AD\b"
            r"|move_(pdr|adr)[^\n]*regenerat[^\n]*(PRD|AD\.md)", text, re.I
        ), f"{label} must never imply promotion regenerates PRD.md/AD.md"


# ── (d) AC7: clarify quality check names eval-evidence obligation ────────────

def _phase_section(text, marker):
    idx = text.find(marker)
    assert idx != -1, f"clarify SKILL.md must contain {marker}"
    # Phase section runs to the next same-or-higher-level heading.
    tail = text[idx:]
    m = re.search(r"\n#{1,4} (?!.*hook)", tail[1:])
    return tail if m is None else tail[: m.start() + 1]


def test_product_clarify_names_eval_evidence_obligation():
    """AC7: product-clarify quality check (Phase 8.5 promotion section)
    names the eval-evidence obligation on agent-mediated record decisions."""
    text = read(PRODUCT_CLARIFY)
    section = _phase_section(text, "Phase 8.5")
    assert re.search(r"eval", section, re.I), (
        "product-clarify Phase 8.5 must name the eval-evidence obligation"
    )
    assert re.search(r"agent-mediated|eval evidence|eval criterion", section, re.I), (
        "product-clarify must tie eval evidence to agent-mediated decisions "
        "on records"
    )


def test_architect_clarify_names_eval_evidence_obligation():
    """AC7: architect-clarify quality check (Phase 5.6 promotion section)
    names the eval-evidence obligation on agent-mediated record decisions."""
    text = read(ARCHITECT_CLARIFY)
    section = _phase_section(text, "Phase 5.6")
    assert re.search(r"eval", section, re.I), (
        "architect-clarify Phase 5.6 must name the eval-evidence obligation"
    )
    assert re.search(r"agent-mediated|eval evidence|eval criterion", section, re.I), (
        "architect-clarify must tie eval evidence to agent-mediated decisions "
        "on records"
    )


# ── (e) AC12: no "clarify + implement" promotion pairing ────────────────────

def test_mission_no_clarify_plus_implement_promotion():
    """AC12: factory-mission SKILL.md no longer pairs promotion as
    'clarify + implement' — clarify owns move_* (which regenerates
    indexes); promotion wording must be clarify-owned."""
    text = read(MISSION)
    assert "`/architect-clarify` + `/architect-implement`" not in text, (
        "factory-mission must not pair /architect-clarify + "
        "/architect-implement for promotion (clarify owns move_*)"
    )
    assert "`/product-clarify` + `/product-implement`" not in text, (
        "factory-mission must not pair /product-clarify + "
        "/product-implement for promotion (clarify owns move_*)"
    )
    # Desired end state: clarify-owned promotion named somewhere.
    assert re.search(r"clarify-owned|clarify owns|move_(pdr|adr)", text, re.I), (
        "factory-mission must name clarify-owned move_* promotion"
    )


def test_brief_no_clarify_plus_implement_promotion():
    """AC12: mission-brief SKILL.md carries the same clarify-owned promotion
    wording (it pins the same pairing at lines 174/200)."""
    text = read(BRIEF)
    assert "`/architect-clarify` + `/architect-implement`" not in text, (
        "mission-brief must not pair /architect-clarify + "
        "/architect-implement for promotion"
    )
    assert "`/product-clarify` + `/product-implement`" not in text, (
        "mission-brief must not pair /product-clarify + "
        "/product-implement for promotion"
    )
