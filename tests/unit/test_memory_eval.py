"""Unit tests for memory-eval.{sh,ps1} — retrieval golden-set evaluation."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-eval.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-eval.ps1"
GOLDEN = ROOT / "docs/adlc/memory/evals/retrieval-golden-set.yml"


def _run(twin: str, *args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)] if twin == "ps1" else ["bash", str(SCRIPT)]
    return subprocess.run([*cmd, *args], cwd=str(cwd) if cwd else None,
                          capture_output=True, text=True, timeout=120)


GOLDEN_FIXTURE = """\
- q: promotion gates before merge
  expect: [ADR-use-when-target]
- q: workspace link child repos
  expect: [ADR-workspace-link]
"""


@pytest.fixture()
def eval_store(tmp_path: Path) -> Path:
    """Small store with 3 records + a 3-query golden set (1 passing)."""
    project = tmp_path / "project"
    (project / ".git").mkdir(parents=True)
    d = project / "docs/adlc/memory/adr/knowledge-plane"
    d.mkdir(parents=True)
    (project / "docs/adlc/memory/index.md").write_text('---\nokf_version: "0.3"\ntitle: Memory\n---\n')
    (d / "ADR-use-when-target.md").write_text(
        "---\nstatus: accepted\n---\n\n# ADR-use-when-target\n\nuse_when: promotion gates before merge\n"
    )
    (d / "ADR-workspace-link.md").write_text(
        "---\nstatus: accepted\n---\n\n# ADR-workspace-link\n\nuse_when: linking child repos to the workspace\n"
    )
    (d / "ADR-cache-invalidation.md").write_text(
        "---\nstatus: accepted\n---\n\n# ADR-cache-invalidation\n\nuse_when: invalidating compiled graph caches\n"
    )
    (project / "docs/adlc/memory/evals").mkdir(parents=True, exist_ok=True)
    (project / "docs/adlc/memory/evals/golden.yml").write_text(GOLDEN_FIXTURE, encoding="utf-8")
    return project


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_eval_passes_when_recall_meets_threshold(twin, eval_store):
    r = _run(twin, "--cwd", str(eval_store), "--queries", "docs/adlc/memory/evals/golden.yml", "--k", "5")
    assert r.returncode == 0, r.stderr
    out = r.stdout
    assert "recall" in out.lower()
    # recall@5 for the golden fixture: 1 of 2 queries hit (0.5) → passes ≥0.5
    assert "0.5" in out


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_eval_fails_below_threshold(twin, eval_store):
    """When no query hits, recall@5 = 0 < 0.5 → exit 1."""
    (eval_store / "docs/adlc/memory/evals/golden.yml").write_text(
        "- q: totally unrelated zzzquery\n  expect: [ADR-use-when-target]\n",
        encoding="utf-8",
    )
    r = _run(twin, "--cwd", str(eval_store), "--queries", "docs/adlc/memory/evals/golden.yml", "--k", "5")
    assert r.returncode == 1
    assert "0" in r.stdout


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_eval_missing_queries_file_exits_nonzero(twin, eval_store):
    r = _run(twin, "--cwd", str(eval_store), "--queries", "nope.yml", "--k", "5")
    assert r.returncode == 2


def test_eval_golden_set_file_exists_with_30_queries():
    """The committed workspace golden set has ≥30 labeled queries."""
    assert GOLDEN.exists(), f"missing {GOLDEN}"
    text = GOLDEN.read_text(encoding="utf-8")
    queries = [ln for ln in text.splitlines() if ln.strip().startswith("- q:")]
    expects = [ln for ln in text.splitlines() if ln.strip().startswith("expect:")]
    assert len(queries) >= 30, f"only {len(queries)} golden queries"
    assert len(queries) == len(expects), "every query needs an expect line"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_eval_warns_when_expected_id_missing_from_store(twin, eval_store):
    """An expected ID absent from the store must produce an explicit warning,
    not a silent recall 0."""
    (eval_store / "docs/adlc/memory/evals/golden.yml").write_text(
        "- q: promotion gates before merge\n  expect: [ADR-does-not-exist-anywhere]\n",
        encoding="utf-8",
    )
    r = _run(twin, "--cwd", str(eval_store), "--queries", "docs/adlc/memory/evals/golden.yml", "--k", "5")
    # recall is still 0 (the ID can never be retrieved) → exit 1 at default threshold
    assert r.returncode == 1
    combined = r.stdout + r.stderr
    assert "ADR-does-not-exist-anywhere" in combined
    assert "not in store" in combined.lower()


def test_eval_committed_golden_ids_all_exist_in_workspace_store():
    """Every expect ID in the committed golden set resolves to a record file in
    the workspace store (guards against legacy-slug drift like the Phase-1
    renames documented in docs/adlc/memory/MIGRATION.md)."""
    ws = Path("/home/lior/dev/adlc-workspace/.adlc/worktrees/memory-phase2-cdr-store")
    if not ws.exists():
        pytest.skip("workspace store checkout not present")
    text = GOLDEN.read_text(encoding="utf-8")
    ids = set()
    for ln in text.splitlines():
        s = ln.strip()
        if s.startswith("expect:"):
            body = s[len("expect:"):].strip().strip("[]")
            ids.update(x.strip() for x in body.split(",") if x.strip())
    assert ids, "golden set parsed no expected IDs"
    missing = []
    for rid in sorted(ids):
        hits = list(ws.glob(f"docs/adlc/memory/**/{rid}.md"))
        if not hits:
            missing.append(rid)
    assert not missing, f"golden expectations absent from workspace store: {missing}"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_eval_json_mode(eval_store, twin):
    r = _run(twin, "--cwd", str(eval_store), "--queries", "docs/adlc/memory/evals/golden.yml",
             "--k", "5", "--json")
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    assert isinstance(data["queries"], list) and data["queries"]
    for q in data["queries"]:
        assert set(q) >= {"q", "expect", "hit_ids", "recall"}
        assert isinstance(q["recall"], (int, float))
