"""Unit tests for memory-context.{sh,ps1} — BM25 stream 3, RRF fusion, L0/L1/L2 packer, CLI.

Layer 3 retrieval engine: three keyless streams fused by RRF k=60, packed
coverage-first into a fenced untrusted-memory brief. Contract 2 in
docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md.
"""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-context.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-context.ps1"


def _run_sh(*args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["bash", str(SCRIPT), *args], cwd=str(cwd) if cwd else None,
        capture_output=True, text=True, timeout=60,
    )


def _run_ps(*args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    return subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), *args],
        cwd=str(cwd) if cwd else None,
        capture_output=True, text=True, timeout=120,
    )


def _run_twin(twin: str, *args: str, cwd: Path | None = None) -> subprocess.CompletedProcess[str]:
    return _run_ps(*args, cwd=cwd) if twin == "ps1" else _run_sh(*args, cwd=cwd)


def _make_repo(tmp_path: Path, files: dict[str, str]) -> Path:
    """Git repo with a canonical docs/memory store; keyed by store-relative path."""
    project = tmp_path / "project"
    (project / ".git").mkdir(parents=True)
    for rel, body in files.items():
        p = project / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(body, encoding="utf-8")
    return project


# ---------------------------------------------------------------------------
# Task 1 — mc_bm25 / Get-McBm25 (stream 3 engine)
# ---------------------------------------------------------------------------

# CLI subcommand: `memory-context.sh bm25 <query> <index.tsv>` where the TSV
# is `id<TAB>text` per line. Output: `id<TAB>score` descending.

@pytest.fixture()
def bm25_index(tmp_path: Path) -> Path:
    idx = tmp_path / "bm25.tsv"
    rows = [
        ("ADR-empty", "A record about logging with no match term here"),
        ("ADR-one", "The promotion flow is defined here"),
        ("ADR-two", "Promotion rules apply; promotion gates run before merge"),
    ]
    idx.write_text(
        "".join(f"{rid}\t{text}\n" for rid, text in rows), encoding="utf-8"
    )
    return idx


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_ranks_by_term_frequency(tmp_path, twin, bm25_index):
    """3 records containing the query term 0/1/2 times: descending scores,
    exact top id, zero-score record last (or filtered)."""
    r = _run_twin(twin, "bm25", "promotion", str(tmp_path / "bm25.tsv"))
    assert r.returncode == 0, r.stderr
    lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
    assert lines, "expected score lines"
    parsed = [tuple(ln.split("\t")) for ln in lines]
    assert parsed[0][0] == "ADR-two", parsed
    ids = [p[0] for p in parsed]
    assert "ADR-empty" in ids or len(ids) == 2
    scores = [float(p[1]) for p in parsed]
    assert scores == sorted(scores, reverse=True)
    if "ADR-empty" in ids:
        assert scores[ids.index("ADR-empty")] == 0.0


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_query_with_multiple_terms(tmp_path, twin):
    """Both query terms present beats one."""
    idx = tmp_path / "idx.tsv"
    idx.write_text(
        "ADR-x\tmerge gate promotion\n"
        "ADR-y\tmerge only here\n"
        "ADR-z\tnothing relevant\n",
        encoding="utf-8",
    )
    r = _run_twin(twin, "bm25", "merge promotion", str(idx))
    assert r.returncode == 0, r.stderr
    ids = [ln.split("\t")[0] for ln in r.stdout.splitlines() if ln.strip()]
    assert ids[0] == "ADR-x"
    scores = [float(ln.split("\t")[1]) for ln in r.stdout.splitlines() if ln.strip()]
    assert scores == sorted(scores, reverse=True)


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_no_match_exits_zero_empty(tmp_path, twin, bm25_index):
    """No matching term: exit 0, empty output (never non-zero on empty)."""
    r = _run_twin(twin, "bm25", "zzzunmatched", str(tmp_path / "bm25.tsv"))
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_empty_index_exits_zero(tmp_path, twin):
    idx = tmp_path / "empty.tsv"
    idx.write_text("", encoding="utf-8")
    r = _run_twin(twin, "bm25", "anything", str(idx))
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_tokenisation_is_lowercase_alnum(tmp_path, twin):
    """Tokenize on [[:alnum:]_]+ lowercased: mixed-case and underscore tokens match."""
    idx = tmp_path / "idx.tsv"
    idx.write_text("ADR-camel\tMemoryBoot packs Use_When lines\n", encoding="utf-8")
    r = _run_twin(twin, "bm25", "use_when", str(idx))
    assert r.returncode == 0, r.stderr
    assert "ADR-camel" in r.stdout


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_bm25_deterministic_ordering(tmp_path, twin):
    """Two records with identical text get identical scores; order stable."""
    idx = tmp_path / "idx.tsv"
    idx.write_text(
        "ADR-a1\tsame identical body\n"
        "ADR-a2\tsame identical body\n"
        "ADR-a3\tsame identical body\n",
        encoding="utf-8",
    )
    outs = set()
    for _ in range(3):
        r = _run_twin(twin, "bm25", "body", str(idx))
        assert r.returncode == 0, r.stderr
        outs.add(r.stdout)
    assert len(outs) == 1, "output must be deterministic across runs"
