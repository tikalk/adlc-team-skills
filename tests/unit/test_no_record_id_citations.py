"""No file in this repository may cite a decision-record id it does not own.

This repository holds **no decision records of its own** — the catalogue is
centralized in the adlc-workspace (``docs/decision-memory.md`` records that
centralization). Every id cited here therefore pointed at a file in another
repository, and at an id that can move under the citation: a workspace
record was renumbered while a branch here was open, which would have left
the citation resolving to a different decision.

Two namespaces may be named:

* the **local example** namespace — ids for records the skills or a test
  *create* (the templates' worked examples, the id-parser fixtures). These
  are this repository's own output contract.
* the **governing records** this repository implements. They may be cited
  **in implementation files and tests**, where the citation is traceability
  rather than a pointer elsewhere. They must **not** appear in shipped
  skill prose (``skills/**/SKILL.md``, ``docs/``, the root documents):
  that is what a consumer reads, and a consumer has no such record. Name
  the decision in words there.
* the **retrieval golden set** (``docs/adlc/memory/evals/**``). Its ``expect`` ids
  cite workspace record ids *by design*: they are the eval's expected
  retrieval targets, and the eval is meaningless if the ids drift from the
  store it scores against (spec §6.3.4 — a golden set is the pre-tuning
  baseline; when a workspace id changes, the golden set must follow it
  deliberately). This carve-out covers the eval fixtures only, never skill
  prose.
* the **generated code-graph output** (``docs/adlc/memory/graph/**``). It
  holds machine-generated AST graph reports (never hand-authored prose)
  whose node labels mirror existing source identifiers. This carve-out
  covers generated graph artifacts only; every hand-authored doc and skill
  stays fully policed.

Every other id is banned. The rule is mirrored in ``REVIEW.md``.
"""

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent

# Governing records whose id is a slug, not a number. The numeric pattern cannot
# see them, and a generic slug pattern would flag the templates' worked
# examples, so each one is registered here and matched exactly:
#   ADR-pointer-bump-mr-gets-a-mechanical-review-check
#                      factory-review check for workspace pointer-bump MRs
GOVERNING_SLUGS = {
    "ADR-pointer-bump-mr-gets-a-mechanical-review-check",
}

ID_RE = re.compile(
    r"\b(?:(?:ADR|PDR)-\d{3,4}(?:-[a-z0-9-]+)?\b|(?:"
    + "|".join(sorted(map(re.escape, GOVERNING_SLUGS)))
    + r")(?![a-z0-9-]))"
)

# The local example namespace. ADR-000 is the placeholder the setup scripts
# write; ADR-001..ADR-009 and PDR-001..PDR-012 are the worked examples in
# the templates and docs; ADR-012 / PDR-009 are examples in the eval
# scenarios; ADR-0123 / PDR-0123 are the status-vocabulary placeholders; the
# "-amendment-2" forms are the suffixed ids the parser fixtures use; PDR-127
# and PDR-128 are the drafts the intent-run helpers' fixtures create. The
# remaining suffixed forms are fixtures created by
# tests/unit/test_ledger_slot_numbering.py.
LOCAL_EXAMPLE_IDS = {
    "ADR-000", "ADR-001", "ADR-002", "ADR-003", "ADR-003-amendment-2",
    "ADR-004", "ADR-004-workspace-profile", "ADR-005", "ADR-006", "ADR-007",
    "ADR-008", "ADR-008-amendment-2", "ADR-009", "ADR-009-workspace-profile",
    "ADR-012", "ADR-0123", "ADR-017-monitoring-connector",
    "ADR-017-legacy-straggler", "ADR-030-repo-mode",
    "PDR-000", "PDR-001", "PDR-002", "PDR-002-amendment-2", "PDR-003",
    "PDR-004", "PDR-005", "PDR-008", "PDR-009", "PDR-009-amendment-2",
    "PDR-012", "PDR-0123", "PDR-021-agentic-verification-depth",
    "PDR-033-legacy-straggler", "PDR-044-repo-mode",
    "PDR-127", "PDR-128",
}

# The governing records this repository implements. Citing one in code or a
# test is traceability; each id names a record in the adlc-workspace:
#   ADR-339            committer identity validation
#   ADR-391-amendment-2 gates show pending and governing decisions
#   ADR-393            run state on git refs
#   ADR-431            lifecycle steps commit per step on the run branch
#   ADR-431-amendment  one intent run branch and draft MR per issue
#   ADR-432            MR/PR milestone + assignee propagation
#   ADR-433            lifecycle write scope (the staging allowlist)
#   ADR-444            agent step run context and step output
#   ADR-457            issue-conformance pass mechanism (governing brief judged)
#   ADR-473            shared factory run mechanics live in factory-runbook
#   ADR-507            factory-runbook is reference-only (runbook ADR)
#   ADR-507-amendment-1 runbook scripts stay skill-local
#   ADR-548            factory MR carries the Issue's gate label
#   ADR-462            oracle-independence detection algorithm
#   ADR-524            eval seeding, Tier-2 check-vs-eval split, temporal holdout
#   ADR-514            per-skill resolve_memory_root / memory store location
#   PDR-131            factory-review issue-conformance pass scope
#   PDR-145            oracle independence in tests & graders
GOVERNING_RECORDS = {
    "ADR-339", "ADR-391-amendment-2", "ADR-393", "ADR-431",
    "ADR-431-amendment", "ADR-432", "ADR-433", "ADR-444", "ADR-457",
    "ADR-462", "ADR-473", "ADR-507", "ADR-507-amendment-1", "ADR-514", "ADR-524", "ADR-548", "PDR-131", "PDR-145",
} | GOVERNING_SLUGS

# The surfaces the rule covers.
SCANNED = [
    "skills", "evals", "docs", "tests", "scripts",
    "README.md", "AGENTS.md", "CHANGELOG.md", "CONTRIBUTING.md", "RELEASE.md",
]
SUFFIXES = (".md", ".sh", ".ps1", ".yml", ".yaml", ".py", ".json", ".js")
# Generated or vendored trees: not source, not policed.
SKIP_DIRS = {".git", ".agents", ".opencode", "node_modules", "results", "__pycache__"}

# The prose surface: what a consumer (and the agent) reads as instructions.
# The governing namespace is banned here.
PROSE_FILES = {
    "README.md", "AGENTS.md", "CHANGELOG.md", "CONTRIBUTING.md", "RELEASE.md",
}


def is_prose(path):
    rel = path.relative_to(ROOT).as_posix()
    return rel in PROSE_FILES or rel.endswith("/SKILL.md") or rel.startswith("docs/")


def repo_files():
    for target in SCANNED:
        path = ROOT / target
        if not path.exists():
            continue
        files = [path] if path.is_file() else [p for p in path.rglob("*") if p.is_file()]
        for f in files:
            if f.suffix not in SUFFIXES:
                continue
            if any(part in SKIP_DIRS for part in f.parts):
                continue
            yield f


def cited_ids():
    """Every record id cited in the repository, with its locations."""
    found = {}
    for path in repo_files():
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            for match in ID_RE.finditer(line):
                found.setdefault(match.group(0), []).append((path, lineno))
    return found


def is_golden_eval(path):
    """The retrieval golden set cites workspace record ids by design."""
    rel = path.relative_to(ROOT).as_posix()
    return rel.startswith("docs/adlc/memory/evals/")


def is_generated_graph(path):
    """Generated AST graph reports mirror source identifiers, not prose."""
    rel = path.relative_to(ROOT).as_posix()
    return rel.startswith("docs/adlc/memory/graph/")


def test_no_workspace_record_citations():
    offenders = {}
    for cid, where in cited_ids().items():
        for path, lineno in where:
            if cid in LOCAL_EXAMPLE_IDS:
                continue
            if cid in GOVERNING_RECORDS and not is_prose(path):
                continue
            if is_golden_eval(path):
                continue
            if is_generated_graph(path):
                continue
            offenders.setdefault(cid, []).append(
                f"{path.relative_to(ROOT)}:{lineno}"
            )
    assert not offenders, (
        "this repository owns no decision records — do not cite their ids:\n"
        + "\n".join(f"  {cid}: {len(where)} occurrence(s), e.g. {where[0]}"
                    for cid, where in sorted(offenders.items()))
        + "\nFix: name the decision in prose. Ids are allowed only in the local "
          "example namespace (LOCAL_EXAMPLE_IDS), or for a governing record "
          "this repository implements (GOVERNING_RECORDS) — and the latter "
          "only in implementation files and tests, never in shipped skill "
          "prose."
    )


def test_local_example_ids_are_all_in_use():
    """The allowlist is not padded with dead entries — it mirrors reality."""
    stale = LOCAL_EXAMPLE_IDS - set(cited_ids())
    assert not stale, f"allowlist lists ids nothing uses any more: {sorted(stale)}"


def test_the_sweep_actually_found_something():
    """Guard against a regex that silently matches nothing."""
    found = cited_ids()
    assert len(found) >= 20, f"the id scan found only {len(found)} ids — is the regex still right?"


def test_decision_memory_states_the_centralization():
    """The record of *why* this repo cites no ids must survive the sweep."""
    text = (ROOT / "docs/decision-memory.md").read_text(encoding="utf-8")
    assert "no ADR/PDR memory of its own" in text, (
        "docs/decision-memory.md must keep stating that this repo owns no records"
    )
    assert "cites no record IDs" in text, (
        "docs/decision-memory.md must state the no-citation rule"
    )


def test_the_rule_is_stated_in_the_review_policy():
    """The rule belongs in the policy, not only in this test."""
    text = (ROOT / "REVIEW.md").read_text(encoding="utf-8")
    assert "Decision-record ids" in text, (
        "REVIEW.md must state the decision-record id rule"
    )
    assert "Governing records" in text, (
        "REVIEW.md must name the governing-records namespace"
    )


def test_the_installed_mirror_obeys_the_same_rule():
    """The mirror is what consumers actually install — it must obey too."""
    mirror = ROOT / ".agents/skills"
    if not mirror.exists():
        pytest.skip("installed mirror absent — regenerate with adlc-cli")
    offenders = []
    for path in mirror.rglob("*"):
        if not path.is_file() or path.suffix not in SUFFIXES:
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        prose = path.name == "SKILL.md"
        for match in ID_RE.finditer(text):
            cid = match.group(0)
            if cid in LOCAL_EXAMPLE_IDS:
                continue
            if cid in GOVERNING_RECORDS and not prose:
                continue
            offenders.append(f"{path.relative_to(ROOT)}: {cid}")
    assert not offenders, f"the installed mirror cites record ids: {offenders[:10]}"
