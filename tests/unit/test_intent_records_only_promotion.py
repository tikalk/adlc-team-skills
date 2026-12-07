"""Change 1 RED: clarify skills own gate-triggered record promotion.

Covers spec AC1/AC3/AC8/AC9 (run factory-mission-intent-records-only):
(a) product-clarify / architect-clarify SKILL.md carry gate-conditioned
    move_pdr / move_adr promotion reachable only when a gate glob lists
    .adlc/drafts/... paths (second clarify pass, never the initial run).
(b) product-implement / architect-implement SKILL.md contain zero
    move_pdr / move_adr invocations (no parallel promotion paths).
(c) AC9 both-cases: factory-clarify present -> post-gate ADR/PDR promotion
    steps inside it; absent -> named factory-clarify post-gate hook in the
    clarify skills. Pre-change checkout has factory-clarify ABSENT, so the
    absent-case (hook) is the default expectation.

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


def test_product_clarify_promotion_never_on_initial_run():
    """product-clarify promotion cannot fire during the initial clarify run
    (AC8: gate-answer -> promotion order; second pass only)."""
    text = read(PRODUCT_CLARIFY).lower()
    assert "move_pdr" in text, "product-clarify must name the move_pdr promotion"
    assert re.search(r"second pass|gate answer|never.*initial|initial.*never", text), (
        "product-clarify must order promotion after the gate answer, "
        "never during the initial clarify run"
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


def test_architect_clarify_promotion_never_on_initial_run():
    """architect-clarify promotion cannot fire during the initial clarify run
    (AC8: gate-answer -> promotion order; second pass only)."""
    text = read(ARCHITECT_CLARIFY).lower()
    assert "move_adr" in text, "architect-clarify must name the move_adr promotion"
    assert re.search(r"second pass|gate answer|never.*initial|initial.*never", text), (
        "architect-clarify must order promotion after the gate answer, "
        "never during the initial clarify run"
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


# ── (c) AC9 factory-clarify both-cases ───────────────────────────────────────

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
        assert "move_pdr" in blob or "PDR" in blob, (
            "factory-clarify must carry post-gate PDR promotion steps"
        )
        assert "move_adr" in blob or "ADR" in blob, (
            "factory-clarify must carry post-gate ADR promotion steps"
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
