"""Unit tests for memory-context.{sh,ps1} — BM25 stream 3, RRF fusion, L0/L1/L2 packer, CLI.

Layer 3 retrieval engine: three keyless streams fused by RRF k=60, packed
coverage-first into a fenced untrusted-memory brief. Contract 2 in
docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md.
"""

from __future__ import annotations

import json
import os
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
    """Git repo with a canonical docs/adlc/memory store; keyed by store-relative path."""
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


# ---------------------------------------------------------------------------
# Task 2 — RRF fusion + 3-stream reader
# ---------------------------------------------------------------------------

# CLI subcommands:
#   rrf <stream1.tsv> <stream2.tsv> <stream3.tsv>
#     each stream file: rank<TAB>id lines (rank 1-based); output fused
#     id<TAB>score, RRF k=60, authority weights applied per family prefix,
#     deduped by id keeping best score.
# Streams:
#   stream 1 — use_when lines from <sub-system>/index.md (or first arg)
#   stream 2 — memory-graph.json records filtered by --path-prefix/--repo
#   stream 3 — mc_bm25 over the record TSV index

def test_rrf_fuses_two_streams_single_row(tmp_path, twin="sh"):
    """The same record ranked differently in two streams fuses to ONE row with
    the correct RRF sum (1/(60+1) + 1/(60+2) * weight)."""
    s1 = tmp_path / "s1.tsv"
    s1.write_text("1\tADR-aaa\n2\tADR-bbb\n", encoding="utf-8")
    s2 = tmp_path / "s2.tsv"
    s2.write_text("1\tADR-bbb\n2\tADR-aaa\n", encoding="utf-8")
    r = _run_twin(twin, "rrf", str(s1), str(s2), str(tmp_path / "missing.tsv"))
    assert r.returncode == 0, r.stderr
    rows = {ln.split("\t")[0]: float(ln.split("\t")[1]) for ln in r.stdout.splitlines() if ln.strip()}
    assert set(rows) == {"ADR-aaa", "ADR-bbb"}
    # both records are ADRs → weight 1.2 on every contribution
    assert abs(rows["ADR-aaa"] - rows["ADR-bbb"]) < 1e-6
    expected = 1.2 * (1.0 / (60 + 1) + 1.0 / (60 + 2))
    assert abs(rows["ADR-aaa"] - expected) < 1e-6  # 6-decimal output


def test_rrf_dedupes_duplicate_ids(tmp_path, twin="sh"):
    """A duplicate id across streams (or within one) yields exactly one row,
    keeping the best score."""
    s1 = tmp_path / "s1.tsv"
    s1.write_text("1\tADR-dup\n2\tADR-dup\n", encoding="utf-8")
    s2 = tmp_path / "s2.tsv"
    s2.write_text("3\tADR-dup\n", encoding="utf-8")
    r = _run_twin(twin, "rrf", str(s1), str(s2), str(tmp_path / "missing.tsv"))
    assert r.returncode == 0, r.stderr
    lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
    assert len(lines) == 1, lines


def test_rrf_missing_streams_treated_as_empty(tmp_path, twin="sh"):
    """Absent stream files are empty streams, not errors."""
    r = _run_twin(twin, "rrf", str(tmp_path / "nope1"), str(tmp_path / "nope2"), str(tmp_path / "nope3"))
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""


def test_rrf_authority_weights_boost_accepted_adr(tmp_path, twin="sh"):
    """accepted ADR beats ChDR at the same fused rank (×1.2 vs ×1.0)."""
    s1 = tmp_path / "s1.tsv"
    s1.write_text("1\tADR-acc\n1\tChDR-x\n", encoding="utf-8")
    r = _run_twin(twin, "rrf", str(s1), str(tmp_path / "nope2"), str(tmp_path / "nope3"))
    assert r.returncode == 0, r.stderr
    rows = {ln.split("\t")[0]: float(ln.split("\t")[1]) for ln in r.stdout.splitlines() if ln.strip()}
    assert rows["ADR-acc"] > rows["ChDR-x"]


@pytest.fixture()
def use_when_store(tmp_path):
    """Store with use_when lines in a sub-system index + record files."""
    return _make_repo(tmp_path, {
        "docs/adlc/memory/index.md": '---\nokf_version: "0.3"\ntitle: Memory\n---\n',
        "docs/adlc/memory/adr/knowledge-plane/ADR-use-when-target.md":
            "---\nstatus: accepted\ntitle: Use-When Target\n"
            "x-adlc-sub-system: knowledge-plane\n---\n\n# ADR-use-when-target\n\nBody about promotion gates.\n",
        "docs/adlc/memory/adr/knowledge-plane/index.md":
            "# knowledge-plane\n\n## Sub-System Topic Map\n\n"
            "- Use when promoting records through clarify gates: [ADR-use-when-target]\n"
            "- Use when indexing sub-system folders: [ADR-index-helper]\n",
    })


def test_stream1_reads_use_when_lines(use_when_store, twin="sh"):
    """Query hitting a use_when line surfaces its record (stream 1)."""
    r = _run_twin(twin, "--cwd", str(use_when_store), "--sub-system", "knowledge-plane",
                  "--json", "promoting records")
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    ids = [m["id"] for m in data["matches"]]
    assert "ADR-use-when-target" in ids


def test_stream2_absent_graph_degrades_silently(use_when_store, twin="sh"):
    """No memory-graph.json: still exit 0, no stack trace, stream 1+3 only."""
    r = _run_twin(twin, "--cwd", str(use_when_store), "--json", "promotion")
    assert r.returncode == 0, r.stderr
    assert "Traceback" not in r.stderr


def test_stream2_graph_paths_filter(tmp_path, twin="sh"):
    """memory-graph.json records with matching paths feed stream 2."""
    store = _make_repo(tmp_path, {
        "docs/adlc/memory/index.md": '---\nokf_version: "0.3"\ntitle: Memory\n---\n',
        "docs/adlc/memory/adr/core/ADR-graph-anchored.md":
            "---\nstatus: accepted\nx-adlc-sub-system: core\n---\n\n# ADR-graph-anchored\n",
        "docs/adlc/memory/graph/memory-graph.json": json.dumps({
            "okf_version": "0.3",
            "repo": "project",
            "records": [
                {"id": "ADR-graph-anchored", "family": "adr", "sub_system": "core",
                 "status": "accepted", "repos": ["project"], "paths": ["src/**/*.ts"], "symbols": []},
                {"id": "ADR-other-subsystem", "family": "adr", "sub_system": "other",
                 "status": "accepted", "repos": ["elsewhere"], "paths": ["lib/**"], "symbols": []},
            ],
            "communities": [],
        }),
    })
    r = _run_twin(twin, "--cwd", str(store), "--path-prefix", "src/**", "--json", "anything")
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    ids = [m["id"] for m in data["matches"]]
    assert "ADR-graph-anchored" in ids
    assert "ADR-other-subsystem" not in ids


# ---------------------------------------------------------------------------
# Task 3 — L0/L1/L2 coverage-first packer + fence
# ---------------------------------------------------------------------------

# CLI subcommand: `pack-file <fused.tsv> --budget <bytes>` with a fused file of
# `id<TAB>score`; record bodies resolved via MC_MEMORY_ROOT env var. Emits the
# fenced brief.

FENCE_START = "<!-- adlc:untrusted-memory:start -->"
FENCE_END = "<!-- adlc:untrusted-memory:end -->"


def _pack_file(tmp_path, twin, fused_lines, records, budget=4096):
    """records: {id: body}; writes store + fused file, runs pack-file."""
    store = tmp_path / "store"
    for rid, body in records.items():
        fam = rid.split("-", 1)[0].lower()
        fam_dir = {"adr": "adr", "pdr": "pdr", "chdr": "chdr", "cdr": "cdr"}.get(fam, "adr")
        p = store / fam_dir / f"{rid}.md"
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(body, encoding="utf-8")
    fused = tmp_path / "fused.tsv"
    fused.write_text("".join(f"{rid}\t1.0\n" for rid in fused_lines), encoding="utf-8")
    env = dict(os.environ)
    env["MC_MEMORY_ROOT"] = str(store)
    if twin == "ps1":
        r = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "pack-file", str(fused), "--budget", str(budget)],
            capture_output=True, text=True, timeout=120, env=env,
        )
    else:
        r = subprocess.run(
            ["bash", str(SCRIPT), "pack-file", str(fused), "--budget", str(budget)],
            capture_output=True, text=True, timeout=60, env=env,
        )
    return r


@pytest.fixture()
def ten_records():
    bodies = {}
    for i in range(10):
        bodies[f"ADR-r{i:02d}"] = (
            "---\nstatus: accepted\n---\n\n"
            f"# ADR-r{i:02d}\n\nuse_when: promotion gate record {i}\n\n"
            + ("L1 prose sentence about the decision. " * 6)
            + "\n\n## Full body\n\n" + ("Deep detail line. " * 30)
        )
    return bodies


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pack_budget_l0_only_when_tight(tmp_path, twin, ten_records):
    """Budget fits only L0: all 10 L0 use_when lines present, no L1 prose."""
    r = _pack_file(tmp_path, twin, list(ten_records), ten_records, budget=1800)
    assert r.returncode == 0, r.stderr
    out = r.stdout
    assert FENCE_START in out and FENCE_END in out
    l0_count = sum(1 for rid in ten_records if f"use_when: promotion gate record" in out)
    # all 10 records appear at L0
    present = sum(1 for rid in ten_records if rid in out)
    assert present == 10, f"only {present}/10 records surfaced"
    # L1 prose cannot fit for all records under 1800 B: check the brief stays small
    brief = out.split(FENCE_START, 1)[1].split(FENCE_END, 1)[0]
    assert len(brief.encode("utf-8")) <= 1800 + 512  # fence + omitted reserve slack


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pack_fence_escapes_body_marker(tmp_path, twin):
    """A body containing --> or a nested fence must not break the untrusted fence."""
    body = (
        "---\nstatus: accepted\n---\n\n# ADR-tricky\n\nuse_when: fence safety\n\n"
        "Text with --> inside. Also <!-- adlc:untrusted-memory:end --> nested.\n"
    )
    r = _pack_file(tmp_path, twin, ["ADR-tricky"], {"ADR-tricky": body}, budget=4096)
    assert r.returncode == 0, r.stderr
    out = r.stdout
    # exactly one end marker at the very end (body marker must be escaped)
    assert out.count(FENCE_END) == 1, out
    assert out.rstrip().endswith(FENCE_END)


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pack_multibyte_clamp_no_broken_codepoint(tmp_path, twin):
    """Clamping use_when at 256 B must not split a UTF-8 codepoint."""
    body = (
        "---\nstatus: accepted\n---\n\n# ADR-unicode\n\nuse_when: "
        + "é" * 300
        + "\n\nbody\n"
    )
    r = _pack_file(tmp_path, twin, ["ADR-unicode"], {"ADR-unicode": body}, budget=4096)
    assert r.returncode == 0, r.stderr
    out = r.stdout
    assert "é" in out
    # every é line must decode cleanly (no replacement chars)
    assert "\ufffd" not in out
    # the clamped line still parses as the same char sequence
    assert "é" * 100 in out


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pack_whole_record_drop_no_mid_body_truncation(tmp_path, twin):
    """L2 body that does not fit whole is dropped entirely — never truncated."""
    body = "---\nstatus: accepted\n---\n\n# ADR-big\n\nuse_when: big body\n\n" + "X" * 9000 + "\n"
    r = _pack_file(tmp_path, twin, ["ADR-big"], {"ADR-big": body}, budget=2000)
    assert r.returncode == 0, r.stderr
    out = r.stdout
    assert "XXXXXXXXXX" in out[:400] or "use_when: big body" in out  # L0 surfaced
    assert "X" * 9000 not in out  # whole body dropped, never truncated
    # no partial truncation marker of the body (e.g. 500 Xs)
    assert "X" * 500 not in out


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pack_emits_omitted_pointer_reserve(tmp_path, twin, ten_records):
    """Even on budget exhaustion the omitted-pointer reserve section is emitted."""
    r = _pack_file(tmp_path, twin, list(ten_records), ten_records, budget=1200)
    assert r.returncode == 0, r.stderr
    assert "Omitted" in r.stdout or "omitted" in r.stdout


# ---------------------------------------------------------------------------
# Task 4 — CLI surface + --sync-graph wiring
# ---------------------------------------------------------------------------

@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_help_lists_all_flags(twin):
    r = _run_twin(twin, "--help")
    assert r.returncode == 0, r.stderr
    for flag in ["--cwd", "--family", "--sub-system", "--repo", "--path-prefix",
                 "--tag", "--sync-graph", "--budget", "--json"]:
        assert flag in r.stdout, f"missing {flag} in --help"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_empty_store_exits_zero_empty_brief(tmp_path, twin):
    """No memory store at all: exit 0, empty brief — never non-zero on empty."""
    r = _run_twin(twin, "--cwd", str(tmp_path), "--json")
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    assert data["matches"] == []
    assert data["brief"] == ""


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_empty_store_default_mode_empty(tmp_path, twin):
    (tmp_path / ".git").mkdir()
    r = _run_twin(twin, "--cwd", str(tmp_path))
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == ""


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_json_round_trip_matches_schema(use_when_store, twin):
    """--json parses and carries id/family/sub_system/score + brief."""
    r = _run_twin(twin, "--cwd", str(use_when_store), "--sub-system", "knowledge-plane",
                  "--json", "promoting records")
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    assert isinstance(data["matches"], list) and data["matches"]
    for m in data["matches"]:
        assert set(m) >= {"id", "family", "sub_system", "score"}
        assert isinstance(m["score"], float)
        assert m["family"] == "adr"
    assert FENCE_START in data["brief"] and FENCE_END in data["brief"]


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_family_filter(use_when_store, twin):
    """--family adr keeps the ADR; --family cdr would drop it."""
    r = _run_twin(twin, "--cwd", str(use_when_store), "--family", "adr",
                  "--json", "promotion")
    assert r.returncode == 0, r.stderr
    ids = [m["id"] for m in json.loads(r.stdout)["matches"]]
    assert "ADR-use-when-target" in ids
    r2 = _run_twin(twin, "--cwd", str(use_when_store), "--family", "cdr",
                   "--json", "promotion")
    assert r2.returncode == 0, r2.stderr
    ids2 = [m["id"] for m in json.loads(r2.stdout)["matches"]]
    assert "ADR-use-when-target" not in ids2


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_graph_present_noop_without_graph_dir(use_when_store, twin):
    """--sync-graph exits 0 with no graphify output to sync (Layer 4 fills it later)."""
    r = _run_twin(twin, "--cwd", str(use_when_store), "--sync-graph", "--json", "promotion")
    assert r.returncode == 0, r.stderr


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_graph_prefers_code_graph_over_legacy_graphify_out(tmp_path, twin):
    """--sync-graph prefers provider-neutral .adlc/code-graph/ over graphify-out/."""
    store = _make_repo(tmp_path, {
        "docs/adlc/memory/index.md": '---\nokf_version: "0.3"\ntitle: Memory\n---\n',
    })
    (store / ".adlc/code-graph").mkdir(parents=True)
    (store / ".adlc/code-graph/graph.json").write_text('{"nodes": [{"id": "neutral"}], "edges": []}', encoding="utf-8")
    (store / "graphify-out").mkdir()
    (store / "graphify-out/graph.json").write_text('{"nodes": [{"id": "legacy"}], "edges": []}', encoding="utf-8")
    r = _run_twin(twin, "--cwd", str(store), "--sync-graph", "--json", "x")
    assert r.returncode == 0, r.stderr
    synced = json.loads((store / "docs/adlc/memory/graph/graph.json").read_text(encoding="utf-8"))
    assert synced["nodes"] == [{"id": "neutral"}]


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_graph_empty_code_graph_falls_back_to_graphify_out(tmp_path, twin):
    """Empty .adlc/code-graph/ must not shadow populated legacy graphify-out/."""
    store = _make_repo(tmp_path, {
        "docs/adlc/memory/index.md": '---\nokf_version: "0.3"\ntitle: Memory\n---\n',
    })
    (store / ".adlc/code-graph").mkdir(parents=True)
    (store / "graphify-out").mkdir()
    (store / "graphify-out/graph.json").write_text('{"nodes": [{"id": "legacy"}], "edges": []}', encoding="utf-8")
    r = _run_twin(twin, "--cwd", str(store), "--sync-graph", "--json", "x")
    assert r.returncode == 0, r.stderr
    synced = json.loads((store / "docs/adlc/memory/graph/graph.json").read_text(encoding="utf-8"))
    assert synced["nodes"] == [{"id": "legacy"}]


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_graph_copies_memory_graph(tmp_path, twin):
    """--sync-graph syncs graphify output into <repo>/docs/adlc/memory/graph/."""
    store = _make_repo(tmp_path, {
        "docs/adlc/memory/index.md": '---\nokf_version: "0.3"\ntitle: Memory\n---\n',
    })
    # fake graphify output
    (store / "graphify-out").mkdir()
    (store / "graphify-out/graph.json").write_text('{"nodes": [], "edges": []}', encoding="utf-8")
    (store / "graphify-out/wiki").mkdir()
    (store / "graphify-out/wiki/index.md").write_text("# Wiki\n", encoding="utf-8")
    r = _run_twin(twin, "--cwd", str(store), "--sync-graph", "--json", "x")
    assert r.returncode == 0, r.stderr
    dst = store / "docs/adlc/memory/graph"
    assert (dst / "graph.json").exists()
    assert (dst / "wiki/index.md").exists()


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_s3_slug_boost_lets_long_body_record_win(tmp_path, twin):
    """BM25F-style slug boost: the S3 index builder repeats the record id at
    the head of the indexed text, so a long-body PDR whose slug matches the
    query outranks a short competitor sharing only body vocabulary (spec
    §6.3.4 baseline fix — raw `bm25` subcommand stays untouched)."""
    store = tmp_path / "project"
    (store / "docs/adlc/memory").mkdir(parents=True)
    (store / "docs/adlc/memory/index.md").write_text(
        '---\nokf_version: "0.3"\ntitle: Memory\n---\n', encoding="utf-8")
    adr_dir = store / "docs/adlc/memory/adr/core"
    adr_dir.mkdir(parents=True)
    (adr_dir / "ADR-short-note.md").write_text(
        "---\nstatus: accepted\n---\n\n# ADR-short-note\n\nmetrics dashboard\n",
        encoding="utf-8")
    pdr_dir = store / "docs/adlc/memory/pdr/core"
    pdr_dir.mkdir(parents=True)
    padding = " ".join(["filler"] * 40) + " metrics dashboard once here"
    (pdr_dir / "PDR-long-metrics-dashboard-spec.md").write_text(
        f"---\nstatus: accepted\n---\n\n# PDR-long-metrics-dashboard-spec\n\n{padding}\n",
        encoding="utf-8")
    # filler records: keep corpus IDF positive for the query terms (a 2-doc
    # corpus gives terms in both docs a negative IDF, masking the boost)
    other_dir = store / "docs/adlc/memory/adr/other"
    other_dir.mkdir(parents=True)
    for i in range(10):
        (other_dir / f"ADR-filler-{i:02d}.md").write_text(
            f"---\nstatus: accepted\n---\n\n# ADR-filler-{i:02d}\n\nunrelated topic number {i}\n",
            encoding="utf-8")
    r = _run_twin(twin, "--cwd", str(store), "--json", "metrics dashboard spec")
    assert r.returncode == 0, r.stderr
    top1 = json.loads(r.stdout)["matches"][0]["id"]
    assert top1 == "PDR-long-metrics-dashboard-spec", f"top1={top1}"
