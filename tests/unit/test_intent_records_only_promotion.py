"""Change 1 RED: clarify skills own gate-triggered record promotion.

Covers spec AC1/AC3/AC8/AC9 (run factory-mission-intent-records-only):
(a) product-clarify / architect-clarify SKILL.md carry gate-conditioned
    move_pdr / move_adr promotion reachable only when a gate glob lists
    .adlc/drafts/... paths (second clarify pass, never the initial run).
(b) product-implement / architect-implement SKILL.md contain zero
    move_pdr / move_adr invocations (no parallel promotion paths) and their
    completion checks / final reports never claim to promote records.
(c) AC8 ordering: the promotion section sits after the approval/gate
    section, and its body carries the move_* invocation plus the drafts glob.
(d) AC9 both-cases: factory-clarify present -> post-gate ADR/PDR promotion
    steps inside it; absent -> named factory-clarify post-gate hook in the
    clarify skills. Pre-change checkout has factory-clarify ABSENT, so the
    absent-case (hook) is the default expectation; the present-case guard is
    exercised against synthetic blobs so it cannot silently become a no-op.

RED gate: this suite FAILS on the pre-Change-1 tree and PASSES once the
clarify promotion + implement removal land. No record IDs in assertions;
tests reference prose/globs only.
"""

import re
from pathlib import Path

ROOT = Path(__file__).parent.parent.parent
PRODUCT_CLARIFY = ROOT / "skills/product/product-clarify/SKILL.md"
ARCHITECT_CLARIFY = ROOT / "skills/architect/architect-clarify/SKILL.md"
PRODUCT_IMPLEMENT = ROOT / "skills/product/product-implement/SKILL.md"
ARCHITECT_IMPLEMENT = ROOT / "skills/architect/architect-implement/SKILL.md"
FACTORY_CLARIFY = ROOT / "skills/factory/factory-clarify"


def read(path):
    assert path.exists(), f"{path.relative_to(ROOT)} must exist"
    return path.read_text(encoding="utf-8")


def section_body(text, heading_pattern):
    """Return the body of the first heading matching heading_pattern.

    The body runs to the next heading of the same or higher level, so the
    assertions stay inside the section instead of matching elsewhere in the
    file.
    """
    match = re.search(heading_pattern, text, re.M)
    assert match, f"missing section heading: {heading_pattern}"
    level = len(match.group(1))
    body_start = match.end()
    next_heading = re.search(rf"^#{{1,{level}}} ", text[body_start:], re.M)
    end = body_start + next_heading.start() if next_heading else len(text)
    return text[body_start:end]


# ── (a) gate-conditioned promotion in clarify skills ─────────────────────────

def test_product_clarify_has_gate_conditioned_move_pdr():
    """product-clarify promotes via move_pdr only when a gate glob lists
    .adlc/drafts/pdr paths (AC1/AC8)."""
    text = read(PRODUCT_CLARIFY)
    assert "move_pdr" in text, "product-clarify must name the move_pdr promotion"
    assert re.search(r"\.adlc/drafts/pdr", text), (
        "product-clarify promotion must be gated on a .adlc/drafts/pdr glob"
    )
    assert re.search(r"gate[ -]?(answer|glob)|gate lists|second clarify pass",
                     text, re.I), (
        "product-clarify promotion must be reachable only from a gate answer "
        "whose gate glob lists .adlc/drafts/ paths"
    )


def test_product_clarify_promotion_section_follows_approval_gate():
    """AC8: Phase 8.5 is ordered after the Phase 8 PDR Approval gate, and its
    own body carries move_pdr, the drafts glob and the second-pass rule."""
    text = read(PRODUCT_CLARIFY)
    approval = re.search(r"^### Phase 8: PDR Approval", text, re.M)
    promotion = re.search(r"^### Phase 8\.5: Gate-Triggered Promotion", text, re.M)
    assert approval, "product-clarify must keep the Phase 8 PDR Approval gate"
    assert promotion, "product-clarify must carry Phase 8.5 gate-triggered promotion"
    assert promotion.start() > approval.start(), (
        "promotion must be ordered after the approval gate, never before it"
    )
    body = section_body(text, r"^(###) Phase 8\.5: Gate-Triggered Promotion")
    assert "move_pdr" in body, "promotion body must name move_pdr"
    assert re.search(r"\.adlc/drafts/pdr", body), (
        "promotion body must name the .adlc/drafts/pdr gate glob"
    )
    assert re.search(r"gate", body, re.I), (
        "promotion body must state the gate-answer condition"
    )
    assert re.search(r"never.*initial|initial.*never", body, re.I), (
        "promotion body must exclude the initial clarify run"
    )


def test_architect_clarify_has_gate_conditioned_move_adr():
    """architect-clarify promotes via move_adr only when a gate glob lists
    .adlc/drafts/adr paths (AC1/AC8)."""
    text = read(ARCHITECT_CLARIFY)
    assert "move_adr" in text, "architect-clarify must name the move_adr promotion"
    assert re.search(r"\.adlc/drafts/adr", text), (
        "architect-clarify promotion must be gated on a .adlc/drafts/adr glob"
    )
    assert re.search(r"gate[ -]?(answer|glob)|gate lists|second clarify pass",
                     text, re.I), (
        "architect-clarify promotion must be reachable only from a gate answer "
        "whose gate glob lists .adlc/drafts/ paths"
    )


def test_architect_clarify_promotion_section_follows_approval_gate():
    """AC8: Phase 5.6 is ordered after the Phase 5.5 ADR Approval gate, and its
    own body carries move_adr, the drafts glob and the second-pass rule."""
    text = read(ARCHITECT_CLARIFY)
    approval = re.search(r"^#### Phase 5\.5: ADR Approval", text, re.M)
    promotion = re.search(r"^#### Phase 5\.6: Gate-Triggered Promotion", text, re.M)
    assert approval, "architect-clarify must keep the Phase 5.5 ADR Approval gate"
    assert promotion, "architect-clarify must carry Phase 5.6 gate-triggered promotion"
    assert promotion.start() > approval.start(), (
        "promotion must be ordered after the approval gate, never before it"
    )
    body = section_body(text, r"^(####) Phase 5\.6: Gate-Triggered Promotion")
    assert "move_adr" in body, "promotion body must name move_adr"
    assert re.search(r"\.adlc/drafts/adr", body), (
        "promotion body must name the .adlc/drafts/adr gate glob"
    )
    assert re.search(r"gate", body, re.I), (
        "promotion body must state the gate-answer condition"
    )
    assert re.search(r"never.*initial|initial.*never", body, re.I), (
        "promotion body must exclude the initial clarify run"
    )


# ── (b) no parallel promotion paths in implement skills ──────────────────────

def test_product_implement_has_no_move_pdr():
    """product-implement must not promote (AC3: zero move_pdr invocations)."""
    text = read(PRODUCT_IMPLEMENT)
    hits = re.findall(r"move_pdr", text)
    assert hits == [], (
        f"product-implement must not invoke move_pdr (found {len(hits)})"
    )


def test_architect_implement_has_no_move_adr():
    """architect-implement must not promote (AC3: zero move_adr invocations)."""
    text = read(ARCHITECT_IMPLEMENT)
    hits = re.findall(r"move_adr", text)
    assert hits == [], (
        f"architect-implement must not invoke move_adr (found {len(hits)})"
    )


def test_product_implement_completion_never_claims_promotion():
    """AC3/records-only contract: implement renders PRD.md from records promoted by
    product-clarify; its state and completion checks must not report a
    promotion it did not perform."""
    text = read(PRODUCT_IMPLEMENT)
    for field in ("pdrs_promoted", "memory_pdr_moved", "memory_index_generated"):
        assert field not in text, (
            f"product-implement must not record promotion state field {field!r}"
        )
    assert "Accepted PDRs moved" not in text, (
        "product-implement verification must not claim it moved PDRs to memory"
    )


def test_architect_implement_completion_never_claims_promotion():
    """AC3/records-only contract: implement renders AD.md from records promoted by
    architect-clarify; its final report and completion checks must not report
    a promotion it did not perform."""
    text = read(ARCHITECT_IMPLEMENT)
    for claim in ("Promoted to canonical", "Memory ADRs promoted",
                  "ADRs promoted:", "Accepted ADRs promoted", "Drafts cleaned"):
        assert claim not in text, (
            f"architect-implement must not claim promotion ({claim!r})"
        )


# ── (c) AC9 factory-clarify both-cases ───────────────────────────────────────

def factory_clarify_promotion_errors(blob):
    """Return the AC9 present-case violations for a factory-clarify blob."""
    errors = []
    if "move_pdr" not in blob:
        errors.append("missing move_pdr promotion")
    if "move_adr" not in blob:
        errors.append("missing move_adr promotion")
    if not re.search(r"gate", blob, re.I):
        errors.append("missing gate condition")
    if ".adlc/drafts/" not in blob:
        errors.append("missing .adlc/drafts/ gate glob")
    return errors


def test_factory_clarify_present_case_guard_rejects_no_op_blob():
    """The AC9 present-case guard must reject a blob that merely mentions
    PDR/ADR, so it cannot pass with no promotion step once factory-clarify
    lands (PR #218)."""
    good = (
        "After the gate answer whose gate glob lists .adlc/drafts/pdr/*.md "
        "or .adlc/drafts/adr/*.md, run move_pdr and move_adr."
    )
    assert factory_clarify_promotion_errors(good) == []
    bad = "factory-clarify mentions PDR and ADR records but promotes nothing."
    errors = factory_clarify_promotion_errors(bad)
    assert "missing move_pdr promotion" in errors
    assert "missing move_adr promotion" in errors


def test_factory_clarify_both_cases_covered():
    """AC9: factory-clarify present -> it carries post-gate ADR/PDR promotion
    steps; absent -> clarify skills carry a named factory-clarify post-gate
    hook (pre-change checkout: ABSENT, so the hook case is expected)."""
    if FACTORY_CLARIFY.exists():
        # Present-case: post-gate ADR/PDR promotion steps live in factory-clarify.
        blob = "".join(
            p.read_text(encoding="utf-8")
            for p in sorted(FACTORY_CLARIFY.rglob("*.md"))
        )
        errors = factory_clarify_promotion_errors(blob)
        assert errors == [], (
            "factory-clarify must carry post-gate PDR/ADR promotion steps: "
            + "; ".join(errors)
        )
    else:
        # Absent-case: named hook where those steps will land.
        product = read(PRODUCT_CLARIFY)
        architect = read(ARCHITECT_CLARIFY)
        for skill_text, name in ((product, "product-clarify"),
                                 (architect, "architect-clarify")):
            assert re.search(r"factory-clarify", skill_text), (
                f"{name} must name the factory-clarify post-gate hook "
                "(factory-clarify absent: hook case applies)"
            )
            assert re.search(r"hook|landing|post-gate", skill_text, re.I), (
                f"{name} must describe the post-gate hook where "
                "factory-clarify promotion steps will land"
            )
